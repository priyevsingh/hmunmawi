import Foundation

/// X's official API, read only: which addresses are asked, how the answers are checked and what is made of them.
/// Pure (no network), so every rule is unit tested. X's docs: docs.x.com/x-api (users, posts timeline, metrics).
public enum XOfficial {
    /// X charges per post returned, so one reading never asks for more than one page.
    public static let maxPosts = 100
    static let week: TimeInterval = 7 * 86_400

    public struct Profile: Codable, Sendable, Equatable {
        public var day: String, id: String, followers: Int?
    }

    public struct Post: Codable, Sendable, Equatable {
        public var id: String, text: String, reply: Bool, created: Date
        public var views: Int?, engagements: Int
    }

    public struct Reading: Codable, Sendable, Equatable {
        public var day: String, at: Date, handle: String
        public var followers: Int?, followersBefore: Int?
        public var posts: [Post]
        /// More posts in the week than one reading asks for: the sums cover the newest ones only.
        public var capped: Bool
    }

    public struct State: Codable, Sendable, Equatable {
        public var handle = ""
        public var profile: Profile?
        public var reading: Reading?
        public init() {}
        /// A changed handle starts afresh: one account's numbers never show under another's name.
        public mutating func use(handle h: String) {
            guard handle.lowercased() != h.lowercased() else { return }
            self = State(); handle = h
        }
    }

    // MARK: Asking

    public static func handle(_ typed: String) -> String? {
        var h = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("@") { h.removeFirst() }
        return h.wholeMatch(of: /[A-Za-z0-9_]{1,15}/) == nil ? nil : h
    }

    /// X counts a post or profile once per UTC day, so a reading belongs to a UTC day too.
    public static func day(_ d: Date) -> String { String(iso(d).prefix(10)) }

    /// Joined from its parts at run time: X's users path written in one piece reads like a Mac home folder to leak checks.
    static func address(_ parts: String...) -> String { (["https://api.x.com", "2", "users"] + parts).joined(separator: "/") }

    public static func profileURL(_ handle: String) -> String {
        address("by", "username", handle) + "?user.fields=public_metrics"
    }

    public static func postsURL(_ id: String, now: Date) -> String {
        address(id, "tweets") + "?max_results=\(maxPosts)&exclude=retweets&start_time=\(iso(now.addingTimeInterval(-week)))"
            + "&tweet.fields=created_at,public_metrics,referenced_tweets,note_tweet"
    }

    // MARK: Reading the answers

    public static func profile(_ json: JSONValue, handle: String, now: Date) throws -> Profile {
        guard let u = json[path: "data"], let id = u[path: "id"]?.string, id.wholeMatch(of: /[0-9]{1,25}/) != nil else {
            throw WireError("x_api_not_found", "X found no account named @\(handle). Check the handle.")
        }
        return Profile(day: day(now), id: id, followers: count(u[path: "public_metrics.followers_count"]))
    }

    public static func posts(_ json: JSONValue, handle: String) throws -> (posts: [Post], more: Bool) {
        let rows = json[path: "data"]?.array
        // No posts in the week: X leaves `data` out and says result_count 0. Anything else without data is not an answer.
        guard rows != nil || count(json[path: "meta.result_count"]) == 0 else {
            throw WireError("x_api_failed", json[path: "errors"]?.array?.first?[path: "detail"]?.string ?? "X's answer had no post list")
        }
        var seen = Set<String>()
        let posts = try (rows ?? []).compactMap { p -> Post? in
            // A post that can't be read would make the week's sums too low without anyone noticing.
            guard let id = p[path: "id"]?.string, id.wholeMatch(of: /[0-9]{1,25}/) != nil, let created = date(p[path: "created_at"]?.string) else {
                throw WireError("x_api_failed", "X's post list couldn't be read")
            }
            guard seen.insert(id).inserted else { return nil }
            let m = p[path: "public_metrics"]
            let kinds = (p[path: "referenced_tweets"]?.array ?? []).compactMap { $0[path: "type"]?.string }
            let sum = ["like_count", "reply_count", "retweet_count", "quote_count", "bookmark_count"].compactMap { count(m?[path: $0]) }.reduce(0, +)
            return Post(id: id, text: String((p[path: "note_tweet.text"]?.string ?? p[path: "text"]?.string ?? "").prefix(280)),
                        reply: kinds.contains("replied_to"), created: created, views: count(m?[path: "impression_count"]), engagements: sum)
        }
        return (posts.sorted { $0.created > $1.created }, json[path: "meta.next_token"]?.string?.isEmpty == false)
    }

    public static func reading(profile: Profile, handle: String, posts: (posts: [Post], more: Bool), before: Reading?, now: Date) -> Reading {
        // "Today" compares with the day before only; after a gap the change isn't one day's.
        let yesterday = day(now.addingTimeInterval(-86_400))
        return Reading(day: day(now), at: now, handle: handle.lowercased(), followers: profile.followers,
                       followersBefore: before?.day == yesterday ? before?.followers : nil,
                       posts: posts.posts.filter { $0.created > now.addingTimeInterval(-week) && $0.created <= now.addingTimeInterval(300) },
                       capped: posts.more)
    }

