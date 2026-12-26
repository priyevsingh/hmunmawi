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
        /// `usd` = `reportedUSD` (Apple's net for the window's days up to `endDay`) + `liveUSD` (an ESTIMATE of Apple's net
        /// for the days after it, from live purchases). Without live purchases `liveUSD` is 0 and `reportedUSD` = `usd`.
        public let reportedUSD: Double
        public let liveUSD: Double
        /// True when the window runs to today and `liveUSD` is part of the number.
        public let liveApplied: Bool
        /// The window's last day (today's Apple sales day) when live is applied, else the report's `endDay`.
        public let windowEndDay: String?
        /// Live purchases/refunds since the report whose product and currency Apple's table doesn't know yet: NOT in `usd`.
        public let pendingCount: Int
        public let pendingGross: [String: Double]
        /// How many of the pending ones are refunds.
        public let pendingRefunds: Int
        /// Live events turned into money.
        public let liveCounted: Int
        /// Of those, how many were counted at what Apple paid last without knowing the price that was for (see LiveEarnings).
        public let liveUnscaled: Int
        public init(usd: Double, days: Int?, endDay: String? = nil, source: Source = .snapshot, partial: Bool = false,
                    notConverted: [String: Double] = [:], estimated: [String] = [], reportedUSD: Double? = nil, liveUSD: Double = 0,
                    liveApplied: Bool = false, windowEndDay: String? = nil, pendingCount: Int = 0, pendingGross: [String: Double] = [:],
                    pendingRefunds: Int = 0, liveCounted: Int = 0, liveUnscaled: Int = 0) {
            self.usd = usd; self.days = days; self.endDay = endDay; self.source = source
            self.partial = partial; self.notConverted = notConverted; self.estimated = estimated
            self.reportedUSD = reportedUSD ?? usd - liveUSD; self.liveUSD = liveUSD; self.liveApplied = liveApplied
            self.windowEndDay = windowEndDay ?? endDay; self.pendingCount = pendingCount; self.pendingGross = pendingGross
            self.pendingRefunds = pendingRefunds; self.liveCounted = liveCounted; self.liveUnscaled = liveUnscaled
        }
        /// Days after the report's newest day up to the window's end (0 without live).
        public var liveDays: Int { liveApplied ? (DayMath.between(endDay ?? "", windowEndDay ?? "") ?? 0) : 0 }
    }

    /// The live purchase notifications and what Apple pays per unit (see LiveEarnings, also for the last two).
    public struct LiveInput: Sendable {
        public let events: [StoredEvent]
        public let unitProceeds: [String: Double]
        public let now: Date
        public let unitPrices: [String: Double]
        public let reportedByDay: [String: [String: Double]]?
        public init(events: [StoredEvent], unitProceeds: [String: Double], now: Date, unitPrices: [String: Double] = [:],
                    reportedByDay: [String: [String: Double]]? = nil) {
            self.events = events; self.unitProceeds = unitProceeds; self.now = now
            self.unitPrices = unitPrices; self.reportedByDay = reportedByDay
        }
    }

    /// Live events are kept for about 9 days; a report older than this many days can't be completed from them.
    public static let maxLiveGapDays = 8

    /// `dailyRows`: revenue.daily events, one per app and day (see `DailyEvents.oneSourcePerDay`).
    ///
    /// With `live` and a unit table, the window runs to TODAY (Apple's sales day): days up to the report's newest day come
    /// from the rows, later days from the live estimate (LiveEarnings). Without a table (no sale read yet) the number is the
    /// report alone and the live purchases are only counted as pending.
    public static func earnings(dailyRows: [StoredEvent], portalWindow: String?, portalUSD: Double?, reportDays: Int = 14,
                                live: LiveInput? = nil) -> Result {
        let dated = dailyRows.compactMap { e in e.payload[path: "day"]?.string.flatMap { DayMath.serial($0) != nil ? $0 : nil }.map { (e, $0) } }
        if let end = dated.map(\.1).max(), let earliest = dated.map(\.1).min() {
            let today = live.map { LiveEarnings.salesDay($0.now) }
            let gap = today.flatMap { DayMath.between(end, $0) } ?? 0
            let useLive = live != nil && !(live!.unitProceeds.isEmpty) && gap > 0 && gap <= maxLiveGapDays
            let windowEnd = useLive ? today! : end
            guard let start = DayMath.shift(windowEnd, by: -(reportDays - 1)), earliest <= start else {
                return Result(usd: portalUSD ?? 0, days: days(in: portalWindow), source: .snapshot)
            }
            let estimate = live.map { LiveEarnings.estimate(events: $0.events, unitProceeds: gap <= maxLiveGapDays ? $0.unitProceeds : [:],
                                                            unitPrices: $0.unitPrices, reportedByDay: $0.reportedByDay,
                                                            afterDay: end, fromDay: start, now: $0.now) }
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
            let liveUSD = useLive ? (estimate?.netUSD ?? 0) : 0
            // Without a table (or a report too old to complete), live purchases are shown separately, as pending.
            let pending = useLive ? estimate : live.map { l in LiveEarnings.estimate(events: l.events, unitProceeds: [:], afterDay: end, fromDay: start, now: l.now) }
            return Result(usd: usd + liveUSD, days: reportDays, endDay: end, source: .dailyReports, partial: partial || !notConverted.isEmpty,
                          notConverted: notConverted, estimated: estimated.sorted(), reportedUSD: usd, liveUSD: liveUSD, liveApplied: useLive,
                          windowEndDay: windowEnd, pendingCount: pending?.pendingCount ?? 0, pendingGross: pending?.pendingGross ?? [:],
                          pendingRefunds: pending?.pendingRefunds ?? 0, liveCounted: useLive ? (estimate?.counted ?? 0) : 0,
                          liveUnscaled: useLive ? (estimate?.unscaled ?? 0) : 0)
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

    /// The sentence that says what the big number is made of, both parts visible (nil without live purchases to report).
    /// `money` formats US dollars in the person's currency; `asOfTime` is when the live part was last refreshed ("14:05").
    public static func liveLabel(_ r: Result, money: (Double) -> String, asOfTime: String) -> String? {
        func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        // "1 purchase and 2 refunds"
        let bought = r.pendingCount - r.pendingRefunds
        let pending = [bought > 0 ? count(bought, "purchase") : nil, r.pendingRefunds > 0 ? count(r.pendingRefunds, "refund") : nil]
            .compactMap { $0 }.joined(separator: " and ")
        if r.liveApplied, let end = r.endDay.flatMap(DayMath.short) {
            let n = r.liveDays
            var out = "14 days to today: reported by Apple to \(end) \(money(r.reportedUSD)) + live estimate for the last \(n) day\(n == 1 ? "" : "s") \(money(r.liveUSD)) (an estimate from live purchases, as of \(asOfTime))."
            if r.pendingCount > 0 { out += " \(pending) waiting for Apple's report, not included." }
            if r.liveUnscaled > 0 { out += " \(count(r.liveUnscaled, "payment")) counted at what Apple paid last time, without checking for a changed price." }
            out += " The estimate uses what Apple paid per unit for the same product and currency before (after tax and commission); it can be off when Apple's commission changes after a year of paid service, and a payment in a new currency or for a new product waits for Apple's report."
            return out
        }
        if r.pendingCount > 0 {
            return "\(pending) since Apple's last report \(r.pendingCount == 1 ? "is" : "are") shown separately, as pending: not in this number until Apple's report includes them."
        }
        return nil
    }

    /// The key a rolling money number remembers its "since last look" value under: window length, end day, source and
    /// currency, so a different window or source never reads as a change in money.
    public static func rollingKey(_ r: Result, code: String) -> String {
        // The live part's end day is in the key: a new purchase moves the number (that IS a money change), but a window that
        // starts running to a new day, or a switch between report-only and live, is never read as one.
        // "money2": 1.9.21 works the live part out differently; under the old key that would have read as a change in money.
        "money2.\(r.days ?? 0)d.\(r.endDay ?? "snapshot").\(r.liveApplied ? "live-" + (r.windowEndDay ?? "") : "report").\(r.source.rawValue).\(code)"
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
