import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct CrashDayTests {
    func issue(_ id: String, _ title: String, app: String = "Body Vitals", count: Int, first: String?, last: String?, category: String = "") -> SentryIssues.Issue {
        SentryIssues.Issue(id: id, title: title, project: app, category: category, level: "fatal", count: count, firstSeen: first, lastSeen: last)
    }

    @Test func anIssueSeenOnTheDayLinesUp() {
        let a = issue("1", "EXC_BREAKPOINT in cast", count: 64, first: "2026-12-01T21:27:19Z", last: "2026-12-05T03:34:43Z")
        let b = issue("2", "WatchdogTermination", count: 57, first: "2026-12-11T09:06:00Z", last: "2026-12-11T09:48:00Z")
        #expect(CrashDay.likelyIssues([a, b], app: "Body Vitals", day: "2026-12-11").map(\.id) == ["2"])
        #expect(CrashDay.likelyIssues([a, b], app: "Body Vitals", day: "2026-12-03").map(\.id) == ["1"])
        #expect(CrashDay.likelyIssues([a, b], app: "Body Vitals", day: "2026-12-08").isEmpty)
    }

    @Test func otherAppsHangsAndNonAppIssuesAreLeftOut() {
        let day = "2026-12-11"
        let items = [issue("1", "Crash", app: "Presence", count: 5, first: "2026-12-11T01:00:00Z", last: "2026-12-11T02:00:00Z"),
                     issue("2", "App Hang Fully Blocked: hanging", count: 9, first: "2026-12-11T01:00:00Z", last: "2026-12-11T02:00:00Z"),
                     issue("3", "Cron failure: x", count: 9, first: "2026-12-11T01:00:00Z", last: "2026-12-11T02:00:00Z", category: "cron")]
        #expect(CrashDay.likelyIssues(items, app: "Body Vitals", day: day).isEmpty)
        #expect(CrashDay.likelyIssues(items, app: "Presence", day: day).map(\.id) == ["1"])
    }

    @Test func withoutALastSeenOnlyTheFirstSeenDayCounts() {
        let a = issue("1", "Crash", count: 3, first: "2026-12-11T10:00:00Z", last: nil)
        #expect(CrashDay.likelyIssues([a], app: "Body Vitals", day: "2026-12-11").count == 1)
        #expect(CrashDay.likelyIssues([a], app: "Body Vitals", day: "2026-12-12").isEmpty)
    }

    @Test func mostFrequentFirstAndAtMostThree() {
        let items = (1...5).map { issue("\($0)", "Crash \($0)", count: $0 * 10, first: "2026-12-11T01:00:00Z", last: "2026-12-11T02:00:00Z") }
        #expect(CrashDay.likelyIssues(items, app: "Body Vitals", day: "2026-12-11").map(\.id) == ["5", "4", "3"])
    }
}
