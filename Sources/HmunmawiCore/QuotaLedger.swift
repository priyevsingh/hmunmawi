import Foundation

/// What a web service says about its own request limit, read from the headers of every answer an add-on gets.
/// Nothing is guessed: a service that reports no limit is shown only by how many requests Hmunmawi made to it.
public struct QuotaReading: Sendable, Equatable {
    public var host: String
    public var limit: Int?
    public var remaining: Int?
    public var window: String?          // "hour", "15 minutes" ... as the service names it, when it does
    public var resetsAt: Date?
    public var callsLastHour: Int
    public var lastTooMany: Date?       // last HTTP 429
    public var seen: Date
    /// A plain line when the number could not be read (for example a key without the needed permission).
    public var note: String? = nil
    public var usedPercent: Double? {
        guard let limit, let remaining, limit > 0 else { return nil }
        return min(100, max(0, Double(limit - remaining) / Double(limit) * 100))
    }
}

public enum QuotaHeaders {
    public struct Parsed: Equatable { public var limit: Int?, remaining: Int?, window: String?, resetsAt: Date? }

    /// Reads the limit headers in the forms in common use. `headers` has lowercase names.
    /// - Apple (App Store Connect): a value like `user-hour-lim:3500;user-hour-rem:500;` (any header name).
    /// - `x-rate-limit-*` and `x-ratelimit-*` (reset = a time in seconds since 1970), `ratelimit-*` (reset = seconds from now).
    public static func parse(_ headers: [String: String], now: Date = .now) -> Parsed? {
        for value in headers.values {
            guard value.contains("-lim:"), value.contains("-rem:") else { continue }
            var limit: Int?, remaining: Int?, window: String?
            for part in value.split(separator: ";") {
                let kv = part.split(separator: ":", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                guard kv.count == 2, let n = Int(kv[1]) else { continue }
                if kv[0].hasSuffix("-lim") { limit = n; window = kv[0].split(separator: "-").dropFirst().first.map(String.init) }
                else if kv[0].hasSuffix("-rem") { remaining = n }
            }
            if limit != nil || remaining != nil { return Parsed(limit: limit, remaining: remaining, window: window, resetsAt: nil) }
        }
        for prefix in ["x-rate-limit-", "x-ratelimit-", "ratelimit-"] {
            let limit = headers[prefix + "limit"].flatMap { Int($0.split(separator: ",").first.map(String.init) ?? "") }
            let remaining = headers[prefix + "remaining"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard limit != nil || remaining != nil else { continue }
            var reset: Date?
            if let r = headers[prefix + "reset"].flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), r >= 0 {
                reset = r > 1_000_000_000 ? Date(timeIntervalSince1970: r) : now.addingTimeInterval(r)
            }
            return Parsed(limit: limit, remaining: remaining, window: nil, resetsAt: reset)
        }
        return nil
    }

    /// When a 429's Retry-After says to try again: seconds or an HTTP date.
    public static func retryAfter(_ value: String?, now: Date = .now) -> Date? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let s = Double(v), s >= 0, s < 86_400 * 7 { return now.addingTimeInterval(s) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: v)
    }
}

