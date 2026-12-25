import Foundation

/// One app's versions, newest first, with what the numbers did around the moment each one went live.
/// Apple's version list has no go-live date, so Hmunmawi notes it itself: the time it first saw the live version change
/// (accurate to its check interval, an hour). Versions that went live before Hmunmawi was watching have no such time and
/// are shown without a "what moved" line, never with a guess.
public struct ReleaseEntry: Sendable, Equatable {
    public struct Effect: Sendable, Equatable {
        public var downloadsBefore: Double, downloadsAfter: Double      // per day
        public var proceedsBefore: Double, proceedsAfter: Double        // USD per day
        public var daysAfter: Int
        public var complete: Bool                                       // the full window has passed
    }
    public var version: String
    public var state: String?
    public var created: Date?
    public var liveSeenAt: Date?
    public var effect: Effect?

    /// "First-time downloads a day 3.1 → 4.6 · proceeds a day $1.20 → $2.10 (7 days after, Apple's sales report)". `money` formats a
    /// USD amount (the app passes its display currency).
    public func effectLine(money: (Double) -> String = { String(format: "$%.2f", $0) }) -> String? {
        guard let e = effect else { return nil }
        let d = String(format: "%.1f → %.1f", e.downloadsBefore, e.downloadsAfter)
        let p = "\(money(e.proceedsBefore)) → \(money(e.proceedsAfter))"
        return "First-time downloads a day \(d) · proceeds a day \(p) (\(e.complete ? "" : "so far, ")\(e.daysAfter) days after; Apple's sales report)"
    }
}

public enum ReleaseTimeline {
    private static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        return f.date(from: s) ?? { f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.date(from: s) }()
    }

    private static func dayDate(_ s: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.date(from: s)
    }

    private static func dayText(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    /// - versions: the newest `versions.snapshot` snapshot for this app.
    /// - history: this app's `release.snapshot` events (any order), each carrying `live_version`.
    /// - daily: this app's `revenue.daily` events (`day`, `units`, `proceeds_usd`).
    /// - publicLive: the version Apple's public App Store page says is live, with its release day ("2026-10-29"). It is the
    ///   real go-live day for that version, so it is always used for it.
    public static func build(versions: StoredEvent?, history: [StoredEvent], daily: [StoredEvent], window: Int = 7,
                             publicLive: (version: String, day: String)? = nil) -> [ReleaseEntry] {
        // When each version was first seen going live (not the first snapshot Hmunmawi ever took: that one only says what was live).
        var seen: [String: Date] = [:]
        var previous: String?
        for e in history.sorted(by: { $0.occurredAt < $1.occurredAt }) {
            guard let live = e.payload[path: "live_version"]?.string else { continue }
            if let p = previous, p != live, seen[live] == nil { seen[live] = Date(timeIntervalSince1970: Double(e.occurredAt) / 1000) }
            previous = live
        }
        // Apple's own day wins over the moment Hmunmawi noticed (up to a day or more later): one date on every screen.
        if let p = publicLive, let d = dayDate(p.day) { seen[p.version] = d }
        // One sender and one reading per day, like every other sales figure (see DailyEvents).
        var days: [Int: (units: Double, usd: Double)] = [:]
        for e in DailyEvents.oneSourcePerDay(daily) {
            guard let d = e.payload[path: "day"]?.string.flatMap(DayNumber.of) else { continue }
            days[d] = (e.payload[path: "units"]?.number ?? 0, e.payload[path: "proceeds_usd"]?.number ?? 0)
        }
        let known = (days.keys.min() ?? 0)...(days.keys.max() ?? 0)
        /// Per calendar day, over the part of `span` the reports cover: Apple sends no row for a day without sales, so
        /// that day counts as 0 instead of being left out.
        func average(_ span: ClosedRange<Int>) -> (n: Int, units: Double, usd: Double)? {
            guard !days.isEmpty, span.overlaps(known) else { return nil }
            let part = span.clamped(to: known)
            let picked = part.compactMap { days[$0] }
            return (part.count, picked.map(\.units).reduce(0, +) / Double(part.count), picked.map(\.usd).reduce(0, +) / Double(part.count))
        }
        let rows = versions?.payload[path: "versions"]?.array ?? []
        return rows.compactMap { v -> ReleaseEntry? in
            guard let number = v[path: "version"]?.string else { return nil }
            let live = seen[number]
            var effect: ReleaseEntry.Effect?
            if let live {
                // The same 7 days on each side as the release report card, so the two never disagree.
                let day = DayNumber.of(dayText(live)) ?? 0
                if let b = average((day - window)...(day - 1)), let a = average(day...(day + window - 1)), b.n >= 3, a.n >= 3 {
                    effect = .init(downloadsBefore: b.units, downloadsAfter: a.units, proceedsBefore: b.usd, proceedsAfter: a.usd,
                                   daysAfter: a.n, complete: a.n == window)
                }
            }
            return ReleaseEntry(version: number, state: v[path: "state"]?.string, created: date(v[path: "created"]?.string), liveSeenAt: live, effect: effect)
        }.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }
}
