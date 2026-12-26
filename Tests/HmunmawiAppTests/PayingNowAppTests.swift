import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// Synthetic apps and numbers only.
@Suite struct PayingNowAppTests {
    /// A worker of your own sends fewer fields: the screens keep Apple's dated figure and claim nothing live.
    @Test func anOwnWorkersPaymentsLeaveApplesFigureAlone() {
        let now = Date(timeIntervalSince1970: 1_796_000_000), ms = now.timeIntervalSince1970 * 1000      // 30 Nov 2026
        let events = ["SUBSCRIBED", "DID_RENEW", "EXPIRED", "REFUND"].enumerated().compactMap { i, type -> StoredEvent? in
            LivePurchases.parseApplePayment(["type": type, "environment": "Production", "product": "app.weekly", "price": 4.0, "currency": "USD", "storefront": "USA",
                "bundleId": "com.example.alpha", "at": ms - 3_600_000, "autoRenew": 1, "purchased": ms - 3_600_000, "expires": ms + 86_400_000, "key": "k\(i)"],
                appName: { _ in "Alpha" })
                .map { StoredEvent(id: Int64(i), source: $0.source, kind: $0.kind, app: $0.app, payload: $0.payload, occurredAt: $0.occurredAt) }
        }
        #expect(events.count == 4)
        let p = PayingNow.make(reported: 6, reportDay: "2026-11-28", events: events, now: now)
        #expect(!p.live && p.now == 6 && p.autoRenewText == nil)
        #expect(p.sentence == "6 people were paying for your apps as of 28 Nov.")
        let earned = LiveEarnings.estimate(events: events, unitProceeds: ["app.weekly|USD": 3], afterDay: "2026-11-28", now: now)
        #expect(earned.counted == 0 && earned.pendingCount == 0)
        let notes = MRRNotes.make(mrrRows: [], latest: .init(day: "2026-11-28", mrr: 90, gross: 100, active: 6), liveEvents: events, unitProceeds: [:], unitMonths: [:], now: now)
        #expect(notes.live == nil && notes.sentences(money: { "\($0)" }) == "")
    }

    @MainActor @Test func aPaymentGoesToTheAppNamedInsideIt() throws {
        // The app isn't known yet, so its title alone would be cut to the first word.
        var item: [String: Any] = ["title": "Zed Planner Renewed", "uuid": "u1", "tags": "", "at": 1_796_000_000_000.0,
                                   "facts": ["app": "Zed Planner", "notificationType": "DID_RENEW", "price": 4.0]]
        let e = try #require(LivePurchases.shared.event(item))
        #expect(e.app == "Zed Planner" && e.payload[path: "label"]?.string == "Renewed" && e.kind == "revenue.renewal")
        item["facts"] = ["price": 4.0]
        #expect(LivePurchases.shared.event(item)?.app == "Zed")
    }

    @MainActor @Test func theShareCardNamesTheDayOfItsPayingCount() throws {
        let last = DayNumber.of("2026-11-28")!
        let daily = (0..<21).map { i in
            StoredEvent(id: Int64(i), source: "appstoreconnect", kind: "revenue.daily", app: "Alpha",
                        payload: .object(["day": .string(DayNumber.day(last - 20 + i)), "units": .number(3), "proceeds_usd": .number(2)]), occurredAt: Millis(i))
        }
        // The subscription report's newest day is one day behind the sales report's.
        let mrr = [MRRModel.Point(day: "2026-11-27", mrr: 50, gross: 60, active: 6)]
        let s = try #require(PeriodStats.make(.week, daily: daily, mrr: mrr))
        #expect(s.paying == 6 && s.payingDay == "2026-11-27")
        var o = CardOptions(); o.exact = false
        #expect(CardText.tiles(s, o).contains { $0.value == "6" && $0.label == "paying, 27 Nov" })
        #expect(CardText.caption(s, o).contains("6 paying, 27 Nov"))
        o.hero = .paying
        #expect(CardText.hero(s, o).label == "paying subscribers, 27 Nov")
        let week = try #require(WeeklyStats.make(daily: daily, mrr: mrr))
        #expect(week.paying == 6 && week.payingDay == "2026-11-27")
    }
}
