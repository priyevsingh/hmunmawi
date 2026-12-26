import Foundation
import HmunmawiProtocol

/// The money arithmetic of Apple's daily sales reports, kept apart from the add-on's network code so it is tested.
public enum SalesMath {
    /// One app's totals for one report day.
    public struct Totals: Sendable, Codable, Equatable {
        public var name: String
        public var units: Double = 0
        public var proceedsUSD: Double = 0
        /// Gross customer-billed sales in US dollars (`Customer Price × Units`, converted like proceeds). nil on days
        /// cached before this was kept, or when the day was read without exchange rates.
        public var salesUSD: Double? = nil
        /// First downloads per country ("US"); nil in days read before this was kept.
        public var countries: [String: Double]?
        /// Amounts in currencies with no exchange rate, per currency, in that currency (never guessed, never in `proceedsUSD`).
        public var notConverted: [String: Double]?
        /// Gross customer-billed amounts in currencies with no exchange rate (never guessed, never in `salesUSD`).
        public var notConvertedSales: [String: Double]?
        /// Amounts converted with the secondary source's rate (today's rate when the day was read, an estimate), per
        /// currency in that currency. They ARE in `proceedsUSD` / `salesUSD`; the day says so.
        public var estimated: [String: Double]?
        /// What Apple pays per unit, in US dollars, for each "<product SKU>|<customer currency>" sold that day (units > 0,
        /// proceeds > 0): the net of one live purchase notification is looked up here. nil in days cached before this existed.
        public var unitProceeds: [String: Double]?
        /// Months in one billing period of each of those products ("7 Days" = 0.23, "1 Year" = 12), same keys; nil when
        /// the row names no period (a one-time purchase).
        public var unitMonths: [String: Double]?
        /// Customer price per unit (in the customer's currency) and units sold, same keys as `unitProceeds`.
        public var unitPrices: [String: Double]?
        public var unitCounts: [String: Double]?
        /// The day holds money given back (such days were stored too high before the sign rule in `summarize`).
        public var hasRefund: Bool?
        public init(name: String, units: Double = 0, proceedsUSD: Double = 0, salesUSD: Double? = nil,
                    countries: [String: Double]? = nil, notConverted: [String: Double]? = nil,
                    notConvertedSales: [String: Double]? = nil, estimated: [String: Double]? = nil,
                    unitProceeds: [String: Double]? = nil, unitMonths: [String: Double]? = nil) {
            self.name = name; self.units = units; self.proceedsUSD = proceedsUSD; self.salesUSD = salesUSD
            self.countries = countries; self.notConverted = notConverted; self.notConvertedSales = notConvertedSales
            self.estimated = estimated; self.unitProceeds = unitProceeds; self.unitMonths = unitMonths
        }
        public var isPartial: Bool { !(notConverted ?? [:]).isEmpty || !(notConvertedSales ?? [:]).isEmpty }
    }

