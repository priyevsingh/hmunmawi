import Foundation

/// The one crash-free rule every screen, alert and notification uses (health card, Today, overview tile, menu bar).
///
/// Why one rule: a single TestFlight tester's relaunch loop once showed as "Crash-free 60.4%" and "1 needs fixing"
/// on the health card, while the iOS apps had no real crash at all. So:
/// - the figure is a session-weighted rate over the last 7 complete days (a 15-session day can't swing it);
/// - the Sentry add-on only reads production sessions (TestFlight/debug are opt-in), and this rule still needs
///   enough sessions and more than one affected person before an app counts as "needs fixing";
/// - an app below the threshold with too few sessions or one affected person is a note, never red.
public enum CrashFree {
    /// Complete days (UTC, the day Sentry reports) the rate covers; today is excluded because it is still filling up.
    public static let windowDays = 7
    /// Below this share of crash-free sessions an app can need fixing (Apple's own target is 99.5% and often missed by
    /// small apps; 98% means 1 session in 50 crashes).
    public static let thresholdPercent = 98.0
    /// Fewer sessions than this in the window are too few to call a rate.
    public static let minSessions = 40
    /// At least this many different people must have crashed (when the sender gives people; else crashed sessions).
    public static let minCrashedPeople = 2

    public struct AppRate: Equatable, Sendable {
        public let app: String
        public let sessions: Int
        public let crashed: Int
        /// People who crashed in the window (summed per day, so a person on two days counts twice), nil without it.
        public let crashedPeople: Int?
        public var percent: Double { sessions > 0 ? (1 - Double(crashed) / Double(sessions)) * 100 : 100 }
        /// True only for a rate that is low on enough sessions and affects more than one person.
        public var needsFixing: Bool {
            guard sessions >= CrashFree.minSessions, percent < CrashFree.thresholdPercent else { return false }
            return (crashedPeople ?? crashed) >= CrashFree.minCrashedPeople
        }
        /// Low rate that does not qualify (too few sessions, or a single person): shown as a note, never red.
        public var isNote: Bool { crashed > 0 && !needsFixing && percent < CrashFree.thresholdPercent }
    }

    private static func dayKey(_ e: StoredEvent) -> String {
        e.payload[path: "day"]?.string
            ?? Date(timeIntervalSince1970: Double(e.occurredAt) / 1000)
                .formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
    }

    /// The UTC day strings of the window, oldest first (the 7 complete days before `now`'s UTC day).
    static func windowDayKeys(now: Date) -> [String] {
        let f = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        return (1...windowDays).reversed().map { now.addingTimeInterval(-Double($0) * 86_400).formatted(f) }
    }

    /// The newest crash row of each app and day in the window (a later re-read of a day replaces the early one).
    private static func newest(_ events: [StoredEvent], now: Date) -> [StoredEvent] {
        let days = Set(windowDayKeys(now: now))
        var best: [String: StoredEvent] = [:]
        for e in events where e.kind == "crash.daily" {
            let d = dayKey(e)
            guard days.contains(d), e.payload[path: "sessions"]?.number != nil else { continue }
            let k = (e.app ?? "") + "|" + d
            if let old = best[k], (old.occurredAt, old.id) >= (e.occurredAt, e.id) { continue }
            best[k] = e
        }
        return Array(best.values)
    }

    /// One version of an app over the window ("4.1.7", whatever its build number), nil when Sentry had no sessions of it.
    public static func version(_ version: String, of app: String, _ events: [StoredEvent], now: Date = .now) -> AppRate? {
        var sessions = 0, crashed = 0
        for e in newest(events, now: now) where e.app == app {
            for r in e.payload[path: "releases"]?.array ?? [] where r[path: "release"]?.string.map(FreezeClassifier.version) == version {
                sessions += Int(safe: r[path: "sessions"]?.number ?? 0)
                crashed += Int(safe: r[path: "crashed"]?.number ?? 0)
            }
        }
        return sessions > 0 ? AppRate(app: app, sessions: sessions, crashed: min(crashed, sessions), crashedPeople: nil) : nil
    }

    /// One row per app and day.
    static func daily(_ events: [StoredEvent], now: Date) -> [(app: String, day: String, sessions: Int, crashed: Int, people: Int?)] {
        newest(events, now: now).map { e in
            let sessions = Int(safe: e.payload[path: "sessions"]?.number ?? 0)
            var crashed = Int(safe: e.payload[path: "crashed"]?.number ?? 0)
            if e.payload[path: "crashed"]?.number == nil, let r = e.payload[path: "crash_free_rate"]?.number {
                crashed = Int((Double(sessions) * (1 - (r <= 1 ? r : r / 100))).rounded())
            }
            // People who crashed: given by the sender, or none when nothing crashed that day; unknown otherwise.
            let people = e.payload[path: "crashed_users"]?.number.map { Int(safe: $0) } ?? (crashed == 0 ? 0 : nil)
            return (e.app ?? "App", dayKey(e), sessions, min(crashed, sessions), people)
        }
    }

    /// Per app over the window, apps with sessions only, worst first then by name.
    public static func apps(_ events: [StoredEvent], now: Date = .now) -> [AppRate] {
        let rows = daily(events, now: now)
        return Dictionary(grouping: rows, by: \.app).map { app, r in
            let people: Int? = r.contains { $0.people == nil } ? nil : r.reduce(0) { $0 + ($1.people ?? 0) }
            return AppRate(app: app, sessions: r.reduce(0) { $0 + $1.sessions }, crashed: r.reduce(0) { $0 + $1.crashed }, crashedPeople: people)
        }
        .filter { $0.sessions > 0 }
        .sorted { ($0.percent, $0.app) < ($1.percent, $1.app) }
    }

    /// All apps together over the window (the big number), nil without any session.
    public static func overall(_ events: [StoredEvent], now: Date = .now) -> Double? {
        let a = apps(events, now: now), s = a.reduce(0) { $0 + $1.sessions }
        guard s > 0 else { return nil }
        return (1 - Double(a.reduce(0) { $0 + $1.crashed }) / Double(s)) * 100
    }

    /// One point per complete day: all apps together, oldest first (the little chart). Days with no sessions are left out.
    public static func trend(_ events: [StoredEvent], now: Date = .now) -> [(day: String, percent: Double)] {
        let rows = daily(events, now: now)
        return Dictionary(grouping: rows, by: \.day).compactMap { day, r -> (String, Double)? in
            let s = r.reduce(0) { $0 + $1.sessions }
            guard s > 0 else { return nil }
            return (day, (1 - Double(r.reduce(0) { $0 + $1.crashed }) / Double(s)) * 100)
        }.sorted { $0.0 < $1.0 }.map { (day: $0.0, percent: $0.1) }
    }
}
