import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct XNativeTests {
    // The shape X's page store returns (from a real read, made-up account and numbers).
    static let answer = """
    {"followers":120,"following":300,"tweets":[
     {"id":"111","created_at":"2026-11-14T14:04:00.000Z","text":"Shipped 1.0 today","reply":false,"views":"900","likes":12,"replies":2,"reposts":1,"quotes":0,"bookmarks":3},
     {"id":"222","created_at":"Fri Nov 13 10:00:00 +0000 2026","text":"@someone nice","reply":true,"views":40,"likes":1,"replies":0,"reposts":0,"quotes":0,"bookmarks":0},
     {"id":"333","created_at":"2026-10-01T10:00:00.000Z","text":"old","reply":false,"views":5,"likes":0,"replies":0,"reposts":0,"quotes":0,"bookmarks":0}]}
    """

    @Test func handles() {
        #expect(XNative.validHandle("@example_1") == "example_1")
        #expect(XNative.validHandle("bad handle!") == nil && XNative.validHandle("waytoolonghandle123") == nil)
    }

    @Test func parsesBothDateFormatsAndCounts() throws {
        let r = try XNative.parse(Self.answer, handle: "example")
        #expect(r.followers == 120 && r.posts.count == 3)
        let first = try #require(r.posts.first { $0.url.hasSuffix("/111") })
        #expect(first.impressions == 900 && first.likes == 12 && first.type == "post")
        #expect(r.posts.first { $0.url.hasSuffix("/222") }?.type == "reply")
    }

    @Test func signedOutIsAReadableProblem() {
        #expect(throws: XNative.Problem.self) { try XNative.parse(#"{"error":"signed out or wrong account"}"#, handle: "example") }
        #expect(throws: XNative.Problem.self) { try XNative.parse("not json", handle: "example") }
    }

    @Test func fileKeepsSevenDaysAndFollowerChange() throws {
        let r = try XNative.parse(Self.answer, handle: "example")
        let now = try Date("2026-11-14T16:00:00Z", strategy: .iso8601)
        var history = ["2026-11-13": 115]
        let doc = XNative.file(handle: "example", read: r, now: now, today: "2026-11-14", history: &history)
        #expect((doc["posts"] as? [Any])?.count == 2)                 // the October post is older than 7 days
        #expect(doc["followers_delta_1d"] as? Int == 5 && history["2026-11-14"] == 120)
        let totals = try #require(doc["totals_7d"] as? [String: Int])
        #expect(totals["impressions"] == 940 && totals["likes"] == 13)
    }
}

@Suite struct XGlanceTests {
    /// Pinned article, a reply to someone, four originals this week (one far above the rest), invented numbers.
    static let answer = """
    {"followers":120,"following":300,"pinned":"900","tweets":[
     {"id":"900","created_at":"2026-10-20T09:00:00.000Z","text":"https://x.com/i/article/1","reply":false,"article":"The free machine instead of a growth budget","views":600,"likes":5,"replies":3,"reposts":0,"quotes":0,"bookmarks":0},
     {"id":"901","created_at":"2026-11-14T09:00:00.000Z","text":"Launch day notes","reply":false,"views":400,"likes":9,"replies":4,"reposts":1,"quotes":0,"bookmarks":0},
     {"id":"902","created_at":"2026-11-13T09:00:00.000Z","text":"a","reply":false,"views":20,"likes":0,"replies":0,"reposts":0,"quotes":0,"bookmarks":0},
     {"id":"903","created_at":"2026-11-12T09:00:00.000Z","text":"b","reply":false,"views":30,"likes":0,"replies":0,"reposts":0,"quotes":0,"bookmarks":0},
     {"id":"904","created_at":"2026-11-11T09:00:00.000Z","text":"c","reply":false,"views":10,"likes":0,"replies":0,"reposts":0,"quotes":0,"bookmarks":0},
     {"id":"905","created_at":"2026-11-14T10:00:00.000Z","text":"@friend agreed","reply":true,"reply_to":"friend","views":1200,"likes":2,"replies":0,"reposts":0,"quotes":0,"bookmarks":0},
     {"id":"906","created_at":"2026-11-14T11:00:00.000Z","text":"@other yes","reply":true,"reply_to":"bad handle!","views":50,"likes":0,"replies":0,"reposts":0,"quotes":0,"bookmarks":0}]}
    """
    static let now = try! Date("2026-11-14T16:00:00Z", strategy: .iso8601)

