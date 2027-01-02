import Foundation
import HmunmawiStudio
import NaturalLanguage

/// One spoken word as the speech recognition heard it, in seconds from the clip's start.
public struct HeardWord: Sendable, Equatable {
    public var start: Double
    public var end: Double
    public var text: String
    public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
}

/// Puts the script's words on the times at which they were really said.
enum Captions {
    private struct Piece { var text: String; var start = 0.0; var end = 0.0; var known = false }

    // MARK: Chinese and Japanese, written without spaces and twice as wide

    private static func isWide(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        switch v { case 0x2E80...0x312F, 0x3190...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF: return true; default: return false }
    }
    /// Room a text needs, counted in Latin letters.
    private static func room(_ s: String) -> Int { s.reduce(0) { $0 + (isWide($1) ? 2 : 1) } }

    /// One text, with a space only where the writing has one.
    static func joined(_ words: [String]) -> String {
        words.reduce(into: "") { out, w in
            if let a = out.last, let b = w.first, !isWide(a), !isWide(b) { out += " " }
            out += w
        }
    }

    /// The words of a line, each with the punctuation that belongs to it.
    private static func words(_ line: String) -> [String] {
        line.split(whereSeparator: \.isWhitespace).map(String.init).flatMap { part -> [String] in
            guard part.contains(where: isWide) else { return [part] }
            let reader = NLTokenizer(unit: .word)
            reader.string = part
            let starts = reader.tokens(for: part.startIndex..<part.endIndex).dropFirst().map { token in
                // An opening bracket goes with what follows it.
                var at = token.lowerBound
                while at > part.startIndex, "「『（【《〈“(".contains(part[part.index(before: at)]) { at = part.index(before: at) }
                return at
            }
            let cuts = [part.startIndex] + starts.filter { $0 > part.startIndex } + [part.endIndex]
            return zip(cuts, cuts.dropFirst()).map { String(part[$0..<$1]) }
        }
    }

    /// Lower case, letters only, numbers written out ("28" and "twenty-eight" become the same words).
    /// Chinese and Japanese come as single signs, because speech recognition cuts their words elsewhere.
    static func pieces(_ word: String, language: String) -> [String] {
        let locale = Locale(identifier: language)
        var plain = word.lowercased(with: locale).replacingOccurrences(of: "’", with: "'")
        let trimmed = plain.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if trimmed.first?.isNumber == true {
            let reader = NumberFormatter()
            reader.locale = Locale(identifier: "en_US_POSIX"); reader.numberStyle = .decimal
            let speller = NumberFormatter()
            speller.locale = locale; speller.numberStyle = .spellOut
            if let n = reader.number(from: trimmed), let spelled = speller.string(from: n) { plain = spelled.lowercased(with: locale) }
        }
        plain = plain.replacingOccurrences(of: "'", with: "")
        return plain.split { !$0.isLetter && !$0.isNumber }.flatMap { $0.contains(where: isWide) ? $0.map(String.init) : [String($0)] }
    }

    /// How alike two texts are once written the same way, 0 to 1.
    static func likeness(_ a: String, _ b: String, language: String) -> Double {
        func letters(_ s: String) -> [Character] {
            Array(s.split(whereSeparator: \.isWhitespace).flatMap { pieces(String($0), language: language) }.joined())
        }
        let x = letters(a), y = letters(b)
        guard !x.isEmpty || !y.isEmpty else { return 1 }
        return 2 * Double(matches(x, y).count) / Double(x.count + y.count)
    }

    /// Longest common subsequence, as pairs of positions.
    private static func matches<T: Equatable>(_ x: [T], _ y: [T]) -> [(Int, Int)] {
        var table = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in stride(from: x.count - 1, through: 0, by: -1) {
            for j in stride(from: y.count - 1, through: 0, by: -1) {
                table[i][j] = x[i] == y[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var i = 0, j = 0, out: [(Int, Int)] = []
        while i < x.count, j < y.count {
            if x[i] == y[j] { out.append((i, j)); i += 1; j += 1 } else if table[i + 1][j] >= table[i][j + 1] { i += 1 } else { j += 1 }
        }
        return out
    }

    /// Start and end of every script word. Words that weren't recognised share the time between their neighbours.
    static func times(line: String, heard: [HeardWord], from: Double, to: Double, language: String) -> [(word: String, start: Double, end: Double)] {
        let words = words(line)
        var script: [Piece] = [], owner: [Int] = []
        for (i, w) in words.enumerated() { for p in pieces(w, language: language) { script.append(Piece(text: p)); owner.append(i) } }
        guard !script.isEmpty else { return [] }

        var spoken: [Piece] = []
        for w in heard {
            let parts = pieces(w.text, language: language)
            let letters = Double(max(1, parts.reduce(0) { $0 + $1.count }))
            var at = w.start
            for p in parts {
                let end = at + (w.end - w.start) * Double(p.count) / letters
                spoken.append(Piece(text: p, start: at, end: end)); at = end
            }
        }
        for (i, j) in matches(script.map(\.text), spoken.map(\.text)) {
            script[i].start = spoken[j].start; script[i].end = spoken[j].end; script[i].known = true
        }
        var i = 0
        while i < script.count {
            guard !script[i].known else { i += 1; continue }
            var j = i
            while j < script.count, !script[j].known { j += 1 }
            let a = i > 0 ? script[i - 1].end : (spoken.first?.start ?? from)
            let b = max(a, j < script.count ? script[j].start : (spoken.last?.end ?? to))
            let letters = Double(script[i..<j].reduce(0) { $0 + $1.text.count })
            var at = a
            for k in i..<j {
                script[k].start = at
                at += (b - a) * Double(script[k].text.count) / letters
                script[k].end = at; script[k].known = true
            }
            i = j
        }
        // A "word" without letters (a dash) has no time of its own and goes with the one before it.
        var out: [(word: String, start: Double, end: Double)] = []
        for (index, word) in words.enumerated() {
            let mine = owner.indices.filter { owner[$0] == index }
            if let first = mine.first, let last = mine.last {
                out.append((word, script[first].start, script[last].end))
            } else if let last = out.indices.last { out[last].word = joined([out[last].word, word]) }
        }
        return out
    }

    /// Short groups of words, ending at a pause in the sentence where there is one.
    static func groups(_ timed: [(word: String, start: Double, end: Double)]) -> [StudioResult.Caption] {
        func pauses(_ s: String) -> Bool { s.last.map { ".,:!?;…、。，．！？：；".contains($0) } ?? false }
        var groups: [StudioResult.Caption] = [], open: StudioResult.Caption?
        for t in timed {
            var g = open ?? .init(start: t.start, end: t.end, text: "")
            g.text = joined([g.text, t.word])
            g.end = t.end
            open = g
            if room(g.text) >= 14 || (pauses(t.word) && room(g.text) > 5) { groups.append(g); open = nil }
        }
        if let open { groups.append(open) }
        var merged: [StudioResult.Caption] = []
        for g in groups {
            if let last = merged.last, room(g.text) < 8, !pauses(last.text), room(last.text) + room(g.text) < 26 {
                merged[merged.count - 1].text = joined([last.text, g.text])
                merged[merged.count - 1].end = g.end
            } else { merged.append(g) }
        }
        // Long enough to read, never two at once, and no flicker in a tiny gap.
        for i in merged.indices {
            merged[i].end = max(merged[i].end, merged[i].start + 0.35)
            if i + 1 < merged.count, merged[i + 1].start - merged[i].end < 0.2 { merged[i].end = max(merged[i].start, merged[i + 1].start) }
        }
        return merged
    }
}
