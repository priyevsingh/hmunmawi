import Foundation

/// Persisted, bounded retries for Mac jobs that Hmunmawi starts (including Safari-lock jobs).
/// Backoff is 1, 5, 15 and 30 minutes, and a retry is skipped once the next scheduled slot is due.
/// Soft Safari failures (SafariBusy or a closed tab) do not show a failure card while a last-good
/// `x/native.json` is still fresh (under 6 hours); one attention notice is allowed only after the
/// retry budget runs out. State is a file, so it survives relaunch.
public enum MacJobRetry {
    public static let delays: [TimeInterval] = [60, 5 * 60, 15 * 60, 30 * 60]
    public static let freshAge: TimeInterval = 6 * 60 * 60

    /// Labels of jobs that take the shared Safari lock (same helper as the hub scripts).
    public static let safariLockLabels: Set<String> = [
        "com.escapethematrix.x-native-read",
        "com.escapethematrix.x-unfollow",
        "com.escapethematrix.zoho-mail-watch",
    ]

    public struct State: Codable, Equatable, Sendable {
        public var label: String
        public var failedAt: Date
        public var attempts: Int
        public var nextRetryAt: Date?
        public var nextSlotAt: Date?
        public var exhausted: Bool
        public var soft: Bool
        public var attentionEmitted: Bool
        public var reason: String?

        public init(label: String, failedAt: Date, attempts: Int = 0, nextRetryAt: Date? = nil,
                    nextSlotAt: Date? = nil, exhausted: Bool = false, soft: Bool = false,
                    attentionEmitted: Bool = false, reason: String? = nil) {
            self.label = label; self.failedAt = failedAt; self.attempts = attempts
            self.nextRetryAt = nextRetryAt; self.nextSlotAt = nextSlotAt
            self.exhausted = exhausted; self.soft = soft
            self.attentionEmitted = attentionEmitted; self.reason = reason
        }

        /// Hide the red failure card: a soft Safari failure still inside the retry budget.
        public var suppressFailureCard: Bool { soft && !exhausted }
    }

    public static var file: URL {
        let d = URL.applicationSupportDirectory.appending(path: "Hmunmawi", directoryHint: .isDirectory)
        return d.appending(path: "job-retries.json")
    }

    public static func load(from url: URL = file) -> [String: State] {
        guard let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([String: State].self, from: data) else { return [:] }
        return rows
    }

    public static func save(_ states: [String: State], to url: URL = file) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(states) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// SafariBusy or a closed tab (from a log line or exit note).
    public static func isSoftSafariFailure(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.contains("safaribusy") { return true }
        if t.contains("another job is using safari") { return true }
        if t.contains("tab was closed") { return true }
        if t.contains("the x tab was closed") { return true }
        if t.contains("notab") { return true }
        if t.contains("read failed:") && (t.contains("safari") || t.contains("tab")) { return true }
        return false
    }

    public static func usesSafariLock(_ label: String) -> Bool {
        safariLockLabels.contains(label) || label.hasSuffix(".x-native-read") || label.hasSuffix(".x-unfollow")
            || label.hasSuffix(".zoho-mail-watch")
    }

    /// Last 8 KB of a job log (stdout/stderr path from the LaunchAgent file).
    public static func tailLog(_ path: String, maxBytes: Int = 8192) -> String {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let data = try? Data(contentsOf: url) else { return "" }
        let slice = data.count > maxBytes ? data.suffix(maxBytes) : data
        return String(decoding: slice, as: UTF8.self)
    }

    public static func logPaths(fromPlist plist: URL) -> [String] {
        guard let data = try? Data(contentsOf: plist),
              let p = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        return ["StandardOutPath", "StandardErrorPath"].compactMap { p[$0] as? String }.map { ($0 as NSString).expandingTildeInPath }
    }

    public static func classify(label: String, logs: [String]) -> (soft: Bool, reason: String?) {
        let text = logs.joined(separator: "\n")
        if isSoftSafariFailure(text) {
            let reason: String
            if text.lowercased().contains("tab") && text.lowercased().contains("closed") {
                reason = "the Safari tab was closed"
            } else {
                reason = "another job is using Safari"
            }
            return (true, reason)
        }
        return (usesSafariLock(label) && isSoftSafariFailure(text), nil)
    }

    /// `x/native.json` (or the configured X file when it is that path) is younger than `freshAge`.
    public static func isFresh(url: URL?, now: Date = .now, maxAge: TimeInterval = freshAge) -> Bool {
        guard let url, let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate else { return false }
        return now.timeIntervalSince(modified) >= 0 && now.timeIntervalSince(modified) < maxAge
    }

