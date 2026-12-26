import Foundation
import Testing
import HmunmawiPluginKit
@testable import HmunmawiCore

/// Synthetic subscriptions only.
@Suite struct MRRLiveTests {
    private func at(_ iso: String) -> Date { try! Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    private let now = ISO8601DateFormatter().date(from: "2026-11-29T20:00:00Z")!

    private func sub(_ kind: String, _ type: String, _ iso: String, product: String = "app.weekly", cur: String? = "USD", price: Double? = 2.99,
                     trial: Bool = false, status: Int = 1, uuid: String = UUID().uuidString, first: String = "2026-11-28T10:00:00.000Z",
                     expires: String = "2026-12-05T10:00:00.000Z", env: String = "Production") -> StoredEvent {
        var f: [String: JSONValue] = ["at": .string(iso), "environment": .string(env), "productId": .string(product), "notificationType": .string(type),
                                      "transactionType": .string("Auto-Renewable Subscription"), "trial": .bool(trial), "autoRenewStatus": .number(Double(status)),
                                      "originalPurchaseDate": .string(first), "expiresDate": .string(expires)]
        if let cur { f["currency"] = .string(cur) }
        if let price { f["price"] = .number(price) }
        return StoredEvent(id: 1, source: "live", kind: kind, app: "Alpha", payload: .object(["uuid": .string(uuid), "facts": .object(f)]),
                           occurredAt: Int64(at(iso).timeIntervalSince1970 * 1000))
    }
    private let units: [String: Double] = ["app.weekly|USD": 2.0, "app.yearly|USD": 24.0]
    private let months: [String: Double] = ["app.weekly|USD": 7 / 30.4375, "app.yearly|USD": 12]

    // MARK: add-on: not valued, weekly part

    @Test func aSubscriptionWithoutARateOrPeriodIsCountedActiveAndFlaggedNotValued() {
        func row(_ n: String, dur: String, cur: String, proceeds: String) -> [String: String] {
            ["App Apple ID": "1", "App Name": "Alpha", "Active Standard Price Subscriptions": n, "Standard Subscription Duration": dur,
             "Developer Proceeds": proceeds, "Proceeds Currency": cur, "Customer Price": "9", "Customer Currency": "USD", "Country": "US"]
        }
        let d = SubscriptionMath.summarize([row("2", dur: "1 Month", cur: "USD", proceeds: "5"), row("3", dur: "7 Days", cur: "RUB", proceeds: "100"),
                                            row("1", dur: "weird", cur: "USD", proceeds: "5")], names: [:], rates: ["USD": 1])["1"]!
        #expect(d.activePaid == 6 && abs(d.mrrUSD - 10) < 1e-9)           // only the 2 monthly are valued
        #expect(d.unpriced == 2 && d.unpricedActive == 4)
        #expect(d.weeklyMRRUSD == 0)
    }

    @Test func theWeeklyPartOfMRRIsTracked() {
        let r: [String: String] = ["App Apple ID": "1", "App Name": "Alpha", "Active Standard Price Subscriptions": "1", "Standard Subscription Duration": "7 Days",
                                   "Developer Proceeds": "2", "Proceeds Currency": "USD"]
        let d = SubscriptionMath.summarize([r], names: [:], rates: ["USD": 1])["1"]!
        #expect(abs(d.mrrUSD - 2 * 30.4375 / 7) < 1e-9 && abs(d.weeklyMRRUSD - d.mrrUSD) < 1e-9 && d.unpriced == 0)
    }

    // MARK: notes

    private func mrrRow(_ day: String, mrr: Double, weekly: Double?, unpriced: Double = 0) -> StoredEvent {
        var p: [String: JSONValue] = ["day": .string(day), "mrr_usd": .number(mrr), "unpriced_active": .number(unpriced)]
        if let weekly { p["weekly_mrr_usd"] = .number(weekly) }
        return StoredEvent(id: 1, source: "appstoreconnect", kind: "subscription.mrr", app: "Alpha", payload: .object(p), occurredAt: 0)
    }
    private func notes(_ events: [StoredEvent] = [], rows: [StoredEvent]? = nil) -> MRRNotes {
        MRRNotes.make(mrrRows: rows ?? [mrrRow("2026-11-27", mrr: 100, weekly: 20)], latest: .init(day: "2026-11-27", mrr: 100, gross: 120, active: 10),
                      liveEvents: events, unitProceeds: units, unitMonths: months, now: now)
    }
    private func money(_ v: Double) -> String { "$" + String(Int(v.rounded())) }

    @Test func withoutLiveEventsTheMRRLineIsUnchanged() {
        let n = notes()
        #expect(n.live == nil && n.lapsing == 0 && n.unpricedActive == 0)
        #expect(n.sentences(money: money) == "")
    }

    @Test func unvaluedSubscriptionsAreSaid() {
        let n = notes(rows: [mrrRow("2026-11-27", mrr: 100, weekly: 20, unpriced: 3)])
        #expect(n.sentences(money: money).hasPrefix(" + 3 subscriptions not valued"))
    }

    @Test func weeklyPlansOverHalfGetANote() {
        #expect(notes(rows: [mrrRow("2026-11-27", mrr: 100, weekly: 60)]).sentences(money: money).contains("Weekly plans are 60 percent"))
        #expect(!notes(rows: [mrrRow("2026-11-27", mrr: 100, weekly: 50)]).sentences(money: money).contains("Weekly plans"))
        #expect(notes(rows: [mrrRow("2026-11-27", mrr: 100, weekly: nil)]).weeklyShare == nil)
    }

    @Test func subscriptionsSetToLapseAreCountedOnceEachWhileStillActive() {
        let off1 = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-28T12:00:00.000Z", status: 0, first: "2026-11-20T10:00:00.000Z")
        let on1 = sub("revenue.renewal", "DID_RENEW", "2026-11-27T12:00:00.000Z", status: 1, first: "2026-11-20T10:00:00.000Z")     // older: ignored for this one
        let off2 = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-28T13:00:00.000Z", status: 0, first: "2026-11-21T10:00:00.000Z")
        let back = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-29T08:00:00.000Z", status: 1, first: "2026-11-21T10:00:00.000Z")   // switched back on
        let trial = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-28T14:00:00.000Z", trial: true, status: 0, first: "2026-11-22T10:00:00.000Z")
        let expired = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-28T15:00:00.000Z", status: 0, first: "2026-11-23T10:00:00.000Z", expires: "2026-11-29T10:00:00.000Z")
        let sandbox = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-28T16:00:00.000Z", status: 0, first: "2026-11-24T10:00:00.000Z", env: "Sandbox")
        let old = sub("revenue.cancelled", "DID_CHANGE_RENEWAL_STATUS", "2026-11-10T16:00:00.000Z", status: 0, first: "2026-11-02T10:00:00.000Z",
                      expires: "2026-11-24T10:00:00.000Z")                                                                                     // over long ago
        #expect(notes([on1, off1, off2, back, trial, expired, sandbox, old]).lapsing == 1)
        #expect(notes([off1, off1]).lapsing == 1)
        let text = notes([off1, back]).sentences(money: money)
        #expect(text.contains("Auto-renew: 1 on, 1 off, 8 unknown") && text.contains("1 set to lapse, still active until it expires."))
    }

    // MARK: live nowcast

    @Test func newPaidSubscriptionsAndExpiriesMoveTheCountAndValuedMRR() {
        let events = [sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T15:00:00.000Z"),                         // +1 weekly: 2.0 / 0.23 = 8.7 a month
                      sub("revenue.purchase", "SUBSCRIBED", "2026-11-29T05:00:00.000Z", product: "app.yearly", price: 29.99, first: "2026-11-29T05:00:00.000Z"),   // +1 yearly: 24 / 12 = 2
                      sub("revenue.expired", "EXPIRED", "2026-11-29T06:00:00.000Z", product: "app.weekly", cur: "USD", price: nil, first: "2026-11-15T06:00:00.000Z", expires: "2026-11-29T06:00:00.000Z"), // -1 weekly
                      sub("revenue.expired", "EXPIRED", "2026-11-29T07:00:00.000Z", cur: nil, price: nil, first: "2026-11-15T07:00:00.000Z", expires: "2026-11-29T07:00:00.000Z")]       // -1, no currency: not valued
        let n = notes(events).live!
        #expect(n.added == 2 && n.removed == 2 && n.activeDelta == 0 && n.notValued == 1)
        #expect(abs(n.mrrDeltaUSD - (2.0 / (7 / 30.4375) + 2.0 - 2.0 / (7 / 30.4375))) < 1e-9)
        let text = notes(events).sentences(money: money)
        #expect(text.contains("Live estimate since Apple's report of 27 Nov: +0 active, MRR about $102, + 1 not valued"))
        #expect(text.contains("It misses a notification that never arrived"))
    }

    @Test func nothingBeforeTheReportsCutoffTrialsSandboxOrUnpaidCount() {
        let events = [sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T07:59:00.000Z"),                         // the 27th in Los Angeles: in Apple's report
                      sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T16:00:00.000Z", env: "Sandbox"),
                      sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T17:00:00.000Z", price: 0, trial: true),
                      sub("revenue.purchase", "DID_RENEW", "2026-11-28T18:00:00.000Z", first: "2026-11-07T18:00:00.000Z"),   // a renewal is not a new subscriber
                      sub("revenue.expired", "EXPIRED", "2026-11-28T19:00:00.000Z", price: nil, trial: true)]    // a trial that ran out was never paid
        #expect(notes(events).live == nil)
        let same = sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T20:00:00.000Z", uuid: "u")
        #expect(notes([same, same]).live?.added == 1)                                                             // one notification counts once
    }

    @Test func anUnknownProductIsCountedButNotValued() {
        let n = notes([sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T20:00:00.000Z", product: "app.new")]).live!
        #expect(n.added == 1 && n.notValued == 1 && n.mrrDeltaUSD == 0)
    }

    @Test func theLiveEstimateDropsWhenTheNextReportCoversTheDays() {
        let e = [sub("revenue.purchase", "SUBSCRIBED", "2026-11-28T20:00:00.000Z")]
        let covered = MRRNotes.make(mrrRows: [mrrRow("2026-11-28", mrr: 110, weekly: 0)], latest: .init(day: "2026-11-28", mrr: 110, gross: 0, active: 11),
                                    liveEvents: e, unitProceeds: units, unitMonths: months, now: now)
        #expect(covered.live == nil)
    }

    // MARK: labels

    @Test func customerPriceIsLabelledTaxInclusiveAndTheFitsAreATrend() {
        #expect(MetricExtractor.readable("mrr_gross_usd") == "MRR, customer price incl. tax")
    }

    @Test func monthsOfAPeriodAreRead() {
        #expect(SalesMath.periodMonths("1 Year") == 12 && SalesMath.periodMonths("1 Month") == 1)
        #expect(abs((SalesMath.periodMonths("7 Days") ?? 0) - 7 / 30.4375) < 1e-12 && SalesMath.periodMonths("nope") == nil)
    }
}