/// The running record, in memory: the newest limit each host reported, and how many requests went to each in the
/// last hour. Safe to call from any thread.
public final class QuotaLedger: @unchecked Sendable {
    public static let shared: QuotaLedger = {
        let ledger = QuotaLedger()
        ledger.persistURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "Hmunmawi/quota-ledger.json")
        ledger.sharedBudgetURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "Hmunmawi/\(AscSharedBudget.fileName)")
        return ledger
    }()
    private let lock = NSLock()
    private var latest: [String: QuotaReading] = [:]
    private var calls: [String: [Date]] = [:]

    public init() {}

    /// The App Store Connect budget file shared with the hub (asc_budget.py). Nil in tests unless set.
    public var sharedBudgetURL: URL?

    /// Tests leave this nil so a throwaway ledger never writes to the real Application Support folder.
    private var persistURL: URL?
    private var lastPersist = Date.distantPast

    private struct Saved: Codable {
        var host: String
        var limit: Int?
        var remaining: Int?
        var window: String?
        var resetsAt: Date?
        var lastTooMany: Date?
        var seen: Date
    }

    public func load(from url: URL? = nil, now: Date = .now) {
        let url = url ?? persistURL
        guard let url, let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([Saved].self, from: data) else { return }
        lock.withLock {
            for s in rows {
                var r = latest[s.host] ?? QuotaReading(host: s.host, limit: nil, remaining: nil, window: nil, resetsAt: nil, callsLastHour: 0, lastTooMany: nil, seen: s.seen)
                r.limit = s.limit ?? r.limit
                r.remaining = s.remaining ?? r.remaining
                r.window = s.window ?? r.window
                r.resetsAt = s.resetsAt ?? r.resetsAt
                r.lastTooMany = s.lastTooMany ?? r.lastTooMany
                r.seen = s.seen
                latest[s.host] = r
            }
        }
    }

    public func persist(to url: URL? = nil, now: Date = .now, force: Bool = false) {
        let url = url ?? persistURL
        guard let url else { return }
        if !force, now.timeIntervalSince(lastPersist) < 5 { return }
        let rows: [Saved] = lock.withLock {
            latest.values.map { r in
                Saved(host: r.host, limit: r.limit, remaining: r.remaining, window: r.window, resetsAt: r.resetsAt, lastTooMany: r.lastTooMany, seen: r.seen)
            }
        }
        lastPersist = now
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(rows) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Seconds to wait before the next App Store Connect check when the remaining budget is tight or a 429 just arrived.
    public func tightness(host: String = "api.appstoreconnect.apple.com", now: Date = .now) -> TimeInterval? {
        if host.lowercased() == AscSharedBudget.host, let url = sharedBudgetURL,
           let until = AscSharedBudget.pausedUntil(at: url, now: now) {
            return max(60, until.timeIntervalSince(now))
        }
        let r = lock.withLock { latest[host.lowercased()] }
        if let t = r?.lastTooMany, now.timeIntervalSince(t) < 900 { return 900 }
        if let rem = r?.remaining, let lim = r?.limit, lim > 0, rem < max(50, lim / 10) { return 900 }
        return nil
    }

    public func note(host rawHost: String?, status: Int, headers: [AnyHashable: Any], now: Date = .now) {
        guard let host = rawHost?.lowercased(), !host.isEmpty else { return }
        var lower: [String: String] = [:]
        for (k, v) in headers { if let k = k as? String, let v = v as? String { lower[k.lowercased()] = v } }
        let parsed = QuotaHeaders.parse(lower, now: now)
        lock.withLock {
            var times = (calls[host] ?? []).filter { now.timeIntervalSince($0) < 3600 }
            times.append(now); calls[host] = times
            var r = latest[host] ?? QuotaReading(host: host, limit: nil, remaining: nil, window: nil, resetsAt: nil, callsLastHour: 0, lastTooMany: nil, seen: now)
            if let p = parsed {
                r.limit = p.limit ?? r.limit
                r.remaining = p.remaining
                r.window = p.window ?? r.window
                if let reset = p.resetsAt {
                    r.resetsAt = reset
                } else if let existing = r.resetsAt, existing <= now {
                    r.resetsAt = nil
                }
            }
            if status == 429 {
                r.lastTooMany = now
                if let again = QuotaHeaders.retryAfter(lower["retry-after"], now: now) { r.resetsAt = again }
            }
            r.callsLastHour = times.count; r.seen = now
            latest[host] = r
        }
        if host == AscSharedBudget.host, let url = sharedBudgetURL {
            AscSharedBudget.record(at: url, limit: parsed?.limit, remaining: parsed?.remaining, status: status,
                                   retryAfter: lower["retry-after"], now: now)
        }
        persist(now: now)
    }

    /// A reading a connection works out itself (no response headers), such as Cloudflare Workers requests today.
    /// `used` nil with a `note` records "can't read" in plain words, never a made-up zero.
    public func set(host rawHost: String, used: Int?, limit: Int?, window: String?, resetsAt: Date?, note: String?, seen: Date = .now) {
        let host = rawHost.lowercased()
        guard !host.isEmpty else { return }
        lock.withLock {
            var r = latest[host] ?? QuotaReading(host: host, limit: nil, remaining: nil, window: nil, resetsAt: nil, callsLastHour: 0, lastTooMany: nil, seen: seen)
            r.limit = limit; r.window = window; r.resetsAt = resetsAt; r.note = note; r.seen = seen
            r.remaining = (used != nil && limit != nil) ? max(0, limit! - used!) : nil
            latest[host] = r
        }
    }

    /// Hosts with a reported limit, or that said "too many" in the last day, newest first. Others are left out: a
    /// count of requests alone isn't a quota.
    public func readings(now: Date = .now) -> [QuotaReading] {
        lock.withLock {
            latest.values.compactMap { r -> QuotaReading? in
                var r = r
                if let existing = r.resetsAt, existing <= now, r.seen > existing {
                    r.resetsAt = nil
                }
                r.callsLastHour = (calls[r.host] ?? []).filter { now.timeIntervalSince($0) < 3600 }.count
                let recent429 = r.lastTooMany.map { now.timeIntervalSince($0) < 86_400 } ?? false
                return r.limit != nil || r.remaining != nil || r.note != nil || recent429 ? r : nil
            }.sorted { $0.seen > $1.seen }
        }
    }

    public func reset() { lock.withLock { latest = [:]; calls = [:] } }
}


