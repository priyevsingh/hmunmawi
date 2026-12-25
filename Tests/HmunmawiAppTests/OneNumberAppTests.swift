import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

@MainActor
@Suite struct OneNumberAppTests {
    @Test func reachWithoutAScriptFeedAddsYourConnections() {
        let g: JSONValue = .object(["impressions_28d": .number(900)]), b: JSONValue = .object(["impressions_28d": .number(60)])
        let y: JSONValue = .object(["views_28d": .number(40)])
        #expect(ReachTotal.seen(flow: nil, google: [g], bing: [b], youtube: [y]) == 1000)
        #expect(ReachTotal.seen(flow: nil, google: [], bing: [], youtube: [.object(["subscribers": .number(8)])]) == nil)   // not measured is not 0
        let flow: JSONValue = .object(["sources": .array([.object(["value": .number(5)]), .object(["value": .number(7)])])])
        #expect(ReachTotal.seen(flow: flow, google: [g], bing: [], youtube: []) == 12)
    }

    @Test func aDateTomorrowIsOneDayAwayAtAnyHour() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = try #require(TimeZone(identifier: "UTC"))
        let morning = Date(timeIntervalSince1970: 1_798_156_800), late = morning.addingTimeInterval(23 * 3600)
        let tomorrow = morning.addingTimeInterval(86_400 + 3600)
        for now in [morning, late] { #expect(ExpiryWatch.daysLeft(tomorrow, now: now, calendar: cal) == 1) }
        #expect(ExpiryWatch.daysLeft(morning, now: late, calendar: cal) == 0)
        #expect(ExpiryWatch.daysLeft(morning.addingTimeInterval(-3600), now: late, calendar: cal) == -1)
    }

    @Test func theShareCardNeverSaysSteadyWithoutAnEarlierReading() throws {
        var o = CardOptions(); o.exact = false
        let daily = (0..<21).map { i in
            StoredEvent(id: Int64(i), source: "appstoreconnect", kind: "revenue.daily", app: "AppA",
                        payload: .object(["day": .string(DayNumber.day(DayNumber.of(Date.now.localDay)! - 21 + i)), "units": .number(3), "proceeds_usd": .number(2)]), occurredAt: Millis(i))
        }
        let mrr = [MRRModel.Point(day: DayNumber.day(DayNumber.of(Date.now.localDay)! - 1), mrr: 50, gross: 60, active: 9)]
        let s = try #require(PeriodStats.make(.week, daily: daily, mrr: mrr))
        #expect(s.mrrUSD == 50 && s.mrrChange == nil)
        #expect(!CardText.tiles(s, o).contains { $0.label == "MRR" })
        #expect(!CardText.caption(s, o).contains("steady"))
    }
}