    /// Totals per app ID for one day's rows. An amount in a currency with no rate is added to `notConverted`
    /// (the day is then partial); with `rates` nil no proceeds are added at all (the caller holds the day back).
    public static func summarize(_ rows: [[String: String]], names: [String: String], bySKU: [String: String],
                                 rates: [String: Double]?, estimated: Set<String> = []) -> [String: Totals] {
        var out: [String: Totals] = [:]
        var perUnit: [String: [String: (usd: Double, units: Double)]] = [:]     // app → "sku|CUR" → sums
        var perMonths: [String: [String: Double]] = [:]
        var perPrice: [String: [String: Double]] = [:], perCount: [String: [String: Double]] = [:]
        for row in rows {
            let type = row["Product Type Identifier"] ?? ""
            let appleID = row["Apple Identifier"] ?? ""
            let isApp = type.hasPrefix("1") || type.hasPrefix("F1") || type.hasPrefix("3") || type.hasPrefix("7")
            // App rows carry the app's own ID; in-app rows point at the app's SKU in "Parent Identifier".
            let key: String
            if isApp || names[appleID] != nil {
                key = appleID
            } else if let parent = row["Parent Identifier"], let id = bySKU[parent] {
                key = id
            } else {
                continue
            }
            guard !key.isEmpty else { continue }
            let name = names[key] ?? shortName(isApp ? (row["Title"] ?? key) : key)
            var t = out[key] ?? Totals(name: name, countries: [:])
            if rates != nil, t.salesUSD == nil { t.salesUSD = 0 }
            let units = Double(row["Units"] ?? "") ?? 0
            if type == "1" || type == "1F" || type == "1T" || type == "F1" {
                t.units += units
                let c = (row["Country Code"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
                if c.count == 2 { t.countries?[c, default: 0] += units }
            }
            // Apple's signs: a refund has negative units and a negative customer price; a partial refund can have 0 units, and
            // the credit for an upgrade 1, with only the price negative. The amounts are per unit; proceeds carry no minus.
            let listed = Double(row["Customer Price"] ?? "")
            let moved = (units < 0 || (listed ?? 0) < 0 ? -1.0 : 1.0) * (units == 0 && (listed ?? 0) < 0 ? 1 : abs(units))
            if moved < 0 { t.hasRefund = true }
            if let rates {
                applyConversion(moved * (Double(row["Developer Proceeds"] ?? "") ?? 0),
                                currency: row["Currency of Proceeds"] ?? "", rates: rates, estimated: estimated,
                                intoUSD: &t.proceedsUSD, notConverted: &t.notConverted, estimatedAmounts: &t.estimated)
                // Gross customer sales: Customer Price is in Customer Currency (not Currency of Proceeds).
                if let price = listed.map(abs) {
                    var sales = t.salesUSD ?? 0
                    applyConversion(moved * price, currency: row["Customer Currency"] ?? "", rates: rates, estimated: estimated,
                                    intoUSD: &sales, notConverted: &t.notConvertedSales, estimatedAmounts: &t.estimated)
                    t.salesUSD = sales
                }
            }
            // Per-unit net for the live estimate: only real sales (units and proceeds above 0), converted like the day.
            let sku = (row["SKU"] ?? "").trimmingCharacters(in: .whitespaces)
            let customer = (row["Customer Currency"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            let perUnitProceeds = Double(row["Developer Proceeds"] ?? "") ?? 0
            let proceedsCurrency = (row["Currency of Proceeds"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            if let rates, units > 0, moved > 0, perUnitProceeds > 0, !sku.isEmpty, customer.count == 3 {
                let rate: Double? = (proceedsCurrency.isEmpty || proceedsCurrency == "USD") ? 1 : rates[proceedsCurrency].flatMap { $0 > 0 ? $0 : nil }
                if let rate {
                    var m = perUnit[key] ?? [:]
                    let k = sku + "|" + customer
                    let old = m[k] ?? (0, 0)
                    m[k] = (old.usd + units * perUnitProceeds / rate, old.units + units)
                    perUnit[key] = m
                    perPrice[key, default: [:]][k, default: 0] += units * (Double(row["Customer Price"] ?? "") ?? 0)
                    perCount[key, default: [:]][k, default: 0] += units
                    if let months = periodMonths(row["Period"] ?? "") { perMonths[key, default: [:]][k] = months }
                }
            }
            out[key] = t
        }
        if rates != nil {
            for key in out.keys {
                out[key]?.unitProceeds = (perUnit[key] ?? [:]).mapValues { $0.usd / $0.units }
                out[key]?.unitMonths = perMonths[key] ?? [:]
                out[key]?.unitCounts = perCount[key] ?? [:]
                out[key]?.unitPrices = Dictionary(uniqueKeysWithValues: (perPrice[key] ?? [:]).map { ($0.key, $0.value / (perCount[key]?[$0.key] ?? 1)) })
            }
        }
        return out
    }

    /// One observation of a product's net per unit: the newest day wins.
    public struct UnitObservation: Codable, Sendable, Equatable {
        public var usd: Double; public var day: String
        /// Months in the product's billing period; nil for a product without one (or read before this was kept).
        public var months: Double?
        /// The customer price that `usd` was paid for.
        public var price: Double?
        public init(usd: Double, day: String, months: Double? = nil, price: Double? = nil) {
            self.usd = usd; self.day = day; self.months = months; self.price = price
        }
    }

    /// Months in one billing period ("7 Days", "1 Month", "3 Months", "1 Year" …); nil when unknown. A month is
    /// 30.4375 days, the same factor the MRR uses.
    public static func periodMonths(_ duration: String) -> Double? {
        let parts = duration.lowercased().split(separator: " ")
        guard parts.count == 2, let n = Double(parts[0]), n > 0 else { return nil }
        switch parts[1] {
        case "day", "days": return n / 30.4375
        case "week", "weeks": return n * 7 / 30.4375
        case "month", "months": return n
        case "year", "years": return n * 12
        default: return nil
        }
    }

    /// Keeps the latest observation per "<sku>|<CUR>" (an observation of an older day never replaces a newer one).
    public static func mergeUnitProceeds(_ old: [String: UnitObservation], days: [(day: String, totals: [String: Totals])]) -> [String: UnitObservation] {
        var out = old
        for (day, totals) in days.sorted(by: { $0.day < $1.day }) {
            for t in totals.values { for (k, v) in t.unitProceeds ?? [:] where v > 0 {
                if let have = out[k], have.day > day { continue }
                out[k] = UnitObservation(usd: v, day: day, months: t.unitMonths?[k] ?? have(out, k)?.months, price: t.unitPrices?[k])
            } }
        }
        return out
    }

    private static func have(_ table: [String: UnitObservation], _ k: String) -> UnitObservation? { table[k] }

    /// Rows with an amount in a currency that had no rate, over all apps of the day.
    public static func notConverted(in totals: [String: Totals]) -> [String: Double] {
        var out: [String: Double] = [:]
        for t in totals.values { for (c, v) in t.notConverted ?? [:] { out[c, default: 0] += v } }
        return out
    }

    /// Gross customer-billed amounts left unconverted, over all apps of the day.
    public static func notConvertedSales(in totals: [String: Totals]) -> [String: Double] {
        var out: [String: Double] = [:]
        for t in totals.values { for (c, v) in t.notConvertedSales ?? [:] { out[c, default: 0] += v } }
        return out
    }

    /// A day is kept for good (cached on disk, backfill marked done) only when it was read WITH exchange rates and
    /// every amount in it was converted (proceeds and gross sales). Anything else is read again next pass, never frozen as an undercount.
    public static func mayKeep(rates: [String: Double]?, totals: [String: Totals]) -> Bool {
        rates != nil && notConverted(in: totals).isEmpty && notConvertedSales(in: totals).isEmpty
    }

    /// Dedupe key of a day's event: a partial day gets its own key, so the complete re-read can still be stored later
    /// (the store ignores a second event with the same key).
    /// "sales2": the second schema. Rows stored by the first one (days cached with a currency left out) hold the same
    /// app and day under "sales-…" and the store ignores a second event with the same key, so the repaired re-read needs
    /// its own key; being newer, it wins (DailyEvents.oneSourcePerDay). "-refund" is the same for a day with a refund, which
    /// was stored too high up to 1.9.20; every other day keeps its key and its row.
    public static func dedupeKey(app: String, day: String, partial: Bool, refund: Bool = false) -> String {
        "sales2-\(app)-\(day)" + (refund ? "-refund" : "") + (partial ? "-partial" : "")
    }

    /// The payload flags of a day with amounts left out; empty when the day is complete.
    public static func partialFields(_ t: Totals) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if let n = t.notConverted, !n.isEmpty {
            out["partial"] = .bool(true)
            out["unconverted"] = .number(Double(n.count))
            out["not_converted"] = .object(n.mapValues { .number(($0 * 100).rounded() / 100) })
        }
        if let n = t.notConvertedSales, !n.isEmpty {
            out["partial"] = .bool(true)
            out["unconverted_sales"] = .number(Double(n.count))
            out["not_converted_sales"] = .object(n.mapValues { .number(($0 * 100).rounded() / 100) })
        }
        // Converted, but at a current rate rather than the sale day's: said, never silent.
        if let e = t.estimated, !e.isEmpty { out["estimated_currencies"] = .array(e.keys.sorted().map { .string($0) }) }
        return out
    }

    /// How long to wait before asking again for a report Apple hasn't published. The checks run hourly: a full hour here
    /// would skip every check that starts a few seconds early.
    public static let retryAfter: TimeInterval = 50 * 60

    public static func hasRefund(_ totals: [String: Totals]) -> Bool { totals.values.contains { $0.hasRefund == true } }

    /// Units sold per "<sku>|<CUR>" on each of the newest `count` report days, all apps together.
    public static func unitsByDay(_ days: [(day: String, totals: [String: Totals])], newest count: Int = 5) -> [String: [String: Double]] {
        var out: [String: [String: Double]] = [:]
        for (day, totals) in days.sorted(by: { $0.day < $1.day }).suffix(count) {
            out[day] = totals.values.reduce(into: [:]) { sum, t in sum.merge(t.unitCounts ?? [:], uniquingKeysWith: +) }
        }
        return out
    }

    // MARK: one-time repair of days cached by the first schema

    public static let schemaVersion = 3
    public static let schemaFile = "hm-sales-schema"

    /// Days cached (and backfill days marked done) by schema 1 may hold a currency that had no rate as a permanent
    /// undercount. When the marker is missing or lower, every cached day and every backfill mark in `directory` is
    /// removed once and the version written; the backfill then re-reads from the newest day. Returns whether it ran.
    @discardableResult
    public static func migrateSchema(in directory: URL, fileManager fm: FileManager = .default) -> Bool {
        let marker = directory.appending(path: schemaFile)
        let current = (try? String(contentsOf: marker, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        guard current < schemaVersion else { return false }
        for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] {
            let cachedDay = name.hasPrefix("sales-day-") && name.hasSuffix(".json")
            let mark = name.hasPrefix("hm-sales-") && name != schemaFile
            if cachedDay || mark { try? fm.removeItem(at: directory.appending(path: name)) }
        }
        StateFile.write(Data(String(schemaVersion).utf8), to: marker)
        return true
    }

    /// "My App: Photo Editor" -> "My App".
    public static func shortName(_ full: String) -> String {
        String(full.split(separator: ":", maxSplits: 1).first ?? Substring(full)).trimmingCharacters(in: .whitespaces)
    }

    /// Exchange rates per US dollar with the dollar pegs added (never guessing a currency that has neither).
    public static func withPegs(_ rates: [String: Double]) -> [String: Double] { RateBook.perUSD(primary: rates, secondary: nil).rates }

    /// Convert an amount in `currency` (units per 1 USD) into US dollars. A currency with no rate is never guessed.
    static func applyConversion(_ amount: Double, currency: String, rates: [String: Double], estimated: Set<String>,
                                intoUSD: inout Double, notConverted: inout [String: Double]?, estimatedAmounts: inout [String: Double]?) {
        let code = currency.trimmingCharacters(in: .whitespaces).uppercased()
        if code.isEmpty || code == "USD" {
            intoUSD += amount
        } else if let rate = rates[code], rate > 0 {
            intoUSD += amount / rate
            if estimated.contains(code), amount != 0 {
                var e = estimatedAmounts ?? [:]
                e[code, default: 0] += amount
                estimatedAmounts = e
            }
        } else if amount != 0 {
            var n = notConverted ?? [:]
            n[code, default: 0] += amount
            notConverted = n
        }
    }
}
