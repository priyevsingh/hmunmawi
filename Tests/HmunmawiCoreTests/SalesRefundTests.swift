import Foundation
import HmunmawiPluginKit
import HmunmawiProtocol
import Testing
@testable import HmunmawiCore

/// Refunds in Apple's daily sales report, and putting right the days stored before they were taken off. Synthetic rows only.
@Suite struct SalesRefundTests {
    private func row(_ sku: String, units: String, price: String, proceeds: String, cur: String = "USD") -> [String: String] {
        ["Product Type Identifier": "IAY", "Apple Identifier": "1", "SKU": sku, "Units": units, "Developer Proceeds": proceeds, "Customer Price": price,
         "Customer Currency": cur, "Currency of Proceeds": cur, "Parent Identifier": "app.sku", "Title": "Alpha"]
    }
    private func totals(_ rows: [[String: String]]) -> SalesMath.Totals? {
        SalesMath.summarize(rows, names: ["1": "Alpha"], bySKU: ["app.sku": "1"], rates: ["USD": 1, "EUR": 0.5])["1"]
    }

    @Test func aRefundIsTakenOffWhateverItsUnitsSay() throws {
        let sale = row("app.weekly", units: "1", price: "4.00", proceeds: "3.00")
        // A full refund: units and price negative (their product used to be added to the sales).
        let full = try #require(totals([sale, row("app.yearly", units: "-1", price: "-50.00", proceeds: "40.00")]))
        #expect(abs(full.proceedsUSD - (3 - 40)) < 1e-9 && abs((full.salesUSD ?? 0) - (4 - 50)) < 1e-9 && full.hasRefund == true)
        // A partial refund: 0 units, only the price is negative.
        let part = try #require(totals([sale, row("app.yearly", units: "0", price: "-10.00", proceeds: "8.00")]))
        #expect(abs(part.proceedsUSD - (3 - 8)) < 1e-9 && abs((part.salesUSD ?? 0) - (4 - 10)) < 1e-9 && part.hasRefund == true)
        // The credit for the unused part of a plan after an upgrade: 1 unit, a negative price.
        let credit = try #require(totals([row("app.yearly", units: "1", price: "50.00", proceeds: "40.00"), row("app.weekly", units: "1", price: "-2.00", proceeds: "1.50")]))
        #expect(abs(credit.proceedsUSD - 38.5) < 1e-9 && abs((credit.salesUSD ?? 0) - 48) < 1e-9)
        #expect(credit.unitProceeds == ["app.yearly|USD": 40])          // a credit teaches no unit price
        #expect(totals([sale])?.hasRefund == nil)
        #expect(SalesMath.hasRefund(["1": part]) && !SalesMath.hasRefund(["1": totals([sale])!]))
    }

