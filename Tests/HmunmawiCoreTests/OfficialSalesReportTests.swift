import Foundation
import Testing
import HmunmawiProtocol
@testable import HmunmawiCore
@testable import HmunmawiPluginKit

struct OfficialSalesReportTests {
    private let names = ["1": "Alpha", "2": "Beta"]

    private func row(id: String, type: String = "1", units: String, proceeds: String, proceedsCur: String,
                     price: String, priceCur: String, sku: String = "sku", country: String = "US") -> [String: String] {
        ["Product Type Identifier": type, "Apple Identifier": id, "Units": units,
         "Developer Proceeds": proceeds, "Currency of Proceeds": proceedsCur,
         "Customer Price": price, "Customer Currency": priceCur,
         "Country Code": country, "Title": names[id] ?? id, "SKU": sku]
    }

    @Test func unitsSalesAndProceedsConvertWithTheSameFXBook() {
        // 2 units at $2.00 billed / $1.40 proceeds (USD) plus 1 unit at €0.90 billed / €0.63 proceeds (EUR=0.9 per USD).
        let rates: [String: Double] = ["USD": 1, "EUR": 0.9]
        let totals = SalesMath.summarize([
            row(id: "1", units: "2", proceeds: "1.40", proceedsCur: "USD", price: "2.00", priceCur: "USD"),
            row(id: "1", units: "1", proceeds: "0.63", proceedsCur: "EUR", price: "0.90", priceCur: "EUR"),
        ], names: names, bySKU: [:], rates: rates)
        let t = totals["1"]!
        #expect(t.units == 3)
        #expect(abs(t.proceedsUSD - (2 * 1.40 + 0.63 / 0.9)) < 1e-9)
        #expect(t.salesUSD != nil && abs((t.salesUSD ?? 0) - (2 * 2.00 + 0.90 / 0.9)) < 1e-9)
        #expect(SalesMath.mayKeep(rates: rates, totals: totals))
        #expect(SalesMath.partialFields(t).isEmpty)
    }

    @Test func anUnconvertibleCustomerCurrencyMakesTheDayPartialAndIsNotGuessed() {
        let rates: [String: Double] = ["USD": 1, "EUR": 0.9]
        let totals = SalesMath.summarize([
            row(id: "1", units: "1", proceeds: "1.00", proceedsCur: "USD", price: "2.00", priceCur: "USD"),
            row(id: "1", units: "2", proceeds: "0.70", proceedsCur: "EUR", price: "150", priceCur: "RUB"),
        ], names: names, bySKU: [:], rates: rates)
        let t = totals["1"]!
        #expect(abs(t.proceedsUSD - (1.00 + 2 * 0.70 / 0.9)) < 1e-9)
        #expect(t.notConvertedSales == ["RUB": 300])
        #expect(t.isPartial)
        #expect(!SalesMath.mayKeep(rates: rates, totals: totals))
        let f = SalesMath.partialFields(t)
        #expect(f["partial"] == .bool(true))
        #expect(f["not_converted_sales"]?[path: "RUB"]?.number == 300)
        // Proceeds were fully converted; the proceeds bucket stays empty.
        #expect(f["not_converted"] == nil)
    }

    @Test func aSecondaryRateOnCustomerCurrencyIsKeptAndLabelled() {
        let book = RateBook.perUSD(primary: ["USD": 1], secondary: ["RUB": 80])
        let totals = SalesMath.summarize([
            row(id: "1", units: "2", proceeds: "40", proceedsCur: "RUB", price: "80", priceCur: "RUB"),
        ], names: names, bySKU: [:], rates: book.rates, estimated: book.estimated)
        #expect(abs((totals["1"]?.proceedsUSD ?? 0) - 1.0) < 1e-9)
        #expect(abs((totals["1"]?.salesUSD ?? 0) - 2.0) < 1e-9)
        #expect(SalesMath.mayKeep(rates: book.rates, totals: totals))
        #expect(SalesMath.partialFields(totals["1"]!)["estimated_currencies"]?.array?.first?.string == "RUB")
    }

    @Test func iapRowsAddSalesAndProceedsButNotAppUnits() {
        let rates: [String: Double] = ["USD": 1]
        var iap = row(id: "9", type: "IA1", units: "1", proceeds: "6.99", proceedsCur: "USD", price: "9.99", priceCur: "USD", sku: "year")
        iap["Parent Identifier"] = "app-sku"
        iap["Apple Identifier"] = "999"
        let totals = SalesMath.summarize([
            row(id: "1", type: "1", units: "4", proceeds: "0", proceedsCur: "USD", price: "0", priceCur: "USD", sku: "app-sku"),
            iap,
        ], names: names, bySKU: ["app-sku": "1"], rates: rates)
        #expect(totals["1"]?.units == 4)
        #expect(abs((totals["1"]?.proceedsUSD ?? 0) - 6.99) < 1e-9)
        #expect(abs((totals["1"]?.salesUSD ?? 0) - 9.99) < 1e-9)
    }

