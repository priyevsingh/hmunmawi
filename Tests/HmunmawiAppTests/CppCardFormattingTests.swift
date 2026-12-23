import Foundation
import Testing
@testable import HmunmawiApp

@Suite struct CppCardFormattingTests {
    @Test func cvrFormattingAndSourceTranslationsAreLaymanFriendly() {
        #expect(CppCardFormatting.percent(nil) == "-")
        #expect(CppCardFormatting.percent(.nan) == "-")
        #expect(CppCardFormatting.percent(0.1483) == "14.8%")
        #expect(CppCardFormatting.humanSource("Web Referrer") == "Mostly from Web links")
        #expect(CppCardFormatting.humanSource("App Store Search") == "From App Store search")
        #expect(CppCardFormatting.humanSource(nil) == nil)
    }

    @Test func comparisonBadgeGuardsTinySamplesAndHighlightsClearWinners() {
        let small = CppCardFormatting.WindowMetrics(json: .object([
            "views": .number(5), "downloads": .number(4), "cvr": .number(0.8),
        ]))
        let bigDefault = CppCardFormatting.WindowMetrics(json: .object([
            "views": .number(400), "downloads": .number(40), "cvr": .number(0.10),
        ]))
        let early = CppCardFormatting.comparisonBadge(page: small, defaultPage: bigDefault)
        #expect(early?.text == "Early sample")
        #expect(early?.tone == 0)

        let winner = CppCardFormatting.WindowMetrics(json: .object([
            "views": .number(120), "downloads": .number(18), "cvr": .number(0.15),
        ]))
        let winBadge = CppCardFormatting.comparisonBadge(page: winner, defaultPage: bigDefault)
        #expect(winBadge?.text == "+5.0% vs Default")
        #expect(winBadge?.tone == 1)

        let loser = CppCardFormatting.WindowMetrics(json: .object([
            "views": .number(100), "downloads": .number(6), "cvr": .number(0.06),
        ]))
        let loseBadge = CppCardFormatting.comparisonBadge(page: loser, defaultPage: bigDefault)
        #expect(loseBadge?.text == "-4.0% vs Default")
        #expect(loseBadge?.tone == -1)

        #expect(CppCardFormatting.barFill(cvr: 0.15, maxCVR: 0.15) == 1)
        #expect(CppCardFormatting.barFill(cvr: nil, maxCVR: 0.15) == 0)
    }

    @Test func emptyBannerReflectsWhetherDefaultPageHasTraffic() {
        let active30 = CppCardFormatting.emptyBannerText(window: .w30, latestDate: "2026-12-22", defaultViews: 93)
        #expect(active30.contains("last 30 days (as of 2026-12-22)"))
        #expect(active30.contains("93 views"))
        #expect(active30.contains("tracking is active"))
        #expect(!active30.contains("Wait 1-3 days after approval"))

        let active7NoDate = CppCardFormatting.emptyBannerText(window: .w7, latestDate: nil, defaultViews: 15)
        #expect(active7NoDate.contains("last 7 days."))
        #expect(!active7NoDate.contains("as of"))
        #expect(active7NoDate.contains("15 views"))

        let cold30 = CppCardFormatting.emptyBannerText(window: .w30, latestDate: "2026-12-22", defaultViews: 0)
        #expect(cold30.contains("0 opt-in visits reported in the last 30 days (as of 2026-12-22)"))
        #expect(cold30.contains("~5 opt-in visitors"))
        #expect(cold30.contains("1-3 days"))

        let cold7NoDate = CppCardFormatting.emptyBannerText(window: .w7, latestDate: nil, defaultViews: 0)
        #expect(cold7NoDate.contains("0 opt-in visits reported in the last 7 days."))
        #expect(!cold7NoDate.contains("as of"))
    }
}
