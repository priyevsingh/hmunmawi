import Accelerate
import Foundation
import HmunmawiStudio

/// Stereo sound at 48 kHz, the only form the finishing works with.
struct Sound: Sendable {
    static let rate = 48_000
    var left: [Float]
    var right: [Float]
    var count: Int { left.count }

    init(left: [Float], right: [Float]) { self.left = left; self.right = right }
    init(silence count: Int) { left = [Float](repeating: 0, count: count); right = left }

    mutating func scale(_ gain: Float) {
        left = vDSP.multiply(gain, left); right = vDSP.multiply(gain, right)
    }
    mutating func append(_ other: Sound) { left += other.left; right += other.right }

    /// A few milliseconds in and out, so a cut between two clips never clicks.
    mutating func softenEnds(samples: Int = 240) {
        let n = min(samples, count / 2)
        guard n > 0 else { return }
        for i in 0..<n {
            let g = Float(i) / Float(n), j = count - 1 - i
            left[i] *= g; right[i] *= g; left[j] *= g; right[j] *= g
        }
    }
}

/// Loudness (LUFS) and true peak as ITU-R BS.1770 defines them.
enum Loudness {
    static func decibels(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }
    static func factor(_ dB: Double) -> Double { pow(10, dB / 20) }

    /// Integrated loudness with both gates; nil when there is nothing but silence.
    static func integrated(_ sound: Sound) -> Double? {
        let hop = Sound.rate / 10
        let steps = sound.count / hop
        guard steps >= 4 else { return nil }
        var energy = [Double](repeating: 0, count: steps)   // per 100 ms, both channels
        for channel in [sound.left, sound.right] {
            let weighted = weight(channel)
            weighted.withUnsafeBufferPointer { p in
                for s in 0..<steps {
                    var sum = 0.0
                    vDSP_svesqD(p.baseAddress! + s * hop, 1, &sum, vDSP_Length(hop))
                    energy[s] += sum / Double(hop)
                }
            }
        }
        var blocks: [Double] = []
        for i in 0...(steps - 4) {
            let first: Double = energy[i] + energy[i + 1]
            let second: Double = energy[i + 2] + energy[i + 3]
            blocks.append((first + second) / 4)
        }
        func lufs(_ e: Double) -> Double { -0.691 + 10 * log10(max(e, 1e-15)) }
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
        let heard = blocks.filter { lufs($0) > -70 }
        guard !heard.isEmpty else { return nil }
        let gate = lufs(mean(heard)) - 10
        let loud = heard.filter { lufs($0) > gate }
        return loud.isEmpty ? nil : lufs(mean(loud))
    }

    /// The standard's two filters for 48 kHz (head effect, then low cut).
    private static func weight(_ x: [Float]) -> [Double] {
        let coefficients = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585,
                            1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621]
        guard let setup = vDSP_biquad_CreateSetupD(coefficients, 2) else { return [] }
        defer { vDSP_biquad_DestroySetupD(setup) }
        let input = vDSP.floatToDouble(x)
        var output = [Double](repeating: 0, count: x.count)
        var delay = [Double](repeating: 0, count: 6)
        vDSP_biquadD(setup, &delay, input, 1, &output, 1, vDSP_Length(x.count))
        return output
    }

    private static let taps = 32
    /// The three in-between positions of a 4x oversampling (the fourth is the sample itself).
    private static let phases: [[Float]] = (1...3).map { phase in
        let h = (0..<taps).map { k -> Double in
            let x = Double(k - taps / 2 + 1) - Double(phase) / 4
            let window = 0.5 + 0.5 * cos(.pi * x / Double(taps / 2 + 1))
            return sin(.pi * x) / (.pi * x) * window
        }
        let sum = h.reduce(0, +)
        return h.map { Float($0 / sum) }
    }

    /// For every sample the highest level around it, in between samples included, over both channels.
    static func envelope(_ sound: Sound) -> [Float] {
        let n = sound.count
        var highest = [Float](repeating: 0, count: n)
        guard n > 0 else { return highest }
        for channel in [sound.left, sound.right] {
            highest = vDSP.maximum(highest, vDSP.absolute(channel))
            let padded = [Float](repeating: 0, count: taps / 2 - 1) + channel + [Float](repeating: 0, count: taps / 2 + 1)
            for h in phases {
                let between = vDSP.absolute(vDSP.convolve(padded, withKernel: h))
                highest = vDSP.maximum(highest, Array(between.prefix(n)))
            }
        }
        return highest
    }

    static func truePeak(_ sound: Sound) -> Double { decibels(Double(envelope(sound).max() ?? 0)) }

    /// Turns down only what would go over the ceiling: 5 ms ahead of it, back within about 80 ms.
    static func limited(_ sound: Sound, ceiling: Double) -> Sound {
        let top = Float(factor(ceiling))
        let level = envelope(sound)
        guard let highest = level.max(), highest > top else { return sound }
        let n = level.count, ahead = 240
        var wanted = level.map { $0 > top ? top / $0 : 1 }
        // Recover slowly after a peak…
        let back = Float(1 - exp(-1 / (0.08 * Double(Sound.rate))))
        for i in 1..<n { wanted[i] = min(wanted[i], wanted[i - 1] + (1 - wanted[i - 1]) * back) }
        // …and be fully down before the next one: the lowest gain of the coming 5 ms, then averaged over those 5 ms.
        var lowest = [Float](repeating: 1, count: n + ahead)
        var queue = [Int](), head = 0
        for i in 0..<(n + ahead) {
            let value = i < n ? wanted[i] : 1
            while queue.count > head, (queue.last! < n ? wanted[queue.last!] : 1) >= value { queue.removeLast() }
            queue.append(i)
            if queue[head] < i - ahead { head += 1 }
            let q = queue[head]
            lowest[i] = q < n ? wanted[q] : 1
        }
        var gain = [Float](repeating: 1, count: n)
        var sum = 0.0
        // lowest[i] covers wanted[i-ahead...i]; averaging lowest[i...i+ahead] never exceeds wanted[i].
        for i in 0...ahead { sum += Double(lowest[min(i, n + ahead - 1)]) }
        for i in 0..<n {
            gain[i] = Float(sum / Double(ahead + 1))
            if i + ahead + 1 < n + ahead { sum += Double(lowest[i + ahead + 1]) - Double(lowest[i]) }
        }
        return Sound(left: vDSP.multiply(sound.left, gain), right: vDSP.multiply(sound.right, gain))
    }

    /// Brings the sound to the wanted loudness without going over the ceiling. Silence stays silence.
    static func levelled(_ sound: Sound, to target: Double, ceiling: Double) -> Sound {
        guard let start = integrated(sound), start > -60 else { return sound }
        var gain = target - start
        var best = sound
        for _ in 0..<8 {
            var louder = sound
            louder.scale(Float(factor(min(gain, 40))))
            best = limited(louder, ceiling: ceiling)
            guard let now = integrated(best) else { return sound }
            if abs(now - target) < 0.05 || gain > 40 { break }
            gain += target - now
        }
        return best
    }

    /// Evens out clips that were made louder or quieter than the others (by 6 dB at most), before the whole is levelled.
    static func evened(_ clips: [Sound]) -> [Sound] {
        let levels = clips.map { integrated($0) }
        let known = levels.compactMap { $0 }.filter { $0 > -50 }
        guard known.count > 1 else { return clips }
        let middle = known.reduce(0, +) / Double(known.count)
        return zip(clips, levels).map { clip, level in
            guard let level, level > -50 else { return clip }
            var c = clip
            c.scale(Float(factor(min(6, max(-6, middle - level)))))
            return c
        }
    }
}