    @Test func pinnedArticleTakingOffAndTopReplies() throws {
        let r = try XNative.parse(Self.answer, handle: "example")
        #expect(r.pinned == "900")
        let g = XNative.glance(read: r, now: Self.now)
        let pinned = try #require(g["pinned"] as? [String: Any])
        #expect(pinned["kind"] as? String == "article" && pinned["title"] as? String == "The free machine instead of a growth budget")
        #expect((g["latest_article"] as? [String: Any])?["url"] as? String == "https://x.com/example/status/900")
        // Average of the 4 originals this week is 115; 400 is 3.5×, so it's taking off.
        #expect((g["taking_off"] as? [String: Any])?["url"] as? String == "https://x.com/example/status/901")
        let replies = try #require(g["top_replies"] as? [[String: Any]])
        #expect(replies.count == 2 && replies[0]["to"] as? String == "@friend" && replies[0]["views"] as? Int == 1200)
        #expect(replies[0]["title"] as? String == "@friend agreed")
        #expect(replies[1]["to"] as? String == "a reply")           // an odd handle from the page is never shown
        #expect(replies[1]["title"] as? String == "@other yes")
    }

    @Test func nothingTakingOffSaysWhy() throws {
        let flat = Self.answer.replacingOccurrences(of: #""views":400"#, with: #""views":25"#)
        let g = XNative.glance(read: try XNative.parse(flat, handle: "example"), now: Self.now)
        #expect(g["taking_off"] == nil && (g["taking_off_reason"] as? String)?.hasPrefix("Nothing yet") == true)
    }

    @Test func botWrittenGlanceIsChecked() {
        let raw: [String: Any] = [
            "pinned": ["title": "Mine", "url": "https://x.com/example/status/1", "views": 10],
            "latest_article": ["title": "Bad", "url": "https://evil.example.com/x"],
            "top_replies": [["to": "@friend", "title": "Helpful reply text", "url": "https://x.com/example/status/2", "views": 5],
                            ["to": "@x", "url": "javascript:alert(1)"]],
        ]
        let g = XFileNumbers.glance(raw)
        #expect(g[path: "pinned.url"]?.string == "https://x.com/example/status/1")
        #expect(g[path: "latest_article"] == .null)
        #expect(g[path: "top_replies"]?.array?.count == 1)
        #expect(g[path: "top_replies"]?.array?.first?[path: "title"]?.string == "Helpful reply text")
        #expect(XFileNumbers.glance(["latest_article": ["url": "nope"]]) == .null)
    }

    @Test func tracksAllPinnedItemsAndAllArticles() throws {
        let multi = """
        {"followers":120,"following":300,"pinned":"900","pinned_ids":["900","899"],"tweets":[
         {"id":"899","created_at":"2026-10-10T09:00:00.000Z","text":"https://x.com/i/article/0","reply":false,"article":"Older pinned article","views":300,"likes":4,"replies":1,"reposts":0,"quotes":0,"bookmarks":0},
         {"id":"900","created_at":"2026-10-20T09:00:00.000Z","text":"https://x.com/i/article/1","reply":false,"article":"Newest pinned article","views":600,"likes":5,"replies":3,"reposts":0,"quotes":0,"bookmarks":0},
         {"id":"901","created_at":"2026-11-14T09:00:00.000Z","text":"https://x.com/i/article/2","reply":false,"article":"Unpinned newer article","views":450,"likes":8,"replies":2,"reposts":1,"quotes":0,"bookmarks":0}]}
        """
        let r = try XNative.parse(multi, handle: "example")
        #expect(r.pinnedIDs == ["900", "899"])
        let g = XNative.glance(read: r, now: Self.now)
        let pinnedItems = try #require(g["pinned_items"] as? [[String: Any]])
        #expect(pinnedItems.count == 2)
        #expect(pinnedItems[0]["url"] as? String == "https://x.com/example/status/900")
        #expect(pinnedItems[1]["url"] as? String == "https://x.com/example/status/899")
        let articles = try #require(g["articles"] as? [[String: Any]])
        #expect(articles.count == 3)
        #expect(articles.map { $0["title"] as? String } == ["Unpinned newer article", "Newest pinned article", "Older pinned article"])
        #expect((g["latest_article"] as? [String: Any])?["title"] as? String == "Unpinned newer article")

        let validated = XFileNumbers.glance([
            "pinned_items": [
                ["title": "Pinned 1", "kind": "article", "url": "https://x.com/example/status/900", "views": 600],
                ["title": "Pinned 1 dup", "kind": "article", "url": "https://x.com/example/status/900", "views": 600],
                ["title": "Bad", "kind": "article", "url": "https://evil.example.com/status/1"]
            ],
            "articles": [
                ["title": "Art 2", "url": "https://x.com/example/status/901", "views": 450],
                ["title": "Art 1", "url": "https://x.com/example/status/900", "views": 600],
                ["title": "Bad", "url": "javascript:alert(1)"]
            ]
        ])
        #expect(validated[path: "pinned_items"]?.array?.count == 1)
        #expect(validated[path: "articles"]?.array?.count == 2)
    }
}

@Suite struct XGlanceFileTests {
    func write(_ obj: Any, _ name: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: "hm-glance-\(UUID().uuidString)-\(name)")
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
        return url.path
    }

