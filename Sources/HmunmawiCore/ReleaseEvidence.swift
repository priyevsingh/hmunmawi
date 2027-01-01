import Foundation

/// What App Store Connect proves about when a version was NOT on the App Store yet. Used to leave a build that no
/// customer could have (a device test run reports to Sentry as "production" too) out of crash figures and open problems.
///
/// Apple's version list has no go-live date, but every reading says what was live at that moment. So the question is
/// never "when did it go live?" (a guess) but "did a reading taken after this day still show it unreleased?" (a fact).
/// Without such a reading the sessions count: unknown app, unreadable version, no App Store connection, the day of the
/// release itself, or the same version already released on another platform.
public struct ReleaseEvidence: Codable, Equatable, Sendable {
    struct AppFacts: Codable, Equatable, Sendable {
        var ids: Set<String> = []                  // App Store ids behind this name (two apps with one name: no answer)
        var listed = false                         // the full version list was read
        var released: [String: Millis] = [:]       // version -> earliest reading that shows it released
        var before: [String: Millis] = [:]         // version -> latest reading that shows it not released yet
        var ceilings: [String: Millis] = [:]       // live version ("" = none yet) -> latest reading with it as the live one
        var namesMatch = false                     // the crash reporter uses the same version numbers as the App Store
    }
    private(set) var apps: [String: AppFacts] = [:]

    /// Longer than the slowest App Store check (3 hours for a parked app): until the next reading a version that was
    /// unreleased at the last one is still taken as unreleased, so a test run isn't reported and taken back an hour later.
    public static let grace: Millis = 3 * 3_600_000 + 1_800_000
    static let keep: Millis = 62 * 86_400_000
    /// Kinds `absorb` reads.
    public static let kinds: Set<String> = ["versions.snapshot", ReleaseStage.snapshotKind, ReleaseStage.stageKind, "crash.daily"]

    static let unreleasedStates: Set<String> = [
        "PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW", "REJECTED", "METADATA_REJECTED",
        "INVALID_BINARY", "DEVELOPER_REJECTED", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE",
        "WAITING_FOR_EXPORT_COMPLIANCE", "PENDING_CONTRACT",
    ]
    static let releasedStates: Set<String> = [
        "READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE",
    ]

    public init() {}

