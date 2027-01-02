import Foundation
@testable import HmunmawiStudio
import Testing

struct StudioVarietyTests {
    struct Fixed: RandomNumberGenerator { var n: UInt64; mutating func next() -> UInt64 { n = n &* 6364136223846793005 &+ 1442695040888963407; return n } }

    @Test(arguments: StudioMood.allCases) func noPlaceComesBackBeforeAllHadTheirTurn(_ mood: StudioMood) {
        for seed in 1...20 {
            var g = Fixed(n: UInt64(seed)), before: [String] = []
            for _ in 0..<30 {
                let s = StudioScenes.pick(mood, before: before, using: &g)
                #expect(s.count <= 300)
                let place = StudioScenes.place(in: s)
                #expect(place != nil && !before.prefix(10).contains { StudioScenes.place(in: $0) == place })
                before.insert(s, at: 0)
            }
            #expect(Set(before.suffix(12).compactMap { StudioScenes.place(in: $0) }).count == 12)
        }
        let set = StudioScenes.set(mood)
        #expect(Set(set.places).count == 12 && Set(set.outfits).count == 6 && Set(set.poses).count == 4)
        #expect(set.places.map(\.count).max()! + set.outfits.map(\.count).max()! + set.poses.map(\.count).max()! + 12 <= 300)
    }

    @Test func kindsTakeTurnsAndNewsNeedsNews() {
        #expect(ShortKind.next(news: true, before: []) == .news)
        #expect(ShortKind.next(news: false, before: ["problem", nil]) == .talk)
        #expect(ShortKind.next(news: false, before: [nil, "problem"]) == .problem)
        #expect(ShortKind.next(news: false, before: ["from-a-newer-version"]) == .problem)
    }

    @Test func hintsPointOutRepeatsLengthAndClaims() {
        let good = ["Bad night? Check this first.", "It reads your sleep.", "It shows one score.", "That is Pulse."]
        #expect(ScriptCheck.hints(good, openings: ["Something else entirely here"], facts: "Pulse reads your sleep").isEmpty)
        #expect(ScriptCheck.hints(good, openings: ["Bad night? Check this first!"]).count == 1)
        #expect(ScriptCheck.hints(["Hi there", "The best app with 500 plans"], facts: "An app").first?.contains("500") == true)
        #expect(ScriptCheck.hints(["Hi there", "The best app with 500 plans"]).isEmpty)
        #expect(ScriptCheck.hints(["Hi there", "That is Pulse 1.6"], facts: "An app", topic: "What's new in Pulse 1.6").isEmpty)
        #expect(ScriptCheck.hints([String(repeating: "word ", count: 30)]).count == 2)
        #expect(ScriptCheck.hints([]).isEmpty && ScriptCheck.hints(["", "x"]).isEmpty)
    }

    @Test func olderFilesOpenAndFlowKeepsItsFingerprint() throws {
        var s = Short(app: "A", topic: "t", look: "l", language: "en-US", now: Date(timeIntervalSince1970: 0))
        s.lines = [.init(text: "one")]
        #expect(s.flowPrint(FlowAttempt.picture) == "a9103d01af7d8b1447070c1c7b563080b1a0e0d8782e07fde0522922f84fb5f7")
        let old = try JSONEncoder().encode(s)
        #expect(!String(decoding: old, as: UTF8.self).contains("openings"))
        #expect(try JSONDecoder().decode(Short.self, from: old) == s)
        s.kind = "from-a-newer-version"; s.openings = ["one", "two"]
        #expect(s.flowPrint(FlowAttempt.picture) == "a9103d01af7d8b1447070c1c7b563080b1a0e0d8782e07fde0522922f84fb5f7" && s.isSane)
        s.openings = Array(repeating: "x", count: 6)
        #expect(!s.isSane)
        let row = #"{"id":"a","folder":"/x","state":"idea","title":"T","app":"A","updated":0,"cleaned":false,"missing":false}"#
        #expect(try JSONDecoder().decode(ShortRow.self, from: Data(row.utf8)).look == nil)
    }

    @Test func otherFirstLinesComeInTheSameAnswer() {
        let s = StudioScript(answer: #"{"title":"T","lines":["a","b","c","d"],"openings":["a","x","","x","y","z"]}"#)
        #expect(s?.openings == ["x", "y"])
        #expect(StudioScript(answer: #"{"title":"T","lines":["a","b","c","d"]}"#)?.openings == [])
        let p = StudioScript.prompt(app: "A", topic: "t", look: "l", language: "en-US", kind: .problem, not: ["Old start"])
        #expect(p.contains("everyday problem") && p.contains("- Old start"))
    }
}