    @Test func newerGlanceWins() throws {
        let now = try Date("2026-11-14T16:00:00Z", strategy: .iso8601)
        let xfile = try write(["generated": "2026-11-14T15:00:00Z", "account": ["followers": 10],
                               "glance": ["updated": "2026-11-14T15:00:00Z", "pinned": ["title": "From Safari", "url": "https://x.com/example/status/1"]]], "x.json")
        let newer = try write(["updated": "2026-11-14T15:30:00Z", "pinned": ["title": "From the bot", "url": "https://x.com/example/status/2"]], "g1.json")
        let older = try write(["updated": "2026-11-13T08:00:00Z", "pinned": ["title": "Old bot", "url": "https://x.com/example/status/3"]], "g2.json")
        #expect(XFileNumbers.load(file: xfile, digest: nil, glanceFile: newer, now: now)[path: "glance.pinned.title"]?.string == "From the bot")
        #expect(XFileNumbers.load(file: xfile, digest: nil, glanceFile: older, now: now)[path: "glance.pinned.title"]?.string == "From Safari")
        #expect(XFileNumbers.load(file: xfile, digest: nil, glanceFile: "/nope", now: now)[path: "glance.pinned.title"]?.string == "From Safari")
    }
}

@Suite struct XSafariGlanceCompetesTests {
    @Test func safariFileGlanceWinsWhenNewer() throws {
        let now = try Date("2026-11-15T12:00:00Z", strategy: .iso8601)
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-g-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let x = dir.appending(path: "native.json"), safari = dir.appending(path: "x-file.json"), bot = dir.appending(path: "g.json")
        try JSONSerialization.data(withJSONObject: ["generated": "2026-11-15T11:00:00Z", "account": ["followers": 1]]).write(to: x)
        try JSONSerialization.data(withJSONObject: ["updated": "2026-11-12T08:00:00Z", "pinned": ["title": "Bot", "url": "https://x.com/e/status/1"]]).write(to: bot)
        try JSONSerialization.data(withJSONObject: ["generated": "2026-11-15T11:30:00Z",
            "glance": ["updated": "2026-11-15T11:30:00Z", "pinned": ["title": "Safari", "url": "https://x.com/e/status/2"]]]).write(to: safari)
        let out = XFileNumbers.load(file: x.path, digest: nil, glanceFile: bot.path, glanceFiles: [safari.path], now: now)
        #expect(out[path: "glance.pinned.title"]?.string == "Safari")
    }
}