    @Test func pricesAndUnitsAreKeptBesideTheRate() throws {
        let t = try #require(totals([row("app.weekly", units: "2", price: "4.00", proceeds: "3.00"), row("app.weekly", units: "1", price: "5.00", proceeds: "2.00", cur: "EUR")]))
        #expect(t.unitProceeds == ["app.weekly|USD": 3, "app.weekly|EUR": 4])
        #expect(t.unitPrices == ["app.weekly|USD": 4, "app.weekly|EUR": 5] && t.unitCounts == ["app.weekly|USD": 2, "app.weekly|EUR": 1])
        // A day cached by an older version has neither: the add-on reads such a day once more.
        let old = try JSONDecoder().decode(SalesMath.Totals.self, from: Data(#"{"name":"Alpha","units":0,"proceedsUSD":3,"unitProceeds":{"app.weekly|USD":3}}"#.utf8))
        #expect(old.unitPrices == nil && old.unitCounts == nil && old.hasRefund == nil)
        // A price learned for a day already in the table is added; the newest day still wins.
        let learned = SalesMath.mergeUnitProceeds(["app.weekly|USD": .init(usd: 3, day: "2026-11-20"), "app.weekly|EUR": .init(usd: 9, day: "2026-11-25")], days: [("2026-11-20", ["1": t])])
        #expect(learned["app.weekly|USD"]?.price == 4 && learned["app.weekly|EUR"] == .init(usd: 9, day: "2026-11-25"))
    }

    @Test func unitsPerDayCoverTheNewestReportDays() {
        func day(_ n: Int, _ count: Double) -> (day: String, totals: [String: SalesMath.Totals]) {
            var a = SalesMath.Totals(name: "Alpha"), b = SalesMath.Totals(name: "Beta")
            a.unitCounts = ["app.weekly|USD": count]; b.unitCounts = ["beta.weekly|USD": 1]
            return (String(format: "2026-11-%02d", n), ["1": a, "2": b])
        }
        let r = SalesMath.unitsByDay([day(27, 3), day(20, 9), day(26, 2), day(25, 1), day(24, 1), day(23, 1)])
        #expect(r.keys.sorted() == ["2026-11-23", "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27"])
        #expect(r["2026-11-27"] == ["app.weekly|USD": 3, "beta.weekly|USD": 1])
    }

    @Test func aDayWithARefundIsStoredAgainAndNoOtherIs() async throws {
        let store = try Store(path: ":memory:")
        let rule = Rule(id: "r", when: "revenue.daily", actions: [RuleAction(action: "notify", resource: "ntfy")], approval: .auto, dryRun: false)
        func event(_ day: String, _ usd: Double, refund: Bool) -> Event {
            Event(source: "appstoreconnect", kind: "revenue.daily", app: "Alpha", payload: .object(["day": .string(day), "proceeds_usd": .number(usd)]),
                  occurredAt: Millis(DayMath.serial(day)! + 1) * 86_400_000 - 1,
                  dedupeKey: "appstoreconnect:" + SalesMath.dedupeKey(app: "1", day: day, partial: false, refund: refund))
        }
        for (day, usd) in [("2026-11-02", 43.0), ("2026-11-03", 3.0)] { _ = try await store.ingest(event(day, usd, refund: false), rules: []) }
        // The same day read again: with a refund it is let in, without one it is the row already stored.
        let fixed = try await store.ingest(event("2026-11-02", -37, refund: true), rules: [rule])
        let same = try await store.ingest(event("2026-11-03", 3.02, refund: false), rules: [rule])
        #expect(!fixed.duplicate && fixed.jobIDs.isEmpty && same.duplicate)            // an old day alerts nobody
        #expect(try await store.ingest(event("2026-11-02", -37, refund: true), rules: [rule]).duplicate)
        // Screens and the exported file read the corrected row.
        let rows = try await store.events(kind: "revenue.daily", since: 0)
        let shown = DailyEvents.oneSourcePerDay(rows).reduce(into: [String: Double]()) { $0[$1.payload[path: "day"]!.string!] = $1.payload[path: "proceeds_usd"]!.number! }
        #expect(shown == ["2026-11-02": -37, "2026-11-03": 3])
        #expect(DataExport.table(.daily, events: rows).rows.map { $0[4] } == ["-37.00", "3.00"])
    }

    @Test func dedupeKeysStayAsTheyWereForDaysWithoutARefund() {
        #expect(SalesMath.dedupeKey(app: "1", day: "2026-11-02", partial: false) == "sales2-1-2026-11-02")
        #expect(SalesMath.dedupeKey(app: "1", day: "2026-11-02", partial: true) == "sales2-1-2026-11-02-partial")
        #expect(SalesMath.dedupeKey(app: "1", day: "2026-11-02", partial: false, refund: true) == "sales2-1-2026-11-02-refund")
    }

    @Test func aMissingReportIsAskedForOnEveryHourlyCheck() {
        // Checks start a few seconds early or late.
        var last = -Double.infinity, asked = 0
        for hour in 0..<24 {
            let t = Double(hour) * 3600 + [0, -8, 5, -14, 9, -3][hour % 6]
            if t - last >= SalesMath.retryAfter { asked += 1; last = t }
        }
        #expect(asked == 24)
    }
}