    @Test func onlyAFreshCompleteDayWithinTwoPacificDaysIsAnnounceable() {
        #expect(OfficialSalesReport.announceableDay(today: "2026-11-30", days: ["2026-11-29", "2026-11-28"],
                                                    freshlyFetched: ["2026-11-29"], complete: { _ in true }) == "2026-11-29")
        #expect(OfficialSalesReport.announceableDay(today: "2026-11-30", days: ["2026-11-29"],
                                                    freshlyFetched: [], complete: { _ in true }, recoverCached: false) == nil) // already cached, recovery off
        #expect(OfficialSalesReport.announceableDay(today: "2026-11-30", days: ["2026-11-29"],
                                                    freshlyFetched: [], complete: { _ in true }) == "2026-11-29") // complete cached day is recovered once
        #expect(OfficialSalesReport.announceableDay(today: "2026-11-30", days: ["2026-11-27"],
                                                    freshlyFetched: ["2026-11-27"], complete: { _ in true }) == nil) // 3 days back
        #expect(OfficialSalesReport.announceableDay(today: "2026-11-30", days: ["2026-11-28"],
                                                    freshlyFetched: ["2026-11-28"], complete: { $0 == "2026-11-28" }) == "2026-11-28")
        #expect(OfficialSalesReport.announceableDay(today: "2026-11-30", days: ["2026-11-29"],
                                                    freshlyFetched: ["2026-11-29"], complete: { _ in false }) == nil)
        #expect(OfficialSalesReport.pacificLag(day: "2026-11-29", today: "2026-11-30") == 1)
    }

    @Test func alertCopyNamesTheOfficialPacificDateAndDoesNotClaimLive24Hours() {
        let apps = [
            OfficialSalesReport.AppLine(name: "Alpha", units: 5, proceedsUSD: 7, salesUSD: 10),
            OfficialSalesReport.AppLine(name: "Beta", units: 2, proceedsUSD: 1.5, salesUSD: 2.2),
        ]
        let text = OfficialSalesReport.message(day: "2026-11-29", apps: apps)
        #expect(text.contains("ASC - \(OfficialSalesReport.localDayLabel("2026-11-29"))"))
        #expect(OfficialSalesReport.localDayLabel("2026-11-29", in: TimeZone(identifier: "America/Los_Angeles")!) == "29 Nov PST")
        let kolkata = OfficialSalesReport.localDayLabel("2026-11-29", in: TimeZone(identifier: "Asia/Kolkata")!)
        #expect(kolkata == "29-30 Nov IST" || kolkata == "29-30 Nov GMT+5:30")
        #expect(!text.lowercased().contains("last 24 hours"))
        #expect(!text.lowercased().contains("live 24"))
        #expect(text.contains("All: 7 dl"))
        #expect(text.contains("Sales $12.20"))
        #expect(text.contains("Proceeds $8.50"))
        #expect(text.contains("Alpha: 5 dl"))
        let ev = OfficialSalesReport.pluginEvent(day: "2026-11-29", apps: apps, at: 1)
        #expect(ev.kind == OfficialSalesReport.kind)
        #expect(ev.dedupeKey == OfficialSalesReport.dedupeKey(day: "2026-11-29"))
        #expect(OfficialSalesReport.message(from: ev.payload ?? .null)?.contains(OfficialSalesReport.localDayLabel("2026-11-29")) == true)
    }

    @Test func aMissingSalesFieldIsOmittedRatherThanShownAsABlank() {
        let text = OfficialSalesReport.message(day: "2026-11-29",
                                               apps: [OfficialSalesReport.AppLine(name: "Alpha", units: 3, proceedsUSD: 4, salesUSD: nil)])
        #expect(!text.contains("Sales"))
        #expect(text.contains("Proceeds $4"))
        #expect(text.contains("3 dl"))
    }

    @Test func claimIsExclusiveForAReportDay() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "sales-claim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(OfficialSalesAlertClaim.claim(day: "2026-11-29", source: "hmunmawi", directory: dir))
        #expect(!OfficialSalesAlertClaim.claim(day: "2026-11-29", source: "workspace", directory: dir))
        #expect(OfficialSalesAlertClaim.claim(day: "2026-11-28", source: "workspace", directory: dir))
        #expect(!OfficialSalesAlertClaim.claim(day: "not-a-date", source: "hmunmawi", directory: dir))
        let body = try String(contentsOf: OfficialSalesAlertClaim.file(day: "2026-11-29", directory: dir), encoding: .utf8)
        #expect(body.contains("hmunmawi") && body.contains("2026-11-29"))
    }
}
