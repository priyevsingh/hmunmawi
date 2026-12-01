import Foundation
import Testing
import HmunmawiCore
@testable import HmunmawiApp

@Suite struct PaydayLayoutQuotaTests {

    // MARK: section card width

    @Test func fourFiguresWrapWhenTheCardIsNarrowerThanFourColumns() {
        #expect(SectionLayout.figureColumns(count: 4, width: 800) == 4)
        #expect(SectionLayout.figureColumns(count: 4, width: 470) == 4)   // 4×110 + 3×10
        #expect(SectionLayout.figureColumns(count: 4, width: 350) == 3)
        #expect(SectionLayout.figureColumns(count: 4, width: 230) == 2)
        #expect(SectionLayout.figureColumns(count: 4, width: 100) == 1)
        #expect(SectionLayout.figureColumns(count: 2, width: 800) == 2)
    }

    @Test func tableAndFourFigureCardsTakeAFullGridRow() {
        #expect(SectionLayout.needsFullWidth(figures: 4, hasTable: false, hasChildren: false))
        #expect(SectionLayout.needsFullWidth(figures: 1, hasTable: true, hasChildren: false))
        #expect(SectionLayout.needsFullWidth(figures: 2, hasTable: false, hasChildren: true))
        #expect(!SectionLayout.needsFullWidth(figures: 2, hasTable: false, hasChildren: false))
    }

    @Test func aFullWidthCardDoesNotShareItsRow() {
        // Blog posts (full width) beside "AI reading your sites" must not sit in the same row.
        let rows = EqualRowsPlanning.rows(count: 3, fullWidth: [true, false, false], columns: 2)
        #expect(rows == [0..<1, 1..<3])
        let allWide = EqualRowsPlanning.rows(count: 2, fullWidth: [true, true], columns: 2)
        #expect(allWide == [0..<1, 1..<2])
        let none = EqualRowsPlanning.rows(count: 4, fullWidth: [false, false, false, false], columns: 2)
        #expect(none == [0..<2, 2..<4])
    }

    // MARK: Claude usage windows

    @Test func claudeTeamShowsTheWeeklyLimitWhenItIsHigherThanTheSession() {
        // Today's team.json: session 22% (resets later tonight), week 100%, no weekly reset in older files.
        let now = Date(timeIntervalSince1970: 1_795_963_399)   // 29 Nov 2026, 20:13 IST
        let root: [String: Any] = [
            "used": 22,
            "resets_at": 1_795_975_140,                         // session, 23:29 IST
            "updated": 1_795_963_399.127,
            "detail": ["Current session": 22, "Current week (all models)": 100]
        ]
        let r = UsageWatch.reading(fromClaudeFile: root, account: "team", now: now)
        #expect(r.service == "Claude")
        #expect(r.detail == "Team · week")
        #expect(r.usedPercent == 100)
        #expect(r.resets == nil)                                 // don't borrow the session's reset for the week
        #expect(UsageWatch.providerPauseLine([r], now: now)?.contains("weekly limit reached") == true)
        #expect(UsageWatch.providerPauseLine([r], now: now)?.contains("AI jobs wait") == true)
    }

    @Test func claudeTeamUsesTheWeeklyResetWhenTheFileListsWindows() {
        let now = Date(timeIntervalSince1970: 1_795_963_399)
        let weekReset = 1_796_292_000.0                          // Thu 3 Dec 2026, 15:30 IST
        let root: [String: Any] = [
            "used": 22,
            "resets_at": 1_795_975_140,
            "updated": 1_795_963_399.0,
            "detail": ["Current session": 22, "Current week (all models)": 100],
            "windows": [
                ["name": "Current session", "used": 22, "resets_at": 1_795_975_140],
                ["name": "Current week (all models)", "used": 100, "resets_at": weekReset],
            ]
        ]
        let r = UsageWatch.reading(fromClaudeFile: root, account: "team", now: now)
        #expect(r.usedPercent == 100)
        #expect(r.resets == Date(timeIntervalSince1970: weekReset))
        #expect(r.detail == "Team · week")
        let line = UsageWatch.providerPauseLine([r], now: now) ?? ""
        #expect(line.contains("weekly limit reached"))
        #expect(line.contains("wait until Thu 3 Dec 15:30 IST"))
        #expect(AIPolicyDisplay.formatResetIST(epoch: 1_796_291_940) == "Thu 3 Dec 15:29 IST")
        #expect(AIPolicyDisplay.formatResetIST(epoch: 1_796_292_000) == "Thu 3 Dec 15:30 IST")
    }

    @Test func aStaleWeeklyHundredInAnOldFileIsNotTreatedAsALiveLimit() {
        // personal.json was last written 31 Oct, with a leftover "week: 100" and a session reset that already passed.
        let now = Date(timeIntervalSince1970: 1_795_963_399)     // 29 Nov
        let root: [String: Any] = [
            "used": 2,
            "resets_at": 1_793_430_600,                         // 31 Oct 2026
            "updated": 1_793_412_972.9,
            "detail": ["Current session": 2, "Current week (all models)": 100]
        ]
        let r = UsageWatch.reading(fromClaudeFile: root, account: "personal", now: now)
        #expect(r.usedPercent == 2)                              // fall back to the session, not a stale week
        #expect(r.resets == Date(timeIntervalSince1970: 1_793_430_600))
        #expect(UsageWatch.providerPauseLine([r], now: now) == nil)
    }

    @Test func menuBarPauseHeadlineFollowsTheWeeklyLimitWhenThePolicyFileIsNotBlocked() {
        let now = Date(timeIntervalSince1970: 1_795_963_399)
        let weekReset = 1_796_291_940.0
        let root: [String: Any] = [
            "used": 22, "resets_at": 1_795_975_140, "updated": 1_795_963_399.0,
            "windows": [
                ["name": "Current session", "used": 22, "resets_at": 1_795_975_140],
                ["name": "Current week (all models)", "used": 100, "resets_at": weekReset],
            ]
        ]
        let r = UsageWatch.reading(fromClaudeFile: root, account: "team", now: now)
        let line = UsageWatch.pauseHeadline(blocked: false, policyHeadline: "Claude · Team: AI jobs are running (not paused)",
                                           readings: [r], now: now)
        #expect(line.contains("weekly limit reached"))
        #expect(!line.contains("are running"))
        // A manual policy pause still wins, so you can see the pause you set.
        let manual = UsageWatch.pauseHeadline(blocked: true, policyHeadline: "Claude · Team paused until you clear it",
                                              readings: [r], now: now)
        #expect(manual == "Claude · Team paused until you clear it")
    }
}