/// X's page after its Dec 2026 redesign: no data store, so posts are read from the screen. The page answers in the
/// same JSON shape; replies are told apart by the Posts tab, and older posts come from the previous read.
@Suite struct XScreenReadTests {
    static let now = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)
    static func post(_ id: String, _ at: String, type: String = "post", views: Int = 10) -> XNative.Post {
        .init(type: type, text: "t\(id)", url: "https://x.com/example/status/\(id)", created_at: at,
              impressions: views, likes: 0, replies: 0, reposts: 0, quotes: 0, bookmarks: 0)
    }

    @Test func theScriptIsPlainDOMReadingAndNamesTheHandle() {
        let js = XNative.storeJS(handle: "Example_1")
        #expect(js.contains("var ME='example_1'"))
        #expect(!js.contains("react-root") && !js.contains("data-testid") && !js.contains("getState"))
        #expect(js.contains("role=group") && js.contains("__hmPosts") && js.contains("BigInt"))
        #expect(js.contains("closest('article')") && js.contains("hmArtTitle"))
    }

    @Test func aScreenReadAnswerParses() throws {
        let json = #"{"followers":120,"following":300,"count":2,"oldest":"2026-12-09T16:40:11.247Z","tweets":[{"id":"2000000000000000001","created_at":"2026-12-10T10:10:54.761Z","text":"hi","reply":false,"reply_to":null,"article":null,"views":4,"likes":1,"replies":0,"reposts":0,"quotes":0,"bookmarks":0},{"id":"2000000000000000002","created_at":"2026-12-09T16:40:11.247Z","text":"amazing","reply":true,"reply_to":"friend","article":null,"views":30,"likes":1,"replies":0,"reposts":0,"quotes":0,"bookmarks":0}]}"#
        let r = try XNative.parse(json, handle: "example")
        #expect(r.followers == 120 && r.following == 300 && r.posts.count == 2)
        #expect(r.posts.first { $0.url.hasSuffix("/2000000000000000002") }?.type == "reply")
        #expect(r.posts.first { $0.url.hasSuffix("/2000000000000000002") }?.replyTo == "friend")
    }

    @Test func aPostTheOriginalsTabDoesNotListIsAReply() {
        let all = [Self.post("3", "2026-12-10T10:00:00.000Z"), Self.post("2", "2026-12-10T08:00:00.000Z"),
                   Self.post("1", "2026-12-08T08:00:00.000Z")]
        let originals = [Self.post("3", "2026-12-10T10:00:00.000Z"), Self.post("1", "2026-12-08T08:00:00.000Z")]
        let out = XNative.classify(all: all, originals: originals)
        #expect(out.map(\.type) == ["post", "reply", "post"])
    }

    @Test func olderThanTheOriginalsTabKeepsWhatThePageSaid() {
        let all = [Self.post("9", "2026-12-01T08:00:00.000Z", type: "reply")]
        let originals = [Self.post("3", "2026-12-10T10:00:00.000Z")]
        #expect(XNative.classify(all: all, originals: originals).first?.type == "reply")
        #expect(XNative.classify(all: all, originals: []).first?.type == "reply")
    }

    @Test func mergeKeepsEarlierPostsInTheWeekAndRefreshesSeenOnes() {
        let prev = [Self.post("1", "2026-12-08T08:00:00.000Z", views: 50), Self.post("2", "2026-12-10T08:00:00.000Z", views: 5),
                    Self.post("0", "2026-11-20T08:00:00.000Z", views: 99)]
        let fresh = [Self.post("2", "2026-12-10T08:00:00.000Z", views: 8), Self.post("3", "2026-12-10T11:00:00.000Z", views: 1)]
        let out = XNative.merge(fresh: fresh, previous: prev, now: Self.now).sorted { $0.url < $1.url }
        #expect(out.map { $0.url.split(separator: "/").last! } == ["1", "2", "3"])     // the November post fell out of the week
        #expect(out.first { $0.url.hasSuffix("/2") }?.impressions == 8)                 // refreshed
        #expect(out.first { $0.url.hasSuffix("/1") }?.impressions == 50)                // kept
    }

    @Test func anEarlierFileRoundTrips() throws {
        var reply = Self.post("2", "2026-12-10T08:00:00Z", type: "reply", views: 7)
        reply.replyTo = "friend"
        var articlePost = Self.post("3", "2026-12-10T09:00:00Z", type: "post", views: 200)
        articlePost.article = "Notes on shipping calm software"
        let read = XNative.Read(followers: 10, following: 5, posts: [reply, articlePost])
        var history: [String: Int] = [:]
        let doc = XNative.file(handle: "example", read: read, now: Self.now, today: "2026-12-10", history: &history)
        let back = XNative.posts(fromFile: doc, handle: "example")
        #expect(back.count == 2)
        let rBack = try #require(back.first { $0.url.hasSuffix("/2") })
        let aBack = try #require(back.first { $0.url.hasSuffix("/3") })
        #expect(rBack.type == "reply" && rBack.impressions == 7 && rBack.replyTo == "friend")
        #expect(aBack.article == "Notes on shipping calm software")
        #expect(XNative.posts(fromFile: doc, handle: "someoneelse").isEmpty)
    }
}

@Suite struct XScreenListTests {
    @Test func followingAndSearchScriptsReadTheScreenToo() {
        for js in [XSafariFinds.followingJS(handle: "Example"), XUnfollow.followingScrollJS(handle: "Example"),
                   XSafariFinds.searchJS(handle: "Example")] {
            #expect(!js.contains("react-root") && !js.contains("getState") && !js.contains("data-testid"))
            #expect(js.contains("var me='example'"))
        }
        let following = XSafariFinds.followingJS(handle: "example")
        #expect(following.contains("Unfollow @") && following.contains("Follows you") && following.contains("__hmFollowing"))
        // A row the script cannot read as a whole counts as a follow-back, so nobody is suggested by mistake.
        #expect(following.contains("c?/Follows you/i.test(c.innerText||''):true"))
        #expect(XSafariFinds.searchJS(handle: "example").contains("hmScan(acc)"))
    }

