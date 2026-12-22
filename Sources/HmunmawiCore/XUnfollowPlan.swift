import Foundation

/// The unfollow plan: what to unfollow (the criteria), how fast, who is never touched, and where it stands (Not started,
/// Running, Paused, Held, Complete). Pure, so it is tested without X or Safari. The pacing, the page checks and the
/// click live in `XUnfollow`; the list, the day's progress and the done/skipped records live in `XUnfollow.State`.
public enum XUnfollowPlan {
    public enum Criteria: String, CaseIterable, Sendable {
        /// Only accounts that don't follow you back.
        case nonFollowbacks = "non-followbacks"
        /// A number of accounts chosen at random from everyone you follow.
        case random
    }

    public static let defaultRandom = 25, maxRandom = 500
    public static let defaultProtectRecent = 50, maxProtectRecent = 500

    public struct Settings: Equatable, Sendable {
        public var criteria: Criteria = .nonFollowbacks
        public var randomCount = defaultRandom
        /// Random mode only: also draw from people who follow you back (off by default).
        public var includeMutuals = false
        public var perDay = XUnfollow.defaultPerDay
        public var window = XUnfollow.defaultWindow
        public var keep: Set<String> = []
        /// Your most recent follows are never touched: you followed them on purpose, lately.
        public var protectRecent = defaultProtectRecent
        public init() {}
    }

    // MARK: Settings <-> routine parameters (validated as they are read)

    public static func settings(_ p: [String: String]?) -> Settings {
        var s = Settings()
        s.criteria = Criteria(rawValue: p?["criteria"] ?? "") ?? .nonFollowbacks
        s.randomCount = min(max(Int(p?["random_count"] ?? "") ?? defaultRandom, 1), maxRandom)
        s.includeMutuals = p?["include_mutuals"] == "1"
        s.perDay = XUnfollow.perDay(p?["per_day"])
        s.window = XUnfollow.window(p?["window"]) != nil ? (p?["window"] ?? XUnfollow.defaultWindow) : XUnfollow.defaultWindow
        s.keep = XUnfollow.keepSet(p?["keep"])
        s.protectRecent = min(max(Int(p?["protect_recent"] ?? "") ?? defaultProtectRecent, 0), maxProtectRecent)
        return s
    }

    /// The routine parameters for these settings (what is saved with the routine).
    public static func params(_ s: Settings, keeping other: [String: String] = [:]) -> [String: String] {
        var p = other
        p["criteria"] = s.criteria.rawValue
        p["random_count"] = String(s.randomCount)
        p["include_mutuals"] = s.includeMutuals ? "1" : "0"
        p["per_day"] = String(s.perDay)
        p["window"] = s.window
        p["keep"] = s.keep.sorted().joined(separator: ", ")
        p["protect_recent"] = String(s.protectRecent)
        return p
    }

    /// What is wrong with the numbers and the window you typed, in plain words (empty when fine).
    public static func problems(perDay: String, window: String, randomCount: String, protectRecent: String) -> [String] {
        var out: [String] = []
        if let n = Int(perDay.trimmingCharacters(in: .whitespaces)) {
            if !(1...XUnfollow.maxPerDay).contains(n) { out.append("Unfollows a day must be between 1 and \(XUnfollow.maxPerDay).") }
        } else { out.append("Unfollows a day must be a number.") }
        if XUnfollow.window(window) == nil { out.append("The window must look like 10:00-20:00 and last at least an hour.") }
        if let n = Int(randomCount.trimmingCharacters(in: .whitespaces)) {
            if !(1...maxRandom).contains(n) { out.append("The number of accounts must be between 1 and \(maxRandom).") }
        } else { out.append("The number of accounts must be a number.") }
        if let n = Int(protectRecent.trimmingCharacters(in: .whitespaces)) {
            if !(0...maxProtectRecent).contains(n) { out.append("Protected recent follows must be between 0 and \(maxProtectRecent).") }
        } else { out.append("Protected recent follows must be a number.") }
        return out
    }

    // MARK: Building the list

    /// One row of your Following page, newest follow first (the page lists them in that order).
    public struct Row: Equatable, Sendable {
        public var handle: String, back: Bool
        public init(handle: String, back: Bool) { self.handle = handle; self.back = back }
    }

    /// The Following page's answer (`XSafariFinds.followingJS`) -> rows in page order, each handle once. Nil when it
    /// didn't answer with a list.
    public static func rows(fromFollowing json: String) -> [Row]? {
        guard let d = json.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let users = o["users"] as? [[String: Any]] else { return nil }
        var seen = Set<String>()
        return users.compactMap { u in
            guard let h = (u["handle"] as? String).flatMap(XNative.validHandle), seen.insert(h.lowercased()).inserted else { return nil }
            return Row(handle: h, back: (u["back"] as? Bool) != false)    // not clearly "not following back" counts as a follow-back
        }
    }

