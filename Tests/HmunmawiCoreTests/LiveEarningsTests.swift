import Foundation
import Testing
import HmunmawiPluginKit
@testable import HmunmawiCore

/// Synthetic products, prices and days only.
@Suite struct LiveEarningsTests {
    private let table: [String: Double] = ["app.weekly|USD": 2.0, "app.weekly|EUR": 1.5, "app.yearly|USD": 20.0]
    /// The customer price each of those was paid for.
    private let prices: [String: Double] = ["app.weekly|USD": 2.99, "app.weekly|EUR": 3.49, "app.yearly|USD": 29.99]
    /// 29 Nov 2026, 18:00 UTC = 10:00 on the 29th in Los Angeles.
    private let now = Date(timeIntervalSince1970: 1_796_000_000 + 0)

    private func at(_ iso: String) -> Date { try! Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    private func live(_ iso: String, product: String = "app.weekly", cur: String = "USD", price: Double? = 2.99, kind: String = "revenue.purchase",
                      env: String = "Production", uuid: String = UUID().uuidString, id: Int64 = 1, bought: String? = nil) -> StoredEvent {
        StoredEvent(id: id, source: "live", kind: kind, app: "Alpha",
                    payload: .object(["uuid": .string(uuid),
                                      "facts": .object(["at": .string(iso), "currency": .string(cur), "environment": .string(env),
                                                        "productId": .string(product), "price": price.map(JSONValue.number) ?? .null,
                                                        "purchaseDate": .string(bought ?? iso)])]),
                    occurredAt: Int64(at(iso).timeIntervalSince1970 * 1000))
    }

    private func estimate(_ events: [StoredEvent], table: [String: Double]? = nil, after: String = "2026-11-27", now: Date? = nil) -> LiveEarnings {
        LiveEarnings.estimate(events: events, unitProceeds: table ?? self.table, unitPrices: prices, afterDay: after, now: now ?? at("2026-11-29T20:00:00.000Z"))
    }

    @Test func aPurchaseIsTheUnitNetNotTheCustomersPrice() {
        let r = estimate([live("2026-11-28T15:00:00.000Z"), live("2026-11-29T05:00:00.000Z", cur: "EUR", price: 3.49)])
        #expect(abs(r.netUSD - 3.5) < 1e-9 && r.counted == 2 && r.pendingCount == 0)   // 2.0 + 1.5, never 2.99 + 3.49
    }

    @Test func sandboxIsIgnored() {
        #expect(estimate([live("2026-11-28T15:00:00.000Z", env: "Sandbox")]).counted == 0)
        #expect(estimate([live("2026-11-28T15:00:00.000Z", env: "Sandbox")]).pendingCount == 0)
    }

    @Test func aRefundSubtractsTheUnitNet() {
        let r = estimate([live("2026-11-28T15:00:00.000Z"), live("2026-11-28T16:00:00.000Z", kind: "revenue.refund")])
        #expect(abs(r.netUSD) < 1e-9 && r.counted == 2)
        let only = estimate([live("2026-11-28T16:00:00.000Z", product: "app.yearly", price: 29.99, kind: "revenue.refund")])
        #expect(abs(only.netUSD + 20) < 1e-9)
    }

    @Test func aPartialRefundTakesItsShare() {
        // The notification carries the amount given back: a fifth of the yearly price.
        let r = estimate([live("2026-11-28T16:00:00.000Z", product: "app.yearly", price: 29.99 / 5, kind: "revenue.refund")])
        #expect(abs(r.netUSD + 4) < 1e-9 && r.pendingCount == 0)
    }

    @Test func aRefundThatCantBeSizedWaitsForApplesReport() {
        let refund = live("2026-11-28T16:00:00.000Z", kind: "revenue.refund")
        let noTablePrice = LiveEarnings.estimate(events: [refund], unitProceeds: table, afterDay: "2026-11-27", now: at("2026-11-29T20:00:00.000Z"))
        #expect(noTablePrice.netUSD == 0 && noTablePrice.pendingCount == 1 && noTablePrice.pendingRefunds == 1)
        let noAmount = estimate([live("2026-11-28T16:00:00.000Z", price: nil, kind: "revenue.refund")])
        #expect(noAmount.netUSD == 0 && noAmount.pendingRefunds == 1)
    }

    @Test func anotherPriceOfTheSameProductIsScaled() {
        let twice = live("2026-11-28T15:00:00.000Z", price: 5.98)
        #expect(abs(estimate([twice]).netUSD - 4) < 1e-9 && estimate([twice]).unscaled == 0)
        // The price the table was learned at isn't known: counted as it is, and said so.
        let plain = LiveEarnings.estimate(events: [twice], unitProceeds: table, afterDay: "2026-11-27", now: at("2026-11-29T20:00:00.000Z"))
        #expect(abs(plain.netUSD - 2) < 1e-9 && plain.unscaled == 1)
    }

    // MARK: the day Apple files a payment under

    /// Announced at 20:00 on the 27th in Los Angeles for a period that starts at 04:00 on the 28th.
    private var announcedEarly: StoredEvent { live("2026-11-28T04:00:00.000Z", kind: "revenue.renewal", bought: "2026-11-28T12:00:00.000Z") }
    private func filed(_ events: [StoredEvent], _ units: [String: [String: Double]], after: String = "2026-11-27", now: String = "2026-11-29T20:00:00.000Z") -> LiveEarnings {
        LiveEarnings.estimate(events: events, unitProceeds: table, unitPrices: prices, reportedByDay: units, afterDay: after, now: at(now))
    }

    @Test func aRenewalBelongsToItsPurchaseDate() {
        #expect(estimate([announcedEarly]).counted == 1)
        // Its day hasn't begun yet: not today's money.
        #expect(estimate([announcedEarly], after: "2026-11-26", now: at("2026-11-28T05:00:00.000Z")).counted == 0)
    }

    @Test func aPaymentFiledADayEarlyIsNotCountedTwice() {
        #expect(filed([announcedEarly], ["2026-11-27": [:]]).counted == 1)
        #expect(filed([announcedEarly], ["2026-11-27": ["app.weekly|USD": 1]]).counted == 0)
        // One early, one of the next day's own: only the early one is left out.
        let own = live("2026-11-28T18:00:00.000Z", kind: "revenue.renewal")
        #expect(filed([announcedEarly, own], ["2026-11-27": ["app.weekly|USD": 1]]).counted == 1)
    }

    @Test func aPaymentFiledADayLateDoesNotVanish() {
        let bought = live("2026-11-28T03:00:00.000Z")                       // 19:00 on the 27th in Los Angeles
        #expect(filed([bought], ["2026-11-27": ["app.weekly|USD": 1]]).counted == 0)      // in the report
        #expect(filed([bought], ["2026-11-27": [:]]).counted == 1)                        // not in it yet
        // The next report holds it: closed, not late again.
        let next: [String: [String: Double]] = ["2026-11-27": [:], "2026-11-28": ["app.weekly|USD": 1]]
        #expect(filed([bought], next, after: "2026-11-28").counted == 0)
    }

    @Test func anUnknownProductOrCurrencyIsPendingNotAddedToTheNumber() {
        let r = estimate([live("2026-11-28T15:00:00.000Z", product: "app.new"), live("2026-11-28T15:05:00.000Z", cur: "JPY", price: 600),
                          live("2026-11-28T15:10:00.000Z")])
        #expect(r.pendingCount == 2 && abs(r.netUSD - 2.0) < 1e-9)
        #expect(r.pendingGross == ["USD": 2.99, "JPY": 600])                       // gross is reported beside, never in the net
        let refund = estimate([live("2026-11-28T15:00:00.000Z", product: "app.new", price: 5, kind: "revenue.refund")])
        #expect(refund.pendingCount == 1 && refund.netUSD == 0 && refund.pendingGross == ["USD": -5])
    }

    @Test func freeIsZeroNotPending() {
        let r = estimate([live("2026-11-28T15:00:00.000Z", product: "app.new", price: 0)])
        #expect(r.pendingCount == 0 && r.counted == 0 && r.netUSD == 0)
    }

    @Test func daysOnOrBeforeTheReportsNewestDayAreIgnored() {
        // The report ends on the 27th (Los Angeles): events on the 27th are in Apple's rows already.
        let r = estimate([live("2026-11-27T20:00:00.000Z"), live("2026-11-27T07:00:00.000Z"), live("2026-11-26T12:00:00.000Z"), live("2026-11-28T09:00:00.000Z")])
        #expect(r.counted == 1 && r.fromDay == "2026-11-28")
        // 2026-11-28T07:59Z is 23:59 on the 27th in Los Angeles, 08:00Z is the 28th's first moment.
        #expect(estimate([live("2026-11-28T07:59:00.000Z")]).counted == 0)
        #expect(estimate([live("2026-11-28T08:00:00.000Z")]).counted == 1)
    }

    @Test func theSalesDayIsAPacificDateAcrossDaylightSaving() {
        #expect(LiveEarnings.salesDay(at("2026-11-29T07:30:00.000Z")) == "2026-11-28")   // 23:30 PST
        #expect(LiveEarnings.salesDay(at("2026-11-29T08:30:00.000Z")) == "2026-11-29")   // 00:30 PST the next day
        // Daylight saving began 8 Mar 2026 at 02:00 local: before it UTC-8, after it UTC-7.
        #expect(LiveEarnings.salesDay(at("2026-03-08T07:59:00.000Z")) == "2026-03-07")
        #expect(LiveEarnings.salesDay(at("2026-03-08T08:00:00.000Z")) == "2026-03-08")
        #expect(LiveEarnings.salesDay(at("2026-03-09T06:59:00.000Z")) == "2026-03-08")   // 23:59 PDT
        #expect(LiveEarnings.salesDay(at("2026-03-09T07:00:00.000Z")) == "2026-03-09")
        // And back in autumn (1 Nov 2026).
        #expect(LiveEarnings.salesDay(at("2026-11-01T07:59:00.000Z")) == "2026-11-01")   // 00:59 PDT
        #expect(LiveEarnings.salesDay(at("2026-11-02T07:59:00.000Z")) == "2026-11-01")   // 23:59 PST
    }

    @Test func aRepeatedNotificationCountsOnce() {
        let a = live("2026-11-28T15:00:00.000Z", uuid: "same", id: 1), b = live("2026-11-28T15:00:00.000Z", uuid: "same", id: 2)
        #expect(estimate([a, b]).counted == 1)
        #expect(estimate([a, live("2026-11-28T15:00:00.000Z", uuid: "other", id: 3)]).counted == 2)
    }

    @Test func eventsFromTheFutureAreNotCounted() {
        #expect(estimate([live("2026-11-30T20:00:00.000Z")]).counted == 0)
    }

    // MARK: the card's number

    private func report(_ day: String, usd: Double) -> StoredEvent {
        StoredEvent(id: 1, source: "appstoreconnect", kind: "revenue.daily", app: "Alpha",
                    payload: .object(["day": .string(day), "proceeds_usd": .number(usd)]), occurredAt: 0)
    }
    private var rows: [StoredEvent] { [report("2026-11-01", usd: 1), report("2026-11-20", usd: 10), report("2026-11-27", usd: 5)] }
    private func input(_ events: [StoredEvent], table: [String: Double]? = nil) -> MoneyWindow.LiveInput {
        .init(events: events, unitProceeds: table ?? self.table, now: at("2026-11-29T20:00:00.000Z"), unitPrices: prices)
    }

    @Test func theNumberIsReportedPlusTheLiveEstimate() {
        // Window 16 Nov - 29 Nov: report days 20th and 27th (15), the 1st is outside; live 28th and 29th.
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil,
                                     live: input([live("2026-11-28T15:00:00.000Z"), live("2026-11-29T15:00:00.000Z"), live("2026-11-27T20:00:00.000Z")]))
        #expect(r.liveApplied && r.endDay == "2026-11-27" && r.windowEndDay == "2026-11-29")
        #expect(abs(r.reportedUSD - 15) < 1e-9 && abs(r.liveUSD - 4) < 1e-9 && abs(r.usd - 19) < 1e-9)
        #expect(r.days == 14 && r.liveDays == 2 && r.liveCounted == 2)
    }