    /// "2.1.0" -> "2.1"; nil for anything that isn't a dotted number (a commit hash, "2.1-beta").
    static func clean(_ version: String?) -> String? {
        guard let version, version.wholeMatch(of: /\d{1,6}(\.\d{1,6}){0,3}/) != nil else { return nil }
        var parts = version.split(separator: ".").compactMap { Int($0) }
        while parts.count > 1, parts.last == 0 { parts.removeLast() }
        return parts.map(String.init).joined(separator: ".")
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").compactMap { Int($0) }, y = b.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// Learns from stored events, in any order; the same event twice changes nothing.
    public mutating func absorb(_ events: [StoredEvent]) {
        for e in events where Self.kinds.contains(e.kind) && e.kind != "crash.daily" && e.source == DailyEvents.appleSource {
            let key = AppNameKey.key(e.app)
            guard !key.isEmpty else { continue }
            var a = apps[key] ?? AppFacts()
            let at = e.occurredAt, p = e.payload
            func released(_ v: String?) { if let v = Self.clean(v) { a.released[v] = min(a.released[v] ?? at, at) } }
            func unreleased(_ v: String?) { if let v = Self.clean(v) { a.before[v] = max(a.before[v] ?? at, at) } }
            switch e.kind {
            case "versions.snapshot":
                if let id = p[path: "app_id"]?.string { a.ids.insert(id) }
                a.listed = true
                for v in p[path: "versions"]?.array ?? [] {
                    let state = v[path: "state"]?.string ?? ""
                    if Self.releasedStates.contains(state) { released(v[path: "version"]?.string) }
                    else if Self.unreleasedStates.contains(state) { unreleased(v[path: "version"]?.string) }
                }
            case ReleaseStage.stageKind:
                let state = p[path: "state"]?.string ?? ""
                if Self.releasedStates.contains(state) { released(p[path: "version"]?.string) }
                else if Self.unreleasedStates.contains(state) { unreleased(p[path: "version"]?.string) }
            default:
                let live = p[path: "live_version"]?.string, state = p[path: "state"]?.string
                released(live)
                let waiting = state.map(Self.unreleasedStates.contains) ?? false
                if waiting { unreleased(p[path: "version"]?.string) }
                // A next version in a state not known here may be going out right now: this reading proves nothing more.
                guard state == nil || waiting else { break }
                if let live = Self.clean(live) {
                    a.ceilings[live] = max(a.ceilings[live] ?? at, at)
                } else if p[path: "live"] == .bool(false), waiting {
                    a.ceilings[""] = max(a.ceilings[""] ?? at, at)
                }
            }
            apps[key] = a
        }
        for e in events where e.kind == "crash.daily" {
            let key = AppNameKey.key(e.app)
            guard let a = apps[key], !a.namesMatch else { continue }
            if (e.payload[path: "releases"]?.array ?? []).contains(where: { r in
                Self.clean(r[path: "release"]?.string.map(FreezeClassifier.version)).map { a.released[$0] != nil } ?? false
            }) { apps[key]?.namesMatch = true }
        }
        let newest = apps.values.flatMap { Array($0.before.values) + Array($0.ceilings.values) }.max() ?? 0
        apps = apps.mapValues { facts in
            var a = facts
            a.before = a.before.filter { $0.value > newest - Self.keep }
            a.ceilings = a.ceilings.filter { $0.value > newest - Self.keep }
            return a
        }
    }

    /// True only when App Store Connect shows that this version ("com.example.app@2.1+30" or "2.1") was not on the App
    /// Store at `at`. False means "released or not known": count it.
    public func wasUnreleased(app: String?, release: String, at: Millis, now: Millis) -> Bool {
        guard let a = apps[AppNameKey.key(app)], a.listed, a.ids.count <= 1 else { return false }
        let text = FreezeClassifier.version(release)
        guard let v = Self.clean(text) else { return false }
        var proof = a.before[v]
        // A version App Store Connect doesn't have yet: newer than the live one, which was still live at the reading.
        // Only when the crash reporter's numbers are known to be App Store version numbers, or nothing was ever released.
        if text.contains("."), a.namesMatch || a.released.isEmpty {
            for (live, t) in a.ceilings where live.isEmpty || Self.isNewer(v, than: live) { proof = max(proof ?? t, t) }
        }
        guard let proof else { return false }
        let out = a.released[v]
        if let out, out <= proof { return false }   // already out on another platform (or the readings disagree)
        return at <= proof || (out == nil && now - proof <= Self.grace)
    }

    /// The same events with unreleased builds taken out of `crash.daily` rows and `issues.snapshot` lists. Everything else
    /// is returned untouched, so are rows that include TestFlight (asked for) or don't say which versions they cover.
    /// `mark` changes whenever what was taken out changes.
    public func scoped(_ events: [StoredEvent], now: Millis) -> (events: [StoredEvent], mark: String) {
        guard !apps.isEmpty else { return (events, "") }
        var out = events, mark: [String] = []
        for i in events.indices {
            let e = events[i]
            guard e.kind == "crash.daily" || e.kind == "issues.snapshot", case .object(let p) = e.payload,
                  p["environments"]?.string == "production" else { continue }
            if let changed = e.kind == "crash.daily" ? crashRow(e, p, now: now) : issueList(p, now: now) {
                out[i].payload = .object(changed.payload)
                mark.append("\(e.id):\(changed.count)")
            }
        }
        return (out, mark.joined(separator: ","))
    }

    private static func sum(_ rows: [JSONValue], _ field: String) -> Double? {
        var total = 0.0
        for r in rows { guard let n = r[path: field]?.number else { return nil }; total += n }
        return total
    }

    private func crashRow(_ e: StoredEvent, _ p: [String: JSONValue], now: Millis) -> (payload: [String: JSONValue], count: Int)? {
        guard let rows = p["releases"]?.array, let sessions = p["sessions"]?.number, let crashed = p["crashed"]?.number,
              let day = p["day"]?.string.flatMap(DayNumber.of) else { return nil }
        let dayEnd = Millis(day + 1) * 86_400_000   // Sentry's day is UTC
        func early(_ r: JSONValue) -> Bool {
            r[path: "release"]?.string.map { wasUnreleased(app: e.app, release: $0, at: dayEnd, now: now) } ?? false
        }
        let gone = rows.filter(early), kept = rows.filter { !early($0) }
        guard !gone.isEmpty, let goneSessions = Self.sum(gone, "sessions"), let goneCrashed = Self.sum(gone, "crashed") else { return nil }
        var q = p
        let left = max(0, sessions - goneSessions), bad = min(left, max(0, crashed - goneCrashed))
        q["sessions"] = .number(left)
        q["crashed"] = .number(bad)
        q["crash_free_rate"] = left > 0 ? .number((1 - bad / left) * 100) : nil
        q["releases"] = .array(kept)
        // People are not additive over versions; the sum is the most it can be. Unknown (left out) rather than wrong.
        q["users"] = Self.sum(kept, "users").map { .number(min($0, p["users"]?.number ?? $0)) }
        q["crashed_users"] = bad == 0 ? .number(0)
            : goneCrashed == 0 ? p["crashed_users"]
            : Self.sum(kept, "crashed_users").map { .number(min($0, p["crashed_users"]?.number ?? $0)) }
        q["unreleased_sessions"] = .number(goneSessions)
        q["unreleased_crashed"] = .number(goneCrashed)
        return (q, gone.count)
    }

    private func issueList(_ p: [String: JSONValue], now: Millis) -> (payload: [String: JSONValue], count: Int)? {
        var held: [JSONValue] = [], changes = 0
        let list = (p["issues"]?.array ?? []).compactMap { issue -> JSONValue? in
            guard case .object(var o) = issue, let rows = o["releases"]?.array, !rows.isEmpty else { return issue }
            func early(_ r: JSONValue) -> Bool {
                guard let release = r[path: "release"]?.string, let seen = r[path: "last_seen"]?.string.flatMap(Self.date) else { return false }
                return wasUnreleased(app: o["project"]?.string, release: release, at: Millis(seen.timeIntervalSince1970 * 1000), now: now)
            }
            let kept = rows.filter { !early($0) }
            guard kept.count < rows.count else { return issue }
            changes += rows.count - kept.count
            guard !kept.isEmpty else { if let id = o["id"] { held.append(id) }; return nil }
            o["releases"] = .array(kept)
            if let n = Self.sum(kept, "count") { o["count"] = .number(min(n, o["count"]?.number ?? n)) }
            if let n = Self.sum(kept, "users") { o["users"] = .number(min(n, o["users"]?.number ?? n)) }
            if let last = kept.compactMap({ $0[path: "last_seen"]?.string }).max(by: { (Self.date($0) ?? .distantPast) < (Self.date($1) ?? .distantPast) }) {
                o["last_seen"] = .string(last)
            }
            return .object(o)
        }
        guard changes > 0 else { return nil }
        var q = p
        q["issues"] = .array(list)
        q["held_back"] = .array(held)
        return (q, changes)
    }

    static func date(_ s: String) -> Date? {
        (try? Date(s, strategy: .iso8601)) ?? (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}