    @Test func nonFollowbacksFromTheScreenKeepsOnlyThoseNotFollowingBack() throws {
        let json = #"{"users":[{"handle":"a","id":"","back":false,"followers":0},{"handle":"b","id":"","back":true,"followers":0}]}"#
        let list = try #require(XSafariFinds.nonFollowbacks(json))
        #expect(list.map { $0["handle"] } == ["a"])
    }

    @Test func theUnfollowListWorksWithoutUserIds() throws {
        let screen = #"{"users":[{"handle":"a","id":"","back":false,"followers":0},{"handle":"b","id":"","back":true,"followers":0},{"handle":"a","id":"","back":false}]}"#
        let list = try #require(XUnfollow.snapshot(fromFollowing: screen))
        #expect(list.map(\.handle) == ["a"] && list[0].id == nil && list[0].key == "@a")
        #expect(XUnfollow.snapshot(fromFollowing: "not json") == nil)
    }
}

@Suite struct XAccountAnalyticsAndSafetyTests {
    static let now = try! Date("2026-12-21T11:00:00Z", strategy: .iso8601)
    static let sampleText = """
    Account overview
    Verified
    7D
    Impressions
    10.3K
    1
    0
    .
    3
    K
    ↑
    126%
    Engagement rate
    0.7%
    0
    .
    7
    %
    Engagements
    75
    7
    5
    Replies
    10
    1
    0
    Likes
    44
    4
    4
    Reposts
    1
    1
    Bookmarks
    2
    2
    Followers
    Verified followers
    101
    / 177
    """

    @Test func parsesAccountAnalyticsSummary() throws {
        let s = try #require(XNative.parseAnalyticsText(Self.sampleText))
        #expect(s.impressions == 10300)
        #expect(s.engagements == 75)
        #expect(s.engagementRate == 0.007)
        #expect(s.replies == 10 && s.likes == 44 && s.reposts == 1 && s.bookmarks == 2)
        #expect(s.followers == 177)
        #expect(XNative.parseAnalyticsText("Upgrade to Premium") == nil)
    }

    @Test func mergeKeepsPositiveViewsOverZero() {
        let prev = [XNative.Post(type: "post", text: "keep", url: "https://x.com/e/status/1", created_at: "2026-12-20T08:00:00Z",
                                 impressions: 120, likes: 2, replies: 0, reposts: 0, quotes: 0, bookmarks: 0)]
        let fresh = [XNative.Post(type: "post", text: "", url: "https://x.com/e/status/1", created_at: "2026-12-20T08:00:00Z",
                                  impressions: 0, likes: 3, replies: 0, reposts: 0, quotes: 0, bookmarks: 0)]
        let out = XNative.merge(fresh: fresh, previous: prev, now: Self.now)
        #expect(out.first?.impressions == 120)
        #expect(out.first?.likes == 3)
        #expect(out.first?.text == "keep")
    }

    @Test func viewsReliableAndFileBehavior() throws {
        let broken = [
            XNative.Post(type: "post", text: "a", url: "https://x.com/e/status/1", created_at: "2026-12-20T08:00:00Z",
                         impressions: 0, likes: 2, replies: 0, reposts: 0, quotes: 0, bookmarks: 0),
            XNative.Post(type: "post", text: "b", url: "https://x.com/e/status/2", created_at: "2026-12-20T09:00:00Z",
                         impressions: 0, likes: 1, replies: 1, reposts: 0, quotes: 0, bookmarks: 0),
        ]
        #expect(!XNative.viewsReliable(broken))
        var h: [String: Int] = [:]
        let docBroken = XNative.file(handle: "e", read: .init(followers: 177, following: 500, posts: broken), now: Self.now, today: "2026-12-21", history: &h)
        let tb = try #require(docBroken["totals_7d"] as? [String: Any])
        #expect(tb["impressions"] == nil && (tb["views_status"] as? String) == "unavailable")
        let gb = try #require(docBroken["glance"] as? [String: Any])
        #expect((gb["taking_off_reason"] as? String)?.contains("Views weren't readable") == true)

        let an = try #require(XNative.parseAnalyticsText(Self.sampleText))
        let docAn = XNative.file(handle: "e", read: .init(followers: nil, following: 500, posts: broken, analytics: an), now: Self.now, today: "2026-12-21", history: &h)
        let ta = try #require(docAn["totals_7d"] as? [String: Any])
        #expect((ta["impressions"] as? Int) == 10300 && (ta["views_source"] as? String) == "account_analytics")
        #expect(((docAn["account"] as? [String: Any])?["followers"] as? Int) == 177)
    }
}