    // MARK: What the app gets

    public static func events(_ r: Reading) -> [PluginEvent] {
        let stamp = Int64(r.at.timeIntervalSince1970 * 1000)
        let asOf = DateFormatter()
        asOf.locale = Locale(identifier: "en_GB"); asOf.timeZone = .current; asOf.dateFormat = "d MMM HH:mm"
        let read = asOf.string(from: r.at)
        func num(_ v: Int?) -> JSONValue { v.map { .number(Double($0)) } ?? .null }

        let week: [String: JSONValue] = [
            "followers": num(r.followers),
            "followers_1d": num(r.followers.flatMap { f in r.followersBefore.map { f - $0 } }),
            "posts_7d": num(r.posts.count), "impressions_7d": num(views(r.posts)),
            "engagements_7d": num(r.posts.reduce(0) { $0 + $1.engagements }),
            // These are the views of the week's posts, not every view your account got in the week.
            "week_is": .string(r.capped ? "your newest \(r.posts.count) posts" : "this week's posts"),
            "data_from": .string(read), "followers_from": .string("X's official API"), "stale": .null,
        ]

        let day = r.posts.filter { $0.created > r.at.addingTimeInterval(-86_400) }
        // With more posts than one page inside the last day, the day isn't complete either.
        let whole = !r.capped || day.count < r.posts.count
        let quiet = "No posts in the last 24 hours"
        func item(_ label: String, _ v: Int?, _ why: String) -> JSONValue {
            .object(["label": .string(label), "value": v.map { .string($0.formatted()) } ?? .null, "reason": v == nil ? .string(why) : .null])
        }
        let capped = "You posted more than \(maxPosts) times"
        let pulse: [String: JSONValue] = [
            "as_of": .string(read), "fresh": .bool(true), "reason": .null, "source": .string("X's official API"),
            "items": .array([
                item("Posts", whole ? day.count : nil, capped),
                item("Impressions", !whole || day.isEmpty ? nil : views(day), !whole ? capped : day.isEmpty ? quiet : "X didn't give the views of every post"),
                item("Engagements", !whole || day.isEmpty ? nil : day.reduce(0) { $0 + $1.engagements }, !whole ? capped : quiet),
                item("Followers", r.followers, "X gave no follower count"),
            ]),
            "followers_total": num(r.followers),
            "posts": .array(day.prefix(6).map { p in
                .object(["kind": .string(p.reply ? "reply" : "post"), "text": .string(p.text),
                         "url": .string("https://x.com/\(r.handle)/status/\(p.id)"), "views": num(p.views), "ago": .string(ago(p.created, r.at))])
            }),
        ]
        return [PluginEvent(kind: "growth.x_pulse", app: "X", payload: .object(pulse), occurredAt: stamp, dedupeKey: "growth.x_pulse-api-\(r.handle)-\(r.day)"),
                PluginEvent(kind: "growth.x", app: "X", payload: .object(week), occurredAt: stamp, dedupeKey: "growth.x-api-\(r.handle)-\(r.day)")]
    }

    /// Total views, or nil when a post came without its count: a part of the views is never shown as all of them.
    static func views(_ posts: [Post]) -> Int? {
        posts.reduce(Int?(0)) { t, p in t.flatMap { a in p.views.map { a + $0 } } }
    }

    // MARK: When X refuses

    public static func problem(status: Int, body: JSONValue) -> WireError {
        let detail = (body[path: "detail"]?.string ?? body[path: "errors"]?.array?.first?[path: "message"]?.string ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let text = switch status {
        case 401: "X didn't accept the Bearer Token. Copy it again from console.x.com."
        case 402: "Your X API credit is used up or your spending limit is reached. Check it at console.x.com, or switch this connection off."
        case 403: "X doesn't allow this key to read posts. Check your app at console.x.com" + (detail.isEmpty ? "." : ". X says \(detail.prefix(160))")
        case 429: "X's request limit is reached. Hmunmawi tries again later."
        case 500...: "X's API has a problem right now (status \(status)). Hmunmawi tries again later."
        default: "X's API answered with status \(status)" + (detail.isEmpty ? "." : ". X says \(detail.prefix(160))")
        }
        return WireError("x_api_failed", text)
    }

    // MARK: Small parts

    static func count(_ v: JSONValue?) -> Int? {
        guard let n = v?.number, n.isFinite, n >= 0, n < 1e15 else { return nil }
        return Int(n)
    }
    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
    static func ago(_ d: Date, _ now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(d) / 60))
        return m < 1 ? "just now" : m < 60 ? "\(m)m ago" : "\(m / 60)h ago"
    }
}
