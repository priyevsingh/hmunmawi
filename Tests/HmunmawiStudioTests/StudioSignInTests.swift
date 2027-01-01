import Foundation
import Testing
@testable import HmunmawiStudio

private let analytics = "https://www.googleapis.com/auth/yt-analytics.readonly"
private let client = try! GoogleClient(id: "1-abc.apps.googleusercontent.com", secret: "not-a-real-secret")

/// Plays the browser: asks the door on this Mac, as Google's page would send it there.
private func visit(_ address: URL, _ query: [String: String], path: String = "/") async throws -> (Int, String) {
    var c = URLComponents(url: address, resolvingAgainstBaseURL: false)!
    let back = c.queryItems!.first { $0.name == "redirect_uri" }!.value!
    c = URLComponents(string: back)!; c.path = path; c.queryItems = query.map { .init(name: $0.key, value: $0.value) }
    let (data, r) = try await URLSession.shared.data(from: c.url!)
    return ((r as! HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
}
private func item(_ u: URL, _ n: String) -> String { URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == n }?.value ?? "" }

@Suite struct StudioSignInTests {
    private func google(_ rights: Bool = true) -> FakeYouTube { let g = FakeYouTube(); if rights { g.s.change { $0.scope += " " + analytics } }; return g }

    @Test func aSignInInTheOwnersBrowser() async throws {
        let g = google(), seen = Box<URL?>(nil)
        let done = try await YouTubeSignIn(transport: g).run(client) { url in
            seen.change { $0 = url }
            // Anything without this sign-in's state changes nothing.
            #expect(try! await visit(url, ["code": "evil", "state": "wrong"]).0 == 404)
            #expect(try! await visit(url, ["code": "evil"]).0 == 404)
            #expect(try! await visit(url, ["code": "evil", "state": item(url, "state")], path: "/other").0 == 404)
            let page = try! await visit(url, ["code": "4/one time", "state": item(url, "state")])
            #expect(page.0 == 200 && page.1.contains("go back to Hmunmawi") && !page.1.contains("one time"))
        }
        #expect(done.channel.title == "My channel" && done.readsWatched && done.signIn.contains("lasting-secret"))
        let url = try #require(seen.now)
        #expect(url.host() == "accounts.google.com" && url.scheme == "https" && item(url, "response_type") == "code" && item(url, "code_challenge_method") == "S256")
        #expect(item(url, "redirect_uri").hasPrefix("http://127.0.0.1:"))
        #expect(Set(item(url, "scope").split(separator: " ").map(String.init)) == Set(YouTubeClient.needed + [analytics]))
        #expect(!url.absoluteString.contains(client.secret))
        // The code goes to Google's token address in the body, with the proof that fits the question.
        let asked = try #require(g.s.now.requests.first)
        var body = URLComponents(); body.percentEncodedQuery = String(decoding: asked.httpBody!, as: UTF8.self)
        func sent(_ n: String) -> String { body.queryItems!.first { $0.name == n }?.value ?? "" }
        #expect(asked.url == YouTubeClient.tokenAddress && sent("code") == "4/one time" && sent("redirect_uri") == item(url, "redirect_uri"))
        #expect((43...128).contains(sent("code_verifier").count) && YouTubeSignIn.challenge(sent("code_verifier")) == item(url, "code_challenge"))
        #expect(g.s.now.requests.allSatisfy { !$0.url!.absoluteString.contains("secret") && !$0.url!.absoluteString.contains("one") })
        // The door is closed again.
        await #expect(throws: (any Error).self) { _ = try await visit(url, ["code": "x", "state": item(url, "state")]) }
    }

    /// The example of RFC 7636, appendix B.
    @Test func theProofIsTheStandardOne() {
        #expect(YouTubeSignIn.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func noHalfASignIn() async throws {
        func run(_ g: FakeYouTube, _ query: [String: String] = ["code": "x"]) async throws -> YouTubeSignedIn {
            try await YouTubeSignIn(transport: g).run(client) { url in _ = try? await visit(url, query.merging(["state": item(url, "state")]) { a, _ in a }) }
        }
        let g = google()
        await #expect(throws: StudioError("You didn't allow it, so nothing was connected.")) { _ = try await run(g, ["error": "access_denied"]) }
        #expect(g.s.now.requests.isEmpty)
        // Only views were allowed to be read, not uploads.
        g.s.change { $0.scope = YouTubeClient.needed[1] + " " + analytics }
        await #expect(throws: StudioError.self) { _ = try await run(g) }
        g.s.change { $0.scope = YouTubeClient.needed.joined(separator: " "); $0.lasting = false }
        await #expect(throws: StudioError.self) { _ = try await run(g) }
        // Without the reports it still connects; percent watched is left out.
        g.s.change { $0.lasting = true }
        #expect(try await run(g).readsWatched == false)
    }

    @Test func waitingEndsByItselfAndOnCancel() async throws {
        await #expect(throws: StudioError.self) { _ = try await YouTubeSignIn(transport: google(), wait: .milliseconds(30)).run(client) { _ in } }
        let opened = Box<URL?>(nil)
        let t = Task { try await YouTubeSignIn(transport: google()).run(client) { url in opened.change { $0 = url } } }
        for _ in 0..<1_000 where opened.now == nil { try await Task.sleep(for: .milliseconds(2)) }
        t.cancel()
        await #expect(throws: (any Error).self) { _ = try await t.value }
        let url = try #require(opened.now)
        await #expect(throws: (any Error).self) { _ = try await visit(url, ["code": "x", "state": item(url, "state")]) }
    }

    @Test func theDoorReadsStrictly() {
        func read(_ target: String, _ method: String = "GET", host: String = "127.0.0.1:81") -> SignInDoor.Answer { SignInDoor.read("\(method) \(target) HTTP/1.1\r\nHost: \(host)\r\n\r\n", state: "s", port: 81) }
        #expect(read("/?state=s&code=c") == .code("c"))
        for bad in [read("/?state=s&code=c", "POST"), read("/?state=s&code=c", host: "example.com"), read("/?state=s&code=c&code=d"), read("/?state=s&state=s&code=c"), read("/?state=s"),
                    read("/?state=s&code="), read("//example.com/?state=s&code=c"), read("/favicon.ico"), read("")] { #expect(bad == .nothing) }
        #expect(read("/?state=x&error=access_denied") == .nothing)
        if case .refused(let t) = read("/?state=s&error=%3Cb%3Ehello") { #expect(!t.contains("<")) } else { Issue.record("not refused") }
    }

    @Test func onlyADesktopClientCounts() throws {
        let json = #"{"installed":{"client_id":"1-abc.apps.googleusercontent.com","client_secret":"not-a-real-secret"}}"#
        #expect(try GoogleClient(json: Data(json.utf8)) == client)
        #expect(throws: StudioError.self) { try GoogleClient(json: Data(json.replacingOccurrences(of: "installed", with: "web").utf8)) }
        for (id, secret) in [("abc", "not-a-real-secret"), ("1.apps.googleusercontent.com.example.com", "not-a-real-secret"), ("1.apps.googleusercontent.com", "a b c d e f g"), ("1.apps.googleusercontent.com", "")] {
            #expect(throws: StudioError.self) { try GoogleClient(id: id, secret: secret) }
        }
    }

    @Test func onlyADownloadedDesktopFileIsOffered() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "client-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(GoogleClient.downloaded(in: folder) == nil)
        let body = #"{"client_id":"1-abc.apps.googleusercontent.com","client_secret":"not-a-real-secret"}"#
        try Data(#"{"web":\#(body)}"#.utf8).write(to: folder.appending(path: "client_secret_web.json"))
        try Data(#"{"installed":\#(body)}"#.utf8).write(to: folder.appending(path: "other.json"))
        #expect(GoogleClient.downloaded(in: folder) == nil)                                          // a website client, or another file
        try Data(#"{"installed":\#(body)}"#.utf8).write(to: folder.appending(path: "client_secret_desktop.json"))
        #expect(GoogleClient.downloaded(in: folder) == (try GoogleClient(id: "1-abc.apps.googleusercontent.com", secret: "not-a-real-secret")))
    }

    @Test func endingItAtGoogle() async throws {
        let g = google(), s = YouTubeSignIn(transport: g), saved = #"{"client_id":"a","client_secret":"b","refresh_token":"lasting-secret"}"#
        try await s.revoke(saved)
        let r = try #require(g.s.now.requests.last)
        #expect(r.url?.absoluteString == "https://oauth2.googleapis.com/revoke" && r.httpMethod == "POST" && String(decoding: r.httpBody!, as: UTF8.self) == "token=lasting-secret")
        g.s.change { $0.revoke = 400; $0.revokeError = "invalid_token" }
        try await s.revoke(saved)                                                       // it had ended already
        g.s.change { $0.revokeError = "other" }
        await #expect(throws: StudioError.self) { try await s.revoke(saved) }
        g.s.change { $0.offline = true }
        await #expect(throws: URLError.self) { try await s.revoke(saved) }
        await #expect(throws: StudioError.self) { try await s.revoke("not a saved sign-in") }                   // never reported as ended
    }
}

@Suite struct StudioWatchedTests {
    /// One Short that has been public for some days.
    private func published(_ s: Studio, days: Double = 5) async throws -> String {
        try await s.engine.open()
        let id = try await s.ready()
        _ = try await s.engine.yes(s.look(id).id); try await s.reach(id, .scheduled)
        let at = try #require(try await s.engine.short(id).publicAt)
        s.clock.change { $0 = at.addingTimeInterval(days * 86_400) }
        #expect(await s.engine.rows().first?.state == .public)
        return id
    }
    private static func curve(_ share: (Int) -> Double) -> String {
        "{\"columnHeaders\":[{\"name\":\"elapsedVideoTimeRatio\"},{\"name\":\"audienceWatchRatio\"}],\"rows\":[" + (1...100).map { "[\(Double($0) / 100),\(share($0))]" }.joined(separator: ",") + "]}"
    }

    @Test func percentWatchedIsAskedOnceForAll() async throws {
        let s = try Studio(); defer { s.clean() }; s.youTube.s.change { $0.scope += " " + analytics }
        _ = try await published(s)
        #expect(await s.engine.refreshWatched() == .fine)
        #expect(await s.engine.rows().first?.watched == 73.4)
        _ = await s.engine.refreshWatched()
        #expect(s.youTube.s.now.reports == 1)
        let r = try #require(s.youTube.s.now.requests.last { $0.url?.host() == "youtubeanalytics.googleapis.com" }), u = r.url!.absoluteString.removingPercentEncoding!
        #expect(r.url?.path() == "/v2/reports" && u.contains("ids=channel==MINE") && u.contains("filters=video==video12345") && u.contains("metrics=views,averageViewPercentage") && u.contains("sort=-views"))
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer pass" && !u.contains("pass"))
        s.clock.change { $0 += 7 * 3_600 }
        _ = await s.engine.refreshWatched()
        #expect(s.youTube.s.now.reports == 2)
    }

    @Test func withoutTheRightOnlyViews() async throws {
        let s = try Studio(); defer { s.clean() }
        let id = try await published(s)
        #expect(await s.engine.refreshWatched() == .noRight)
        await s.engine.refreshViews()
        #expect(await s.engine.rows().first?.views == 41 && s.youTube.s.now.reports == 0)
        await #expect(throws: StudioError(StudioEngine.noReportsText)) { _ = try await s.engine.whereTheyStopped(id) }
        // A new sign-in with the right counts at once.
        s.youTube.s.change { $0.scope += " " + analytics }
        await s.engine.newSignIn()
        #expect(await s.engine.refreshWatched() == .fine)
    }

    @Test func aRefusedReportSaysWhyAndIsNotRepeated() async throws {
        let s = try Studio(); defer { s.clean() }; s.youTube.s.change { $0.scope += " " + analytics; $0.reportStatus = 403 }
        _ = try await published(s)
        for _ in 0..<3 { if case .problem(let t) = await s.engine.refreshWatched() { #expect(t.contains("YouTube Analytics API")) } else { Issue.record("no problem") } }
        #expect(s.youTube.s.now.reports == 1)
        #expect(await s.engine.rows().first?.watched == nil)
    }

    @Test func aFreshShortIsNotAskedFor() async throws {
        let s = try Studio(); defer { s.clean() }; s.youTube.s.change { $0.scope += " " + analytics }
        let id = try await published(s, days: 1)
        _ = await s.engine.refreshWatched()
        #expect(try await s.engine.whereTheyStopped(id) == nil && s.youTube.s.now.reports == 0)
    }

    @Test func whereViewersStopped() async throws {
        let s = try Studio(); defer { s.clean() }; s.youTube.s.change { $0.scope += " " + analytics }
        let id = try await published(s)
        #expect(try await s.engine.whereTheyStopped(id) == nil)                         // YouTube leaves the rows out when it has nothing
        await s.engine.newSignIn()
        // 30 seconds: steady, then most leave between 9 and 12 seconds.
        s.youTube.s.change { $0.curve = Self.curve { $0 <= 30 ? 1.2 : $0 >= 40 ? 0.48 : 1.2 - 0.072 * Double($0 - 30) } }
        let c = try #require(try await s.engine.whereTheyStopped(id))
        #expect(c.points.count == 100 && c.points.first?.share == 1)
        #expect(c.text == "The biggest drop is between 0:09 and 0:12. Half of those at the start were gone by 0:12.")
        let before = s.youTube.s.now.reports
        _ = try await s.engine.whereTheyStopped(id)
        #expect(s.youTube.s.now.reports == before)                                       // kept for some hours
    }

    @Test func aCurveSaysOnlyWhatItShows() throws {
        func c(_ f: (Int) -> Double) -> WatchCurve? { WatchCurve((1...100).map { (Double($0) / 100, f($0)) }, seconds: 70) }
        #expect(c { 1 - Double($0) * 0.003 }?.text == "No part stands out as the place where viewers left. At the end 70% of those at the start were still watching.")
        #expect(c { _ in 0 } == nil)
        #expect(WatchCurve([(0.5, 1)], seconds: 30) == nil && WatchCurve((1...100).map { (Double($0) / 100, .nan) }, seconds: 30) == nil)
        #expect(WatchCurve.time(69.6) == "1:10" && WatchCurve.time(5) == "0:05")
        #expect(c { 1 + Double($0) / 100 }?.text == "No part stands out as the place where viewers left.")   // watched again at the end
    }

    /// Rows saved by an earlier version still read.
    @Test func anOldRowStillReads() throws {
        let old = #"{"id":"a","folder":"/tmp/a","state":"public","title":"T","app":"Example","updated":0,"cleaned":false,"missing":false,"views":4}"#
        let row = try JSONDecoder().decode(ShortRow.self, from: Data(old.utf8))
        #expect(row.views == 4 && row.watched == nil)
    }
}