    /// Next clock time from a routine's `at` ("03:50,09:50") and/or `every` ("5 min", "30 min").
    public static func nextSlot(at: String?, every: String?, now: Date, calendar: Calendar = .current) -> Date? {
        var candidates: [Date] = []
        if let at, !at.isEmpty {
            for raw in at.split(separator: ",") {
                let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: ":")
                guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
                      (0...23).contains(h), (0...59).contains(m) else { continue }
                var dc = calendar.dateComponents([.year, .month, .day], from: now)
                dc.hour = h; dc.minute = m; dc.second = 0
                if let today = calendar.date(from: dc) {
                    candidates.append(today > now ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today)
                }
            }
        }
        if let every, let period = parseEvery(every) {
            candidates.append(now.addingTimeInterval(period))
        }
        return candidates.min()
    }

    public static func parseEvery(_ every: String) -> TimeInterval? {
        let t = every.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = t.split(separator: " ")
        guard let n = parts.first.flatMap({ Int($0) }), n > 0 else { return nil }
        if t.contains("hour") { return TimeInterval(n * 3600) }
        if t.contains("min") { return TimeInterval(n * 60) }
        return nil
    }

    /// When to retry next, or `nil` if the budget is used up or the next scheduled slot comes first.
    public static func nextRetry(attempts: Int, failedAt: Date, nextSlot: Date?, now: Date = .now) -> (date: Date?, exhausted: Bool) {
        guard attempts < delays.count else { return (nil, true) }
        let fire = failedAt.addingTimeInterval(delays[attempts])
        if let slot = nextSlot, fire >= slot { return (nil, true) }
        if fire <= now { return (now, false) }
        return (fire, false)
    }

    /// Apply one observed outcome. `attempts` is the number of retries already started.
    public static func record(label: String, ok: Bool, soft: Bool, reason: String?, now: Date,
                              nextSlot: Date?, previous: State?) -> State? {
        if ok { return nil }
        var state = previous ?? State(label: label, failedAt: now, soft: soft, reason: reason)
        if previous == nil {
            state.failedAt = now
        }
        state.soft = state.soft || soft
        if let reason { state.reason = reason }
        state.nextSlotAt = nextSlot
        let step = nextRetry(attempts: state.attempts, failedAt: state.failedAt, nextSlot: nextSlot, now: now)
        state.nextRetryAt = step.date
        state.exhausted = step.exhausted || (nextSlot.map { now >= $0 } ?? false)
        if state.exhausted { state.nextRetryAt = nil }
        return state
    }

    /// `ASC_PAUSED_UNTIL=2026-12-03T01:52:00Z` as the last line of a hub job's log: only Apple's hourly App Store
    /// Connect limit stopped it (asc_budget.py, shared with QuotaLedger). Ignored when more than 2 hours old.
    public static func ascPausedUntil(_ logs: [String], now: Date = .now) -> Date? {
        for log in logs {
            guard let last = log.split(whereSeparator: \.isNewline).last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
                  let r = last.range(of: "ASC_PAUSED_UNTIL=") else { continue }
            let stamp = String(last[r.upperBound...].prefix { !$0.isWhitespace })
            guard let until = ISO8601DateFormatter().date(from: stamp), until > now.addingTimeInterval(-7200) else { continue }
            return until
        }
        return nil
    }

    /// Apple's limit: one retry a minute after the hour resets, instead of 1, 5, 15 and 30 minutes (3 Dec 2026: four
    /// quick full-refresh reruns spent the rest of the hour). None when the next scheduled slot comes first.
    public static func recordRateLimited(label: String, until: Date, now: Date, nextSlot: Date?, previous: State?) -> State {
        var s = previous ?? State(label: label, failedAt: now)
        s.reason = "Apple's hourly App Store Connect limit; one retry after it resets"
        s.nextSlotAt = nextSlot
        let fire = max(until.addingTimeInterval(60), now)
        if let slot = nextSlot, fire >= slot {
            s.exhausted = true; s.nextRetryAt = nil
            return s
        }
        s.attempts = max(s.attempts, delays.count - 1)
        s.nextRetryAt = fire
        s.exhausted = false
        return s
    }

    /// Whether a retry should be started now (and the state after that start).
    public static func shouldStartRetry(_ state: State, now: Date = .now) -> (go: Bool, state: State) {
        var s = state
        if s.exhausted { return (false, s) }
        if let slot = s.nextSlotAt, now >= slot {
            s.exhausted = true
            s.nextRetryAt = nil
            return (false, s)
        }
        guard let due = s.nextRetryAt, now >= due, s.attempts < delays.count else { return (false, s) }
        s.attempts += 1
        if s.attempts >= delays.count {
            s.exhausted = true
            s.nextRetryAt = nil
        } else {
            let step = nextRetry(attempts: s.attempts, failedAt: s.failedAt, nextSlot: s.nextSlotAt, now: now)
            s.nextRetryAt = step.date
            s.exhausted = step.exhausted
            if s.exhausted { s.nextRetryAt = nil }
        }
        return (true, s)
    }
}