public extension QuotaReading {
    /// The ledger key of the Cloudflare add-on's daily Workers requests reading.
    static let cloudflareWorkersHost = "workers.cloudflare.com"

    /// A friendly name for well-known hosts, else the host itself.
    var service: String {
        switch host {
        case "api.appstoreconnect.apple.com": "App Store Connect API"
        case "api.x.com", "api.twitter.com": "X API"
        case "api.github.com": "GitHub API"
        case QuotaReading.cloudflareWorkersHost: "Cloudflare Workers"
        default: host
        }
    }

    /// "3,400 of 3,500 requests left this hour" (or just how many requests went out, when no limit is reported).
    func detail(now: Date = .now) -> String {
        if let limit, let remaining {
            return "\(remaining.formatted()) of \(limit.formatted()) requests left" + (window.map { $0 == "day" ? " today" : " this \($0)" } ?? "")
        }
        if let remaining { return "\(remaining.formatted()) requests left" }
        if note != nil { return "not read yet" }
        return "\(callsLastHour) request\(callsLastHour == 1 ? "" : "s") in the last hour"
    }

    /// Plain words when the service recently said "too many requests".
    func trouble(now: Date = .now) -> String? {
        if let note { return note }
        guard let t = lastTooMany, now.timeIntervalSince(t) < 3600 else { return nil }
        let minutes = max(1, Int(now.timeIntervalSince(t) / 60))
        return "Said \u{201C}too many requests\u{201D} \(minutes) minute\(minutes == 1 ? "" : "s") ago. It slows down on its own."
    }
}


/// One small file the hub (asc_budget.py) and Hmunmawi both read and write, so a pause either takes stops both
/// (3 Dec 2026: the hub spent Apple's 3,500 requests an hour and Hmunmawi's checks hit 429 too). Same rules on both
/// sides: a 429 pauses until Retry-After (else an hour); fewer than max(50, limit/10) left pauses for an hour.
public enum AscSharedBudget {
    public static let host = "api.appstoreconnect.apple.com"
    public static let fileName = "asc-budget.json"
    public static let pauseSeconds: TimeInterval = 3600

    public static func lowMark(_ limit: Int) -> Int { max(50, limit / 10) }

    private static func read(_ url: URL) -> [String: Any] {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }

    private static func date(_ any: Any?) -> Date? { (any as? String).flatMap { ISO8601DateFormatter().date(from: $0) } }

    public static func pausedUntil(at url: URL, now: Date = .now) -> Date? {
        guard let until = date(read(url)["paused_until"]), until > now else { return nil }
        return until
    }

    /// Records one answer. Returns the pause end when this answer starts or extends a pause.
    @discardableResult
    public static func record(at url: URL, limit: Int?, remaining: Int?, status: Int, retryAfter: String?, now: Date = .now) -> Date? {
        var pause: Date?
        var reason: String?
        if status == 429 {
            pause = QuotaHeaders.retryAfter(retryAfter, now: now) ?? now.addingTimeInterval(pauseSeconds)
            reason = "Apple answered 429 (hourly request limit reached)"
        } else if let limit, let remaining, limit > 0, remaining < lowMark(limit) {
            pause = now.addingTimeInterval(pauseSeconds)
            reason = "only \(remaining) of \(limit) requests left this hour"
        }
        var state = read(url)
        let existing = date(state["paused_until"])
        // Plain readings at most every 30 seconds; a pause is written at once.
        if pause == nil, existing == nil, state["writer"] as? String == "hmunmawi",
           let seen = date(state["seen"]), now.timeIntervalSince(seen) < 30, now >= seen { return nil }
        let iso = ISO8601DateFormatter()
        if let limit { state["limit"] = limit }
        if let remaining { state["remaining"] = remaining }
        state["seen"] = iso.string(from: now)
        state["writer"] = "hmunmawi"
        if let pause, existing.map({ $0 < pause }) ?? true {
            state["paused_until"] = iso.string(from: pause)
            state["reason"] = reason
        } else if pause == nil, let existing, existing <= now {
            state.removeValue(forKey: "paused_until"); state.removeValue(forKey: "reason")
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .prettyPrinted]) {
            try? data.write(to: url, options: .atomic)
        }
        guard let pause else { return nil }
        return max(pause, existing ?? pause)
    }
}
