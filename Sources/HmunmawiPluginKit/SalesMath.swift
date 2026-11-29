import Foundation
import HmunmawiProtocol

/// The money arithmetic of Apple's daily sales reports, kept apart from the add-on's network code so it is tested.
public enum SalesMath {
    /// One app's totals for one report day.
    public struct Totals: Sendable, Codable, Equatable {
        public var name: String
        public var units: Double = 0
        public var proceedsUSD: Double = 0
        /// First downloads per country ("US"); nil in days read before this was kept.
        public var countries: [String: Double]?
        /// Amounts in currencies with no exchange rate, per currency, in that currency (never guessed, never in `proceedsUSD`).
        public var notConverted: [String: Double]?
        /// Amounts converted with the secondary source's rate (today's rate when the day was read, an estimate), per
        /// currency in that currency. They ARE in `proceedsUSD`; the day says so.
        public var estimated: [String: Double]?
        public init(name: String, units: Double = 0, proceedsUSD: Double = 0, countries: [String: Double]? = nil,
                    notConverted: [String: Double]? = nil, estimated: [String: Double]? = nil) {
            self.name = name; self.units = units; self.proceedsUSD = proceedsUSD; self.countries = countries
            self.notConverted = notConverted; self.estimated = estimated
        }
        public var isPartial: Bool { !(notConverted ?? [:]).isEmpty }
    }

    /// Totals per app ID for one day's rows. An amount in a currency with no rate is added to `notConverted`
    /// (the day is then partial); with `rates` nil no proceeds are added at all (the caller holds the day back).
    public static func summarize(_ rows: [[String: String]], names: [String: String], bySKU: [String: String],
                                 rates: [String: Double]?, estimated: Set<String> = []) -> [String: Totals] {
        var out: [String: Totals] = [:]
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
            let units = Double(row["Units"] ?? "") ?? 0
            if type == "1" || type == "1F" || type == "1T" || type == "F1" {
                t.units += units
                let c = (row["Country Code"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
                if c.count == 2 { t.countries?[c, default: 0] += units }
            }
            if let rates {
                let amount = units * (Double(row["Developer Proceeds"] ?? "") ?? 0)
                let currency = (row["Currency of Proceeds"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
                if currency.isEmpty || currency == "USD" {
                    t.proceedsUSD += amount
                } else if let rate = rates[currency], rate > 0 {
                    t.proceedsUSD += amount / rate
                    if estimated.contains(currency), amount != 0 {
                        var e = t.estimated ?? [:]
                        e[currency, default: 0] += amount
                        t.estimated = e
                    }
                } else if amount != 0 {
                    var n = t.notConverted ?? [:]
                    n[currency, default: 0] += amount
                    t.notConverted = n
                }
            }
            out[key] = t
        }
        return out
    }

    /// Rows with an amount in a currency that had no rate, over all apps of the day.
    public static func notConverted(in totals: [String: Totals]) -> [String: Double] {
        var out: [String: Double] = [:]
        for t in totals.values { for (c, v) in t.notConverted ?? [:] { out[c, default: 0] += v } }
        return out
    }

    /// A day is kept for good (cached on disk, backfill marked done) only when it was read WITH exchange rates and
    /// every amount in it was converted. Anything else is read again next pass, never frozen as an undercount.
    public static func mayKeep(rates: [String: Double]?, totals: [String: Totals]) -> Bool {
        rates != nil && notConverted(in: totals).isEmpty
    }

    /// Dedupe key of a day's event: a partial day gets its own key, so the complete re-read can still be stored later
    /// (the store ignores a second event with the same key).
    /// "sales2": the second schema. Rows stored by the first one (days cached with a currency left out) hold the same
    /// app and day under "sales-…" and the store ignores a second event with the same key, so the repaired re-read needs
    /// its own key; being newer, it wins (DailyEvents.oneSourcePerDay).
    public static func dedupeKey(app: String, day: String, partial: Bool) -> String { "sales2-\(app)-\(day)" + (partial ? "-partial" : "") }

    /// The payload flags of a day with amounts left out; empty when the day is complete.
    public static func partialFields(_ t: Totals) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        if let n = t.notConverted, !n.isEmpty {
            out["partial"] = .bool(true)
            out["unconverted"] = .number(Double(n.count))
            out["not_converted"] = .object(n.mapValues { .number(($0 * 100).rounded() / 100) })
        }
        // Converted, but at a current rate rather than the sale day's: said, never silent.
        if let e = t.estimated, !e.isEmpty { out["estimated_currencies"] = .array(e.keys.sorted().map { .string($0) }) }
        return out
    }

    // MARK: one-time repair of days cached by the first schema

    public static let schemaVersion = 2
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
}
