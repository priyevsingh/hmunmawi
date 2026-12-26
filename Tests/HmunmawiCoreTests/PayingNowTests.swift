import Foundation
import Testing
@testable import HmunmawiCore

/// Synthetic subscriptions only. The rule itself is tested with the cases in Tests/Fixtures/paying_cases.json.
@Suite struct PayingNowTests {
    private static let file: JSONValue = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/paying_cases.json")
        return (try? JSONValue.parse(String(contentsOf: url, encoding: .utf8))) ?? .null
    }()

    private static func at(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

    /// The cases hold the facts only; the store adds the kind, the app and the environment.
    private static func events(_ facts: JSONValue?, app: String = "Alpha", drop: Set<String> = [], change: [String: JSONValue] = [:]) -> [StoredEvent] {
        (facts?.array ?? []).enumerated().map { i, f in
            guard case .object(var o) = f else { fatalError("a case needs facts") }
            o["environment"] = .string("Production")
            for (k, v) in change { o[k] = v }
            for k in drop { o[k] = nil }
            return StoredEvent(id: Int64(i + 1), source: "live", kind: "revenue.purchase", app: app,
                               payload: .object(["uuid": .string("\(app)-\(i)"), "facts": .object(o)]),
                               occurredAt: Millis(at(f[path: "at"]!.string!).timeIntervalSince1970 * 1000))
        }
    }

    @Test func everyCaseChangesTheCountAsItShould() {
        let cases = Self.file[path: "cases"]?.array ?? []
        #expect(cases.count >= 20)
        for c in cases {
            let events = Self.events(c[path: "events"]), want = Int(c[path: "change"]!.number!), name = c[path: "name"]?.string ?? ""
            #expect(PayingNow.changes(events).reduce(0) { $0 + $1.delta } == want, "\(name)")
            #expect(PayingNow.changes(events.reversed()).reduce(0) { $0 + $1.delta } == want, "any order: \(name)")
            #expect(PayingNow.changes(events + events).reduce(0) { $0 + $1.delta } == want, "sent twice: \(name)")
        }
    }

    @Test func eachAppIsCountedOnItsOwn() {
        // The same start time and country in two apps are two subscriptions.
        let start = Self.file[path: "cases"]?.array?.first { $0[path: "name"]?.string == "family copy of a purchase" }
        let both = Self.events(start?[path: "events"]) + Self.events(start?[path: "events"], app: "Beta")
        #expect(PayingNow.changes(both).reduce(0) { $0 + $1.delta } == 2)
    }

    @Test func onlyDaysAfterTheReportAreAdded() {
        for r in Self.file[path: "reports"]?.array ?? [] {
            let events = Self.events(r[path: "events"]), day = r[path: "reportDay"]!.string!
            let p = PayingNow.make(reported: Int(r[path: "reported"]!.number!), reportDay: day, events: events, now: Self.at("2027-01-03T12:00:00Z"))
            #expect(p.live && p.now == Int(r[path: "payingNow"]!.number!), "\(r[path: "name"]?.string ?? "")")
        }
    }

    private static func one(_ type: String, _ iso: String, start: String = "2027-01-02T10:00:00Z", expires: String = "2027-01-09T10:00:00Z", price: Double = 3,
                            trial: Bool = false, renew: Double? = 1, extra: [String: JSONValue] = [:]) -> JSONValue {
        var f: [String: JSONValue] = ["at": .string(iso), "notificationType": .string(type), "originalPurchaseDate": .string(start), "purchaseDate": .string(start),
                                      "expiresDate": .string(expires), "storefront": .string("NLD"), "price": .number(price), "trial": .bool(trial),
                                      "transactionType": .string("Auto-Renewable Subscription")]
        if let renew { f["autoRenewStatus"] = .number(renew) }
        for (k, v) in extra { f[k] = v }
        return .object(f)
    }

    @Test func theSentenceNamesBothNumbers() {
        let now = Self.at("2027-01-03T12:00:00Z")
        let p = PayingNow.make(reported: 6, reportDay: "2027-01-01", events: Self.events(.array([Self.one("SUBSCRIBED", "2027-01-02T10:00:00Z")])), now: now)
        #expect(p.live && p.now == 7 && p.reported == 6)
        #expect(p.sentence == "7 paying now, 6 in Apple's report of 1 Jan.")
        #expect(p.reportNote == "6 in Apple's report of 1 Jan")
    }

    @Test func withoutTheNeededFieldsItIsApplesDatedFigure() {
        let facts = JSONValue.array([Self.one("SUBSCRIBED", "2027-01-02T10:00:00Z")]), now = Self.at("2027-01-03T12:00:00Z")
        let whole = Self.events(facts)
        let without = [Self.events(facts, drop: ["environment"]), Self.events(facts, drop: ["notificationType"]),
                       Self.events(facts, change: ["environment": .string("Sandbox")]), []]
        for events in without {
            let p = PayingNow.make(reported: 6, reportDay: "2027-01-01", events: events, now: now)
            #expect(!p.live && p.now == 6 && p.autoRenewText == nil)
            #expect(p.sentence == StoryWords.payingSubscribers(6, reportDay: "2027-01-01"))
        }
        // No report yet, or one older than the notifications kept: nothing to add the changes to.
        #expect(!PayingNow.make(reported: 0, reportDay: nil, events: whole, now: now).live)
        let old = PayingNow.make(reported: 6, reportDay: "2026-12-20", events: whole, now: now)
        #expect(!old.live && old.now == 6)
    }

    @Test func autoRenewIsTheNewestWordOnEachPaidSubscription() {
        func start(_ hour: Int) -> String { String(format: "2027-01-02T%02d:00:00Z", hour) }
        let events = Self.events(.array([
            Self.one("SUBSCRIBED", start(1), start: start(1)),                                              // on
            Self.one("SUBSCRIBED", start(2), start: start(2)),
            Self.one("DID_CHANGE_RENEWAL_STATUS", start(12), start: start(2), renew: 0),                    // switched off
            Self.one("DID_CHANGE_RENEWAL_STATUS", start(3), start: start(4), renew: 0),
            Self.one("DID_CHANGE_RENEWAL_STATUS", start(13), start: start(4), renew: 1),                    // off, then on again
            Self.one("SUBSCRIBED", start(5), start: start(5), price: 0, trial: true),                       // a trial isn't paying
            Self.one("EXPIRED", start(6), start: "2026-12-26T06:00:00Z", expires: start(6), renew: 0),      // over
            Self.one("DID_FAIL_TO_RENEW", start(7), start: "2026-12-26T07:00:00Z", expires: "2027-01-05T07:00:00Z"),   // a grace period isn't paying
            Self.one("DID_RENEW", start(8), start: start(8), renew: nil),                                   // doesn't say
        ]))
        let p = PayingNow.make(reported: 7, reportDay: "2027-01-02", events: events, now: Self.at("2027-01-03T12:00:00Z"))
        #expect(p.now == 7 && p.autoRenewOn == 2 && p.autoRenewOff == 1 && p.autoRenewUnknown == 4)
        #expect(p.autoRenewText == "2 on, 1 off, 4 unknown")
    }
}
