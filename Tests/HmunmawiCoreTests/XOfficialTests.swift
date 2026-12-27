import Foundation
import Testing
@testable import HmunmawiCore
@testable import HmunmawiPluginKit

@Suite struct XOfficialTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-27T06:00:00Z")!
    private func json(_ s: String) throws -> JSONValue { try JSONValue.parse(s) }
    private func post(_ id: Int, _ at: String, views: String = #""impression_count":100,"#, reply: Bool = false) -> String {
        #"{"id":"\#(id)","text":"post \#(id)","created_at":"\#(at)","public_metrics":{\#(views)"like_count":2,"reply_count":1,"retweet_count":0,"quote_count":0,"bookmark_count":1}\#(reply ? #","referenced_tweets":[{"type":"replied_to","id":"9"}]"# : "")}"#
    }
    private func read(_ rows: [String], meta: String = #"{"result_count":1}"#, before: XOfficial.Reading? = nil) throws -> XOfficial.Reading {
        let posts = try XOfficial.posts(json(#"{"data":[\#(rows.joined(separator: ","))],"meta":\#(meta)}"#), handle: "example_dev")
        return XOfficial.reading(profile: .init(day: "2026-12-27", id: "42", followers: 180), handle: "Example_Dev", posts: posts, before: before, now: now)
    }
    private func payload(_ r: XOfficial.Reading, _ kind: String) throws -> JSONValue { try #require(XOfficial.events(r).first { $0.kind == kind }?.payload) }
    private func item(_ p: JSONValue, _ label: String) -> JSONValue? { p[path: "items"]?.array?.first { $0[path: "label"]?.string == label } }

    @Test func numbersComeFromTheRightPosts() throws {
        let r = try read([post(1, "2026-12-27T05:00:00.000Z", reply: true), post(2, "2026-12-24T05:00:00.000Z"), post(3, "2026-12-01T05:00:00.000Z")])
        let week = try payload(r, "growth.x"), day = try payload(r, "growth.x_pulse")
        #expect(week[path: "followers"] == .number(180))
        #expect(week[path: "posts_7d"] == .number(2))          // the 1 December post is outside the week
        #expect(week[path: "impressions_7d"] == .number(200))
        #expect(week[path: "engagements_7d"] == .number(8))
        #expect(week[path: "week_is"] == .string("this week's posts"))
        #expect(item(day, "Posts")?[path: "value"] == .string("1"))
        #expect(item(day, "Impressions")?[path: "value"] == .string("100"))
        #expect(day[path: "posts"]?.array?.first?[path: "kind"] == .string("reply"))
        #expect(day[path: "posts"]?.array?.first?[path: "url"] == .string("https://x.com/example_dev/status/1"))
    }

    @Test func missingNumbersAreNeverZero() throws {
        // One post without a view count: the sum would be too low, so there is none.
        let part = try read([post(1, "2026-12-27T05:00:00.000Z"), post(2, "2026-12-27T04:00:00.000Z", views: "")])
        #expect(try payload(part, "growth.x")[path: "impressions_7d"] == .null)
        #expect(item(try payload(part, "growth.x_pulse"), "Impressions")?[path: "value"] == .null)
        // No posts in 24 hours: no "0 impressions", with the reason.
        let quiet = try payload(try read([post(2, "2026-12-24T05:00:00.000Z")]), "growth.x_pulse")
        #expect(item(quiet, "Posts")?[path: "value"] == .string("0"))
        #expect(item(quiet, "Impressions")?[path: "value"] == .null)
        #expect(item(quiet, "Impressions")?[path: "reason"] == .string("No posts in the last 24 hours"))
    }

    @Test func aFullPageSaysItIsNotTheWholeWeek() throws {
        let r = try read([post(1, "2026-12-27T05:00:00.000Z"), post(2, "2026-12-26T01:00:00.000Z")], meta: #"{"result_count":2,"next_token":"abc"}"#)
        #expect(try payload(r, "growth.x")[path: "week_is"] == .string("your newest 2 posts"))
        #expect(item(try payload(r, "growth.x_pulse"), "Posts")?[path: "value"] == .string("1"))
        // Every post of the page is from today: the day isn't complete either.
        let busy = try read([post(1, "2026-12-27T05:00:00.000Z")], meta: #"{"result_count":1,"next_token":"abc"}"#)
        #expect(item(try payload(busy, "growth.x_pulse"), "Posts")?[path: "value"] == .null)
    }

    @Test func badAnswersFailInsteadOfCountingLess() throws {
        #expect(throws: WireError.self) { try XOfficial.posts(json(#"{"data":[{"id":"1","text":"no date"}]}"#), handle: "a") }
        #expect(throws: WireError.self) { try XOfficial.posts(json("{}"), handle: "a") }
        #expect(throws: WireError.self) { try XOfficial.profile(json(#"{"errors":[{"detail":"Could not find user"}]}"#), handle: "a", now: now) }
        #expect(try XOfficial.posts(json(#"{"meta":{"result_count":0}}"#), handle: "a").posts.isEmpty)
    }

    @Test func followerChangeOnlyFromTheDayBefore() throws {
        var old = try read([])
        old.day = "2026-12-26"; old.followers = 177
        #expect(try payload(try read([], before: old), "growth.x")[path: "followers_1d"] == .number(3))
        old.day = "2026-12-20"
        #expect(try payload(try read([], before: old), "growth.x")[path: "followers_1d"] == .null)
    }

    @Test func handlesAndAddresses() {
        #expect(XOfficial.handle(" @example_dev ") == "example_dev")
        #expect(XOfficial.handle("a/../b") == nil)
        #expect(XOfficial.handle("") == nil)
        let url = XOfficial.postsURL("42", now: now)
        #expect(XOfficial.address() == "https://api.x.com/2/users" && XOfficial.profileURL("abc") == XOfficial.address() + "/by/username/abc?user.fields=public_metrics"
            && url.hasPrefix("\(XOfficial.address())/42/tweets?max_results=100&exclude=retweets&start_time=2026-12-20T06:00:00Z"))
        var s = XOfficial.State(); s.use(handle: "One"); s.profile = .init(day: "d", id: "1", followers: 1)
        s.use(handle: "one"); #expect(s.profile != nil)
        s.use(handle: "two"); #expect(s.profile == nil)
    }

    @Test func refusalsSayWhatToDo() {
        #expect(XOfficial.problem(status: 402, body: .null).message.contains("credit"))
        #expect(XOfficial.problem(status: 401, body: .null).message.contains("Bearer Token"))
        #expect(XOfficial.problem(status: 503, body: .null).message.contains("503"))
    }

    @Test func theConnectionTalksOnlyToXWithTheKeysOwnField() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let m = try JSONDecoder().decode(PluginManifest.self, from: Data(contentsOf: root.appending(path: "AddOns/x-api/manifest.json")))
        try m.validate()
        #expect(m.permissions.hosts == ["api.x.com"])
        #expect(m.permissions.secrets == ["bearerToken"])
        #expect(m.permissions.mac.isEmpty && m.actions.isEmpty)
        #expect(Set(m.emits) == ["growth.x", "growth.x_pulse"])
    }
}

@Suite struct XSourceChoiceTests {
    private let hour: Millis = 3_600_000
    private let now: Millis = 1_800_000_000_000
    private func e(_ id: Int64, _ source: String, _ kind: String, _ at: Millis) -> StoredEvent {
        StoredEvent(id: id, source: source, kind: kind, app: "X", payload: .object(["fresh": .bool(true), "data_from": .string("27 Dec 05:30")]), occurredAt: at)
    }

    @Test func onlyOneSourceIsShown() {
        let all = [e(1, "x-api", "growth.x", now - 5 * hour), e(2, "x", "growth.x", now), e(3, "x", "growth.x_glance", now),
                   e(4, "scriptfeed", "growth.x", now), e(5, "youtube", "growth.youtube", now)]
        #expect(XSourceChoice.apply(all, connected: true, now: now).map(\.id) == [1, 5])
        #expect(XSourceChoice.apply(all, connected: false, now: now).map(\.id) == [2, 3, 4, 5])
    }

    @Test func theFileStaysUntilTheApiHasRead() {
        let file = [e(2, "x", "growth.x", now)]
        #expect(XSourceChoice.apply(file, connected: true, now: now) == file)
    }

    @Test func anOldReadingSaysSo() throws {
        let old = [e(1, "x-api", "growth.x", now - 40 * hour), e(2, "x-api", "growth.x_pulse", now - 40 * hour)]
        let r = XSourceChoice.apply(old, connected: true, now: now)
        #expect(r[0].payload[path: "stale"]?.string?.contains("27 Dec 05:30") == true)
        #expect(r[1].payload[path: "fresh"] == .bool(false))
    }

    @Test func onlyTheNewestPostTextsAreKept() async throws {
        let store = try Store(path: ":memory:")
        for d in 1...3 {
            _ = try await store.ingest(Event(source: "x-api", kind: "growth.x_pulse", app: "X", payload: .object(["d": .number(Double(d))]), occurredAt: Millis(d), dedupeKey: "p\(d)"), rules: [])
            _ = try await store.ingest(Event(source: "x-api", kind: "growth.x", app: "X", payload: .object(["d": .number(Double(d))]), occurredAt: Millis(d), dedupeKey: "g\(d)"), rules: [])
        }
        #expect(try await store.events(kind: "growth.x_pulse", since: 0).count == 1)
        #expect(try await store.events(kind: "growth.x", since: 0).count == 3)
    }
}
