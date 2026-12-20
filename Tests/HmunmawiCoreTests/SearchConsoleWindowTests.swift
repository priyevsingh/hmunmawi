import Foundation
import HmunmawiPluginKit
import Testing

@Suite struct SearchConsoleWindowTests {
    @Test func latestDateIsTheNewestDayGoogleReturned() {
        #expect(SearchConsoleWindow.latestDate(fromDailyKeys: ["2026-12-16", "2026-12-18", "2026-12-17"]) == "2026-12-18")
        #expect(SearchConsoleWindow.latestDate(fromDailyKeys: ["not-a-day", ""]) == nil)
        #expect(SearchConsoleWindow.latestDate(fromDailyKeys: []) == nil)
    }

    @Test func windowsEndOnThatLatestDay() {
        let windows = SearchConsoleWindow.windows(ending: "2026-12-18")
        #expect(windows?.end == "2026-12-18")
        #expect(windows?.start7 == "2026-12-12")
        #expect(windows?.start28 == "2026-11-21")
    }
}
