import Foundation

/// The Money card's earnings number and the window it really covers.
///
/// A window is CALENDAR days, never "the 14 newest days that have rows": Apple publishes no report (so we store no
/// row) for a day with no sales, so counting rows instead of days stretched the window back in time and overstated
/// "14-day" earnings. Now: end = the newest day with data, start = end - 13; the rows with a day in [start, end] are
/// added up, and a day inside the window with no row counts as 0 only when the history reaches back to the start
/// (the earliest known day is on or before it). Otherwise the rows can't vouch for the window and the sender's own
/// snapshot is used with the days its label states.
public enum MoneyWindow {
    public enum Source: String, Sendable, Equatable { case dailyReports, snapshot }

    public struct Result: Equatable, Sendable {
        /// US dollars of proceeds (after Apple's cut).
        public let usd: Double
        /// How many days `usd` covers; nil when the source doesn't say (shown as "sales window").
        public let days: Int?
        /// The newest report day inside the number ("2026-11-27"); nil for a sender's snapshot (it names no day).
        public let endDay: String?
        public let source: Source
        /// Some amount in the window was left out (a day not fully read, or a currency without an exchange rate).
        public let partial: Bool
        /// Amounts Apple paid in currencies with no exchange rate, per currency (never guessed, never in `usd`).
        public let notConverted: [String: Double]
        /// Currencies in the window converted at a current rate from the secondary source (an estimate, in `usd`).
        public let estimated: [String]
        public init(usd: Double, days: Int?, endDay: String? = nil, source: Source = .snapshot, partial: Bool = false,
                    notConverted: [String: Double] = [:], estimated: [String] = []) {
            self.usd = usd; self.days = days; self.endDay = endDay; self.source = source
            self.partial = partial; self.notConverted = notConverted; self.estimated = estimated
        }
    }

    /// `dailyRows`: revenue.daily events, one per app and day (see `DailyEvents.oneSourcePerDay`).
    public static func earnings(dailyRows: [StoredEvent], portalWindow: String?, portalUSD: Double?, reportDays: Int = 14) -> Result {
        let dated = dailyRows.compactMap { e in e.payload[path: "day"]?.string.flatMap { DayMath.serial($0) != nil ? $0 : nil }.map { (e, $0) } }
        if let end = dated.map(\.1).max(), let earliest = dated.map(\.1).min(), let start = DayMath.shift(end, by: -(reportDays - 1)), earliest <= start {
            var usd = 0.0, partial = false
            var notConverted: [String: Double] = [:]
            var estimated: Set<String> = []
            for (e, day) in dated where day >= start && day <= end {
                usd += e.payload[path: "proceeds_usd"]?.number ?? 0
                if e.payload[path: "partial"] == .bool(true) { partial = true }
                for c in e.payload[path: "estimated_currencies"]?.array ?? [] { if let code = c.string { estimated.insert(code) } }
                if case .object(let o)? = e.payload[path: "not_converted"] {
                    for (code, v) in o { if let n = v.number { notConverted[code, default: 0] += n } }
                }
            }
            return Result(usd: usd, days: reportDays, endDay: end, source: .dailyReports, partial: partial || !notConverted.isEmpty, notConverted: notConverted,
                          estimated: estimated.sorted())
        }
        return Result(usd: portalUSD ?? 0, days: days(in: portalWindow), source: .snapshot)
    }

    /// "USD · 7 days" -> 7, "Apple, last 14 days" -> 14, "USD · sales window" -> nil.
    public static func days(in window: String?) -> Int? {
        guard let w = window, let r = w.range(of: #"(\d{1,3})\s*days?"#, options: .regularExpression) else { return nil }
        return Int(w[r].filter(\.isNumber))
    }

    /// Reports arrive a day or two late, so an end day up to 2 days old is normal; older looks stale.
    public static func isStale(endDay: String, today: String, maxAgeDays: Int = 2) -> Bool {
        (DayMath.between(endDay, today) ?? 0) > maxAgeDays
    }

    /// The key a rolling money number remembers its "since last look" value under: window length, end day, source and
    /// currency, so a different window or source never reads as a change in money.
    public static func rollingKey(_ r: Result, code: String) -> String {
        "money.\(r.days ?? 0)d.\(r.endDay ?? "snapshot").\(r.source.rawValue).\(code)"
    }

    /// "RUB converted at today's rate (estimate)": what the secondary source's currencies are labelled with. `when` is
    /// "today's rate" for amounts converted now, or "the rate when it was read" for days the add-on converted earlier.
    public static func estimateNote(_ codes: [String], when: String = "today's rate") -> String? {
        codes.isEmpty ? nil : "\(codes.sorted().joined(separator: ", ")) converted at \(when) (estimate)"
    }

    /// "as of 27 Nov" (with "(old)" wording left to the caller via `isStale`).
    public static func asOfText(endDay: String) -> String? { DayMath.short(endDay).map { "as of \($0)" } }
}

/// Which calendar months ("2026-11") built from daily reports can't be called complete.
public enum MonthCoverage {
    /// `historyFrom`: the oldest day the sender has read every report back to (nil: not stated, so the earliest day
    /// with a row stands in). A month that starts before it, or holds a day with a partial row, is partial.
    public static func partialMonths(knownDays: [String], partialDays: [String], historyFrom: String?) -> Set<String> {
        var out = Set(partialDays.filter { DayMath.serial($0) != nil }.map { String($0.prefix(7)) })
        if let from = historyFrom.flatMap({ DayMath.serial($0) != nil ? $0 : nil }) ?? knownDays.filter({ DayMath.serial($0) != nil }).min() {
            let month = String(from.prefix(7))
            if from > month + "-01" { out.insert(month) }
        }
        return out
    }
}