    /// The frozen list for these settings. Never in it: your Keep list, your most recent follows (`protectRecent`) and,
    /// unless you ask for them in random mode, people who follow you back. Big accounts are skipped on their profile.
    public static func build(rows: [Row], settings s: Settings, using rng: inout some RandomNumberGenerator) -> [XUnfollow.Account] {
        let recent = Set(rows.prefix(s.protectRecent).map { $0.handle.lowercased() })
        let pool = rows.filter { !s.keep.contains($0.handle.lowercased()) && !recent.contains($0.handle.lowercased()) }
        switch s.criteria {
        case .nonFollowbacks:
            return pool.filter { !$0.back }.map { XUnfollow.Account(handle: $0.handle) }
        case .random:
            let eligible = pool.filter { s.includeMutuals || !$0.back }
            return Array(eligible.shuffled(using: &rng).prefix(s.randomCount)).map { XUnfollow.Account(handle: $0.handle) }
        }
    }

    // MARK: Where the plan stands

    public enum Status: String, Sendable {
        case notStarted = "Not started", running = "Running", paused = "Paused", held = "Held", complete = "Complete"
    }

    /// `on` is the routine's own switch. A finished list reads Complete whether or not the switch is on.
    public static func status(_ s: XUnfollow.State, on: Bool, keep: Set<String>) -> Status {
        guard s.snapshotAt != nil else { return .notStarted }
        if s.hold != nil { return .held }
        if XUnfollow.remaining(s, keep: keep).isEmpty { return .complete }
        return on ? .running : .paused
    }

    public struct Progress: Equatable, Sendable { public var done: Int, skipped: Int, left: Int
        public var total: Int { done + skipped + left }
        public var fraction: Double { total == 0 ? 0 : Double(done + skipped) / Double(total) }
    }

    public static func progress(_ s: XUnfollow.State, keep: Set<String>) -> Progress {
        Progress(done: s.done.count, skipped: s.skipped.count, left: XUnfollow.remaining(s, keep: keep).count)
    }

    /// Stamps (or clears) the Complete date as the list runs out. Returns true when it changed.
    @discardableResult
    public static func updateCompletion(_ s: inout XUnfollow.State, keep: Set<String>, now: Date) -> Bool {
        let finished = s.snapshotAt != nil && XUnfollow.remaining(s, keep: keep).isEmpty
        if finished, s.completedAt == nil { s.completedAt = now; return true }
        if !finished, s.completedAt != nil { s.completedAt = nil; return true }
        return false
    }

    /// The next accounts the job will open, in order.
    public static func nextUp(_ s: XUnfollow.State, keep: Set<String>, count: Int) -> [XUnfollow.Account] {
        Array(XUnfollow.remaining(s, keep: keep).prefix(max(count, 0)))
    }

    /// A new plan: a fresh list replaces the old one; who was already done or skipped is remembered.
    public static func startPlan(_ s: inout XUnfollow.State, list: [XUnfollow.Account], criteria: Criteria, source: String, now: Date) {
        s.snapshot = list
        s.snapshotAt = now
        s.snapshotSource = source
        s.criteria = criteria.rawValue
        s.completedAt = nil
        s.hold = nil
        s.failures = [:]
        s.failStreak = []
    }

    // MARK: Bringing earlier progress in

    /// A technical failure is not an answer about the account: it is tried again, not remembered as skipped.
    static func isTechnicalFailure(_ note: String) -> Bool {
        let n = note.lowercased()
        return n.contains("failed") && ["osa failed", "tab", "profile did not load", "timeout", "launch failed", "error"].contains { n.contains($0) }
    }

    /// Takes the done and skipped accounts of an earlier run (the hub script's state file, a bot's file, or a plain list
    /// of handles) so nothing repeats. Matched by handle. Returns how many were added.
    @discardableResult
    public static func importProgress(_ any: Any, into s: inout XUnfollow.State, now: Date = .now) -> (done: Int, skipped: Int) {
        var root = any as? [String: Any]
        if let nested = root?["safari_daily"] as? [String: Any] { root = nested }
        let doneRaw = (root?["done"] as? [Any]) ?? (any as? [Any]) ?? []
        let skippedRaw = (root?["skipped"] as? [Any]) ?? []
        let have = s.handled
        var added = (done: 0, skipped: 0)
        let fmt = DateFormatter(); fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func record(_ e: Any, note fallback: String) -> XUnfollow.Record? {
            let handle = (e as? String) ?? ((e as? [String: Any])?["handle"] as? String)
            guard let h = handle.flatMap(XNative.validHandle) else { return nil }
            let o = e as? [String: Any]
            let at = (o?["at"] as? String).flatMap { fmt.date(from: String($0.prefix(19))) } ?? now
            return XUnfollow.Record(handle: h, key: XUnfollow.Account(handle: h).key, at: at, note: (o?["note"] as? String) ?? fallback)
        }
        var keys = have
        for e in doneRaw {
            guard let r = record(e, note: "imported"), keys.insert(r.key).inserted else { continue }
            s.done.append(r); added.done += 1
        }
        for e in skippedRaw {
            let note = ((e as? [String: Any])?["note"] as? String) ?? ""
            let reason = ((e as? [String: Any])?["reason"] as? String) ?? ""
            guard !isTechnicalFailure(note + " " + reason), let r = record(e, note: "imported"), keys.insert(r.key).inserted else { continue }
            s.skipped.append(r); added.skipped += 1
        }
        return added
    }
}
