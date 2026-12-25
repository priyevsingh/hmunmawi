import Foundation
import Testing
@testable import HmunmawiCore

/// One fact, one number: two screens never give different answers to the same question.
@Suite struct OneNumberTests {
    private func sale(_ day: Int, _ units: Double, source: String = "appstoreconnect", id: Int64 = 0) -> StoredEvent {
        StoredEvent(id: id, source: source, kind: "revenue.daily", app: "A",
                    payload: .object(["day": .string(DayNumber.day(day)), "units": .number(units), "proceeds_usd": .number(units)]),
                    occurredAt: Millis(day) * 86_400_000)
    }
    private func versions(_ v: String) -> StoredEvent {
        StoredEvent(id: 0, source: "x", kind: "versions.snapshot", app: "A",
                    payload: .object(["versions": .array([.object(["version": .string(v), "created": .string("2026-10-20T10:00:00Z")])])]), occurredAt: 0)
    }

    @Test func theVersionListAndTheReportCardAgree() throws {
        let live = try #require(DayNumber.of("2026-12-08"))
        // No row on two days without a sale, and a second sender repeating every day with an older figure.
        let apple = ((live - 7)...(live + 8)).filter { $0 != live - 2 && $0 != live + 3 }.map { sale($0, $0 < live ? 4 : 6, id: Int64($0)) }
        let feed = ((live - 7)...(live + 8)).map { sale($0, 1, source: "scriptfeed", id: Int64($0) + 100_000) }
        // Hmunmawi noticed the change a day late; Apple's own day is what counts.
        let seenLate = [("1.9", -5), ("2.0", 1)].map { v, d in
            StoredEvent(id: 0, source: "x", kind: "release.snapshot", app: "A", payload: .object(["live_version": .string(v)]),
                        occurredAt: Millis(live + d) * 86_400_000 + 43_200_000)
        }
        let entry = try #require(ReleaseTimeline.build(versions: versions("2.0"), history: seenLate, daily: feed + apple,
                                                       publicLive: (version: "2.0", day: "2026-12-08")).first)
        let e = try #require(entry.effect)
        let report = try #require(ReleaseReport.make(app: "A", version: "2.0", liveDay: "2026-12-08", newestDay: DayNumber.day(live + 8),
                                                     crash: [], daily: DailyEvents.oneSourcePerDay(feed + apple), subs: [], snapshots: []))
        let m = try #require(report.measures.first { $0.name == "Downloads a day" })
        #expect(m.before == String(format: "%.1f", e.downloadsBefore) && m.after == String(format: "%.1f", e.downloadsAfter))
        #expect(e.complete && e.daysAfter == 7)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        #expect(f.string(from: try #require(entry.liveSeenAt)) == "2026-12-08")
    }

    @Test func theFigureBesideARollingTotalIsTheOneInItsSentence() throws {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func metric(_ v: [Double]) -> Metric {
            Metric(key: "k", name: "Seen on Google, 7 days", app: "Site", better: .up, isCount: false, isMoney: false,
                   points: v.enumerated().map { (start.addingTimeInterval(Double($0.offset) * 86_400), $0.element) })
        }
        let before = [2300.0, 2310, 2290, 2320, 2300, 2310, 2290, 2305, 2300, 2310]
        let f = try #require(InsightEngine.newLevel(metric(before + [3300, 3350, 3400, 3420, 3450, 3500, 3600, 3700, 3900, 4048])))
        #expect(f.title.contains("4,048") && f.evidence == "up to 4,048", "\(f.title) | \(f.evidence)")
        #expect(f.deltaPercent == 76)
        // Back where it started: not told as "up".
        #expect(InsightEngine.newLevel(metric(before + [3300, 3350, 3400, 3420, 3450, 3500, 3600, 3700, 3900, 2200])) == nil)
    }
}
