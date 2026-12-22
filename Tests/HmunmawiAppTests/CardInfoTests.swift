import Foundation
import HmunmawiCore
import HmunmawiProtocol
import Testing
@testable import HmunmawiApp

@Suite struct CardInfoTests {
    @Test func earlierAdviceShowsBeforeAndAfter() {
        func mark(_ b: Double?, _ a: Double?, _ r: String, _ k: Suggestion.Kind = .pageTitle) -> PlaybookStore.Mark {
            .init(state: "done", at: .now, kind: k, title: "/page/: seen 105 times at position 4.5, clicked 0", baseline: b, higherIsBetter: true, result: r, after: a)
        }
        #expect(mark(0, 3, "worked").outcome == "/page/: clicks went 0 → 3 after 14 days")
        #expect(mark(1, 1, "no change").outcome == "/page/: clicks stayed at 1 after 14 days")
        #expect(mark(9, 8, "no change").outcome.hasSuffix("9 → 8 after 14 days, no clear change"))
    }

    @Test func monthBarsSayWhereTheyComeFrom() {
        let feed = MonthBars.Month(label: "Oct 2026", short: "Oct", byApp: [("A", 1)], fromFeed: true)
        let apple = MonthBars.Month(label: "Oct 2026", short: "Oct", byApp: [("A", 1)])
        let daily = MonthBars.Month(label: "Dec 2026", short: "Dec", byApp: [("A", 1)], estimate: true)
        #expect(MonthBars.barsNote([feed, daily]).contains("earnings feed") && MonthBars.barsNote([feed, daily]).contains("Paler"))
        #expect(MonthBars.barsNote([apple]).contains("Apple's monthly reports") && !MonthBars.barsNote([apple]).contains("Paler"))
    }

    /// Cards that show no measured number, or already print the period and the source beside their title.
    private static let withoutInfo: Set<String> = [
        "AI job pause", "Needs you", "Next steps", "Your projects", "Get set up", "Leftover Safari tabs", "Expiry watchdog", "Who runs what",
        "This week", "Next version", "Out in the world", "Payday & profit", "AI & subscriptions", "Your journey",
        "Why people stop paying", "How people find \\(app)", "How v\\(live.version) did", "Still opening \\(ComingSoon.shortName(app))",
        "Quick add", "Add subscribers", "Release automation · \\(targetApp)", "Recent auto-updates", "Subscribers", "Release notifications", "Needs your OK",
    ]

    /// Every card on a page says what its number counts, unless it is on the list above. A new card without an ⓘ fails here.
    @Test func everyMainCardHasAnInfoText() throws {
        let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/HmunmawiApp")
        var checked = 0, missing: [String] = []
        for file in try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in ["CardHeader(", "StoryColumn("] {
                var rest = text[...]
                while let hit = rest.range(of: name) {
                    let call = Self.call(rest[hit.upperBound...])
                    rest = rest[hit.upperBound...]
                    guard let title = Self.title(call), !Self.withoutInfo.contains(title) else { continue }
                    checked += 1
                    if !call.contains("info:") { missing.append("\(file.lastPathComponent): \(title)") }
                }
            }
        }
        #expect(checked > 15)
        #expect(missing.isEmpty, "Cards without an ⓘ: \(missing.joined(separator: ", "))")
    }

    /// The text up to the bracket that closes the call.
    private static func call(_ s: Substring) -> String {
        var depth = 1, out = ""
        for c in s { if c == "(" { depth += 1 }; if c == ")" { depth -= 1; if depth == 0 { break } }; out.append(c) }
        return out
    }
    private static func title(_ call: String) -> String? {
        guard let a = call.range(of: "title: \"") else { return nil }
        let after = call[a.upperBound...]
        return after.range(of: "\", tint").map { String(after[..<$0.lowerBound]) } ?? after.firstIndex(of: "\"").map { String(after[..<$0]) }
    }

    @Test func sourceNamesMatchTheAddOns() throws {
        let addOns = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "AddOns")
        for dir in try FileManager.default.contentsOfDirectory(at: addOns, includingPropertiesForKeys: nil) {
            guard let data = try? Data(contentsOf: dir.appending(path: "manifest.json")),
                  let m = try JSONSerialization.jsonObject(with: data) as? [String: Any], let id = m["id"] as? String, let name = m["name"] as? String else { continue }
            #expect(SourceNames.name(id) == name)
        }
    }
}