    @Test func liveDaysBeforeTheWindowStartAreNotCounted() {
        let events = [live("2026-11-14T15:00:00.000Z"), live("2026-11-20T15:00:00.000Z")]
        let r = LiveEarnings.estimate(events: events, unitProceeds: table, afterDay: "2026-11-12", fromDay: "2026-11-16", now: at("2026-11-29T20:00:00.000Z"))
        #expect(r.counted == 1 && r.fromDay == "2026-11-20")
    }

    @Test func withoutATableTheCardIsTheReportAloneAndLivePurchasesArePending() {
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live: input([live("2026-11-28T15:00:00.000Z")], table: [:]))
        #expect(!r.liveApplied && r.windowEndDay == "2026-11-27" && abs(r.usd - 15) < 1e-9 && r.liveUSD == 0)
        #expect(r.pendingCount == 1)
        #expect(MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil) == MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live: nil))
    }

    @Test func aReportTooOldForTheLiveListIsNotCompleted() {
        let old = [report("2026-10-01", usd: 1), report("2026-11-10", usd: 4)]
        let r = MoneyWindow.earnings(dailyRows: old, portalWindow: nil, portalUSD: nil, live: input([live("2026-11-28T15:00:00.000Z")]))
        #expect(!r.liveApplied && r.liveUSD == 0 && r.pendingCount == 1)
    }

    @Test func theLabelNamesBothPartsAndTheEstimate() {
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil,
                                     live: input([live("2026-11-28T15:00:00.000Z"), live("2026-11-28T16:00:00.000Z", product: "app.new")]))
        let text = MoneyWindow.liveLabel(r, money: { "$" + String(Int($0)) }, asOfTime: "14:05")!
        #expect(text == "14 days to today: reported by Apple to 27 Nov $15 + live estimate for the last 2 days $2 (an estimate from live purchases, as of 14:05). 1 purchase waiting for Apple's report, not included. The estimate uses what Apple paid per unit for the same product and currency before (after tax and commission); it can be off when Apple's commission changes after a year of paid service, and a payment in a new currency or for a new product waits for Apple's report.")
        // What is waiting is named for what it is, and a payment counted without its price is said.
        let mixed = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live:
            .init(events: [live("2026-11-28T15:00:00.000Z"), live("2026-11-28T16:00:00.000Z", kind: "revenue.refund"), live("2026-11-28T17:00:00.000Z", product: "app.new")],
                  unitProceeds: table, now: at("2026-11-29T20:00:00.000Z")))
        let said = MoneyWindow.liveLabel(mixed, money: { "$" + String(Int($0)) }, asOfTime: "14:05")!
        #expect(said.contains("1 purchase and 1 refund waiting for Apple's report, not included."))
        #expect(said.contains("1 payment counted at what Apple paid last time, without checking for a changed price."))
        let none = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live: input([live("2026-11-28T15:00:00.000Z")], table: [:]))
        #expect(MoneyWindow.liveLabel(none, money: { "$\(Int($0))" }, asOfTime: "14:05")!.contains("shown separately, as pending"))
        #expect(MoneyWindow.liveLabel(MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil), money: { "$\(Int($0))" }, asOfTime: "x") == nil)
    }

    @Test func theRollingKeyFollowsTheLivePartsEndDay() {
        let a = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live: input([]))
        let later = MoneyWindow.LiveInput(events: [], unitProceeds: table, now: at("2026-11-30T20:00:00.000Z"))
        let b = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live: later)
        let reportOnly = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil)
        #expect(Set([MoneyWindow.rollingKey(a, code: "INR"), MoneyWindow.rollingKey(b, code: "INR"), MoneyWindow.rollingKey(reportOnly, code: "INR")]).count == 3)
        // New purchases on the same day keep the key: that is a change in money, and shows as one.
        let more = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil, live: input([live("2026-11-28T15:00:00.000Z")]))
        #expect(MoneyWindow.rollingKey(a, code: "INR") == MoneyWindow.rollingKey(more, code: "INR"))
    }

    // MARK: the add-on's per-unit net

    @Test func unitProceedsAreLearnedPerProductAndCustomerCurrency() {
        func row(_ sku: String, cur: String, units: String, proceeds: String, proceedsCur: String, type: String = "IAY") -> [String: String] {
            ["Product Type Identifier": type, "Apple Identifier": "1", "SKU": sku, "Units": units, "Developer Proceeds": proceeds,
             "Customer Price": units.hasPrefix("-") ? "-2.99" : "2.99", "Customer Currency": cur, "Currency of Proceeds": proceedsCur, "Parent Identifier": "app.sku", "Title": "Alpha"]
        }
        let rates: [String: Double] = ["USD": 1, "EUR": 0.5]
        let rows = [row("app.weekly", cur: "USD", units: "2", proceeds: "2.00", proceedsCur: "USD"),
                    row("app.weekly", cur: "EUR", units: "1", proceeds: "0.75", proceedsCur: "EUR"),      // 0.75 EUR = 1.50 USD
                    row("app.weekly", cur: "USD", units: "-1", proceeds: "2.00", proceedsCur: "USD"),     // a refund row: not a unit price
                    row("app.free", cur: "USD", units: "3", proceeds: "0", proceedsCur: "USD"),           // free: nothing to learn
                    row("app.rub", cur: "RUB", units: "1", proceeds: "100", proceedsCur: "RUB")]          // no rate: not learned, day partial
        let totals = SalesMath.summarize(rows, names: ["1": "Alpha"], bySKU: ["app.sku": "1"], rates: rates)
        #expect(totals["1"]?.unitProceeds == ["app.weekly|USD": 2.0, "app.weekly|EUR": 1.5])
        #expect(totals["1"]?.unitCounts == ["app.weekly|USD": 2, "app.weekly|EUR": 1] && totals["1"]?.unitPrices?["app.weekly|USD"] == 2.99)
        #expect(totals["1"]?.isPartial == true)
        // The newest day wins, an older observation never replaces a newer one, other products are kept.
        let table = SalesMath.mergeUnitProceeds(["app.old|USD": .init(usd: 9, day: "2026-11-01"), "app.weekly|USD": .init(usd: 5, day: "2026-11-25")],
                                                days: [("2026-11-26", totals), ("2026-11-20", ["1": SalesMath.Totals(name: "Alpha", unitProceeds: ["app.weekly|USD": 7])])])
        #expect(table["app.weekly|USD"] == .init(usd: 2.0, day: "2026-11-26", price: 2.99) && table["app.old|USD"]?.usd == 9 && table["app.weekly|EUR"]?.usd == 1.5)
    }
}
