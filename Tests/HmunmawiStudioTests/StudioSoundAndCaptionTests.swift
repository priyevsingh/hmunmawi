import Foundation
import Testing
@testable import HmunmawiStudio
@testable import HmunmawiStudioMedia

@Suite struct StudioSoundTests {
    @Test func loudnessFollowsTheStandard() throws {
        // A 1 kHz tone in both channels at -23 dB reads -23 LUFS (EBU Tech 3341, first test).
        let tone = SyntheticMedia.sine(1_000, seconds: 20, amplitude: Loudness.factor(-23))
        #expect(abs(try #require(Loudness.integrated(tone)) + 23) < 0.1)
        // Quiet parts are left out (third test: -36, -23, -36).
        var mixed = SyntheticMedia.sine(1_000, seconds: 10, amplitude: Loudness.factor(-36))
        mixed.append(SyntheticMedia.sine(1_000, seconds: 60, amplitude: Loudness.factor(-23)))
        mixed.append(SyntheticMedia.sine(1_000, seconds: 10, amplitude: Loudness.factor(-36)))
        #expect(abs(try #require(Loudness.integrated(mixed)) + 23) < 0.1)
        #expect(Loudness.integrated(Sound(silence: 96_000)) == nil)
    }

    @Test func peaksBetweenSamplesAreSeen() {
        // A quarter-rate tone sampled beside its tops: samples say -9 dB, the real top is -6 dB.
        let tone = SyntheticMedia.sine(12_000, seconds: 1, amplitude: 0.5, phase: .pi / 4)
        #expect(Loudness.decibels(Double(tone.left.max()!)) < -8.9)
        #expect(abs(Loudness.truePeak(tone) + 6) < 0.3)
    }

    @Test func levelIsReachedWithoutGoingOverTheCeiling() throws {
        var sound = SyntheticMedia.sine(400, seconds: 4, amplitude: 0.02)
        for start in stride(from: 10_000, to: 180_000, by: 20_000) { for i in start..<(start + 40) { sound.left[i] *= 20; sound.right[i] *= 20 } }
        let out = Loudness.levelled(sound, to: -14.5, ceiling: -1.8)
        #expect(out.count == sound.count)
        #expect(abs(try #require(Loudness.integrated(out)) + 14.5) < 0.2)
        #expect(Loudness.truePeak(out) < -1.6)
    }

    @Test func aQuietClipIsBroughtCloserToTheOthers() throws {
        let loud = SyntheticMedia.sine(500, seconds: 2, amplitude: 0.2), quiet = SyntheticMedia.sine(500, seconds: 2, amplitude: 0.1)
        let out = Loudness.evened([loud, quiet, Sound(silence: 48_000)])
        #expect(abs(try #require(Loudness.integrated(out[0])) - #require(Loudness.integrated(out[1]))) < 0.1)
        #expect(out[2].left.allSatisfy { $0 == 0 })
    }
}

@Suite struct StudioCaptionTests {
    private func heard(_ words: [(Double, Double, String)]) -> [HeardWord] { words.map { HeardWord(start: $0.0, end: $0.1, text: $0.2) } }

    @Test func numbersCountAsTheWordsTheyAre() {
        #expect(Captions.pieces("28.", language: "en-US") == ["twenty", "eight"])
        #expect(Captions.pieces("Twenty-eight.", language: "en-US") == ["twenty", "eight"])
        #expect(Captions.pieces("don’t", language: "en-US") == ["dont"])
        #expect(Captions.likeness("Rest for twenty-eight days.", "rest for 28 days", language: "en-US") == 1)
        #expect(Captions.likeness("Rest for two days.", "Bananas", language: "en-US") < 0.4)
    }

    @Test func captionsStandWhereTheWordsWereSaid() {
        let words = heard([(1, 1.4, "Count"), (1.4, 1.6, "your"), (1.6, 2, "last"), (2, 2.6, "28."), (4, 4.4, "Then"), (4.4, 5, "rest.")])
        let captions = Captions.groups(Captions.times(line: "Count your last twenty-eight. Then rest.", heard: words, from: 0.75, to: 5.35, language: "en-US"))
        #expect(captions.map(\.text) == ["Count your last", "twenty-eight.", "Then rest."])
        #expect(captions.map(\.start) == [1, 2, 4])
        #expect(abs(captions[1].end - 2.6) < 0.001)   // gone in the pause
    }

    @Test func wordsNotRecognisedShareTheGap() {
        let words = heard([(0, 1, "Open"), (1, 3, "something"), (3, 4, "today")])
        let t = Captions.times(line: "Open Hmunmawi today", heard: words, from: 0, to: 4, language: "en-US")
        #expect(t.map(\.start) == [0, 1, 3] && t[1].end == 3)
    }

    @Test func withoutSpeechTheWordsAreSpreadOverTheClip() {
        let t = Captions.times(line: "one two – three", heard: [], from: 0, to: 11, language: "en-US")
        #expect(t.map(\.word) == ["one", "two –", "three"])
        #expect(t.first?.start == 0 && abs((t.last?.end ?? 0) - 11) < 0.001)
        #expect(Captions.times(line: " – ", heard: [], from: 0, to: 1, language: "en-US").isEmpty)
    }

    @Test(arguments: [("ja-JP", "このアプリを使うと、毎日の睡眠をかんたんに記録できます。今日から始めましょう。"), ("zh-CN", "这个应用可以帮助你轻松记录每天的睡眠。今天就开始吧！")])
    func writingWithoutSpacesIsCutIntoReadableRows(_ language: String, _ line: String) throws {
        // Heard as other pieces than the script's words.
        let signs: [Character] = Array(line.filter(\.isLetter))
        var words: [HeardWord] = []
        for i in stride(from: 0, to: signs.count, by: 3) {
            let end: Int = min(i + 3, signs.count)
            let from: Double = Double(i) * 0.2
            let to: Double = Double(end) * 0.2
            words.append(HeardWord(start: from, end: to, text: String(signs[i..<end])))
        }
        let c = Captions.groups(Captions.times(line: line, heard: words, from: 0, to: 10, language: language))
        #expect(c.count >= 3 && c.map(\.text).joined() == line)
        for (a, b) in zip(c, c.dropFirst()) { #expect(a.end <= b.start && a.start < b.start) }
        // None is so long that it would be drawn smaller.
        for row in c { let drawn = try #require(try Overlay.text(row.text, .caption, centreY: 1_500)); #expect(drawn.extent.width < 990) }
        #expect(Captions.joined(words.map(\.text)) == String(signs) && Captions.joined(["Open", "the", "app"]) == "Open the app")
    }

    @Test func twoCaptionsNeverOverlap() {
        let words = heard((0..<12).map { (Double($0) * 0.1, Double($0) * 0.1 + 0.1, "word\($0),") })
        let c = Captions.groups(Captions.times(line: words.map(\.text).joined(separator: " "), heard: words, from: 0, to: 2, language: "en-US"))
        for (a, b) in zip(c, c.dropFirst()) { #expect(a.end <= b.start) }
    }
}
