import Foundation
import Testing
@testable import HmunmawiStudio

// MARK: Stand-ins (no network, no helper program, no Keychain)

final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock(); private var value: T
    init(_ v: T) { value = v }
    var now: T { lock.withLock { value } }
    func change<R>(_ f: (inout T) -> R) -> R { lock.withLock { f(&value) } }
}

actor FakeIndex: ShortIndex {
    private(set) var saved: [String: ShortRow] = [:]
    init(_ rows: [ShortRow] = []) { for r in rows { saved[r.id] = r } }
    func rows() -> [ShortRow] { Array(saved.values) }
    func put(_ row: ShortRow) { if row.updated >= saved[row.id]?.updated ?? .distantPast { saved[row.id] = row } }
}

struct FakeVault: StudioVault {
    let values = Box<[String: String]>([:]); let refuses = Box(false)
    func get(_ name: String) -> String? { values.now[name] }
    func set(_ name: String, _ value: String) throws { if refuses.now { throw StudioError("no Keychain") }; values.change { $0[name] = value } }
    func remove(_ name: String) { values.change { $0[name] = nil } }
}

struct FakeHelper: StudioHelping {
    let heard = Box("hi"), problem = Box<String?>(nil), holds = Box(false), runs = Box(0), video = Box("video one")
    func finish(_ folder: URL, onStep: @escaping @Sendable (FinishingHelper.Step) -> Void) async throws -> StudioResult {
        runs.change { $0 += 1 }
        while holds.now { try await Task.sleep(for: .milliseconds(2)) }
        try Task.checkCancellation()
        if let p = problem.now { throw StudioError(p) }
        _ = try StudioFolder(folder).project()
        try Data(video.now.utf8).write(to: folder.appending(path: StudioFolder.videoName)); try Data("cover".utf8).write(to: folder.appending(path: StudioFolder.coverName))
        return StudioResult(video: StudioFolder.videoName, seconds: 30, cuts: [0], captions: [], wordChecks: [.init(state: .matches, heard: heard.now, likeness: 1)],
                            loudness: -14.5, truePeak: -2, hardwareEncoder: true, workSeconds: 1, peakMemoryMB: 1)
    }
    /// Files whose bytes start with "bad" are refused, "pic" are pictures, "long" one joined video.
    func check(_ intake: StudioIntake, _ folder: URL) async throws -> [StudioIntake.Answer] {
        try intake.items.map { i in
            let text = String(decoding: try Data(contentsOf: folder.appending(path: i.file)), as: UTF8.self)
            if text.hasPrefix("bad") || (i.kind == .picture && !text.hasPrefix("pic")) { return .init(file: i.file, problem: "“\(i.file)” isn't a normal video (MP4 or MOV).") }
            try Data("safe \(text)".utf8).write(to: folder.appending(path: i.name + ".jpg"))
            // "says 2": a clip in which line 2 is heard.
            let line = text.hasPrefix("says ") ? Int(text.dropFirst(5)) : nil
            return .init(file: i.file, kind: text.hasPrefix("pic") ? .picture : .clip, picture: i.name + ".jpg", seconds: text.hasPrefix("long") ? 32 : 8, hasSound: true, upright: true,
                         likeness: i.lines?.indices.map { $0 + 1 == line ? 0.95 : 0.1 })
        }
    }
    func stop() async {}
}

/// YouTube as its documents describe it, in memory.
final class FakeYouTube: StudioTransport, @unchecked Sendable {
    struct State: Sendable {
        var scope = "https://www.googleapis.com/auth/youtube.upload https://www.googleapis.com/auth/youtube.readonly"
        var channel = "UCone", offline = false, got: Int64 = 0, sessions = 0, videos = 0, total: Int64 = 0
        var location = "https://www.googleapis.com/upload/youtube/v3/videos?upload_id=x1", gone = false, aiMark = true
        /// What happens to the next pieces: "lost" (arrives, answer lost), "drop" (never arrives), "500".
        var next: [String] = [], covers = 0, requests: [URLRequest] = [], body: [String: String] = [:], processing = "succeeded", found = false, coverFails = false, mark: Bool?
        var title = "", about = "", publishAt = "", openFails = false
        var lasting = true, revoke = 200, revokeError = "", reports = 0, reportStatus = 200, curve = "{\"columnHeaders\":[]}"
        /// The rest of the channel, as answers of `videos`; and changes to video12345: how they arrive ("lost", "deaf", "no").
        var others = "", change = "", changed: [Data] = [], privacy = "private"
        /// Runs while a piece is on its way, for example to let time pass.
        var during: (@Sendable () -> Void)?
    }
    let s = Box(State())
    private func answer(_ r: URLRequest, _ code: Int, _ json: String = "{}", _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        (Data(json.utf8), HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: headers)!)
    }
    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        s.change { $0.requests.append(r) }
        let now = s.now, url = r.url!, path = url.path()
        if now.offline { throw URLError(.notConnectedToInternet) }
        if url.path() == "/revoke" { return answer(r, now.revoke, now.revoke == 200 ? "{}" : "{\"error\":\"\(now.revokeError)\"}") }
        if url.host() == "oauth2.googleapis.com", String(decoding: r.httpBody ?? Data(), as: UTF8.self).contains("authorization_code") {
            return answer(r, 200, "{\"access_token\":\"pass\",\"expires_in\":3600,\(now.lasting ? "\"refresh_token\":\"lasting-secret\"," : "")\"scope\":\"\(now.scope)\"}")
        }
        if url.host() == "youtubeanalytics.googleapis.com" {
            s.change { $0.reports += 1 }
            return answer(r, now.reportStatus, now.reportStatus != 200 ? "{\"error\":{\"message\":\"Not enabled\"}}" : url.query()!.contains("elapsedVideoTimeRatio") ? now.curve
                : "{\"columnHeaders\":[{\"name\":\"video\"},{\"name\":\"views\"},{\"name\":\"averageViewPercentage\"}],\"rows\":[[\"video12345\",41,73.4],[\"foreign123\",5,10]]}")
        }
        if url.host() == "oauth2.googleapis.com" { return answer(r, 200, "{\"access_token\":\"pass\",\"expires_in\":3600,\"scope\":\"\(now.scope)\"}") }
        let made = "{\"id\":\"video12345\",\"status\":{\"containsSyntheticMedia\":\(now.aiMark)}}"
        switch (r.httpMethod, path) {
        case ("GET", "/youtube/v3/channels"):
            return answer(r, 200, "{\"items\":[{\"id\":\"\(now.channel)\",\"snippet\":{\"title\":\"My channel\"},\"contentDetails\":{\"relatedPlaylists\":{\"uploads\":\"UUone\"}}}]}")
        case ("GET", "/youtube/v3/videos") where url.query()!.contains("maxHeight"): return answer(r, 200, "{\"items\":[\(now.others)]}")
        case ("PUT", "/youtube/v3/videos"):
            if now.change == "no" { return answer(r, 403, "{\"error\":{\"message\":\"Not allowed\"}}") }
            if now.change != "deaf" {
                let j = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any], status = j["status"] as! [String: Any]
                s.change { $0.changed.append(r.httpBody!); $0.publishAt = status["publishAt"] as? String ?? ""; if let n = j["snippet"] as? [String: Any] { $0.title = n["title"] as! String; $0.about = n["description"] as! String } }
            }
            if now.change == "gone" { s.change { $0.offline = true }; throw URLError(.networkConnectionLost) }
            if now.change == "lost" { throw URLError(.networkConnectionLost) }
            return answer(r, 200)
        case ("GET", "/youtube/v3/playlistItems") where !now.others.isEmpty && url.query()!.contains("part=contentDetails"):
            return answer(r, 200, "{\"items\":[{\"contentDetails\":{\"videoId\":\"video12345\"}}]}")
        case ("GET", "/youtube/v3/playlistItems"):
            return answer(r, 200, now.found ? "{\"items\":[{\"snippet\":{\"title\":\"\(now.title)\",\"publishedAt\":\"2099-01-01T00:00:00Z\"},\"contentDetails\":{\"videoId\":\"video12345\"}}]}" : "{\"items\":[]}")
        case ("GET", "/youtube/v3/videos"):
            return answer(r, 200, "{\"items\":[{\"id\":\"video12345\",\"statistics\":{\"viewCount\":\"41\"},\"snippet\":{\"title\":\"\(now.title)\",\"description\":\"\(now.about)\",\"categoryId\":\"28\",\"tags\":[\"kept\"]},\"status\":{\"privacyStatus\":\"\(now.privacy)\",\"publishAt\":\"\(now.publishAt)\",\"embeddable\":false,\"license\":\"youtube\",\(now.mark.map { "\"containsSyntheticMedia\":\($0)," } ?? "")\"publicStatsViewable\":true,\"selfDeclaredMadeForKids\":false},\"processingDetails\":{\"processingStatus\":\"\(now.processing)\"}}]}")
        case ("POST", "/upload/youtube/v3/thumbnails/set"):
            if now.coverFails { return answer(r, 403, "{\"error\":{\"message\":\"Not now\"}}") }
            s.change { $0.covers += 1 }; return answer(r, 200)
        case ("POST", "/upload/youtube/v3/videos"):
            if now.openFails { throw URLError(.timedOut) }
            let j = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: [String: Any]]
            s.change { $0.sessions += 1; $0.got = 0; $0.total = Int64(r.value(forHTTPHeaderField: "X-Upload-Content-Length")!)!
                $0.title = j["snippet"]!["title"] as! String; $0.about = j["snippet"]!["description"] as! String; $0.publishAt = j["status"]!["publishAt"] as! String
                $0.body = ["privacy": "\(j["status"]!["privacyStatus"]!)", "ai": "\(j["status"]!["containsSyntheticMedia"]!)", "kids": "\(j["status"]!["selfDeclaredMadeForKids"]!)"] }
            return answer(r, 200, "{}", ["Location": now.location])
        case ("PUT", "/upload/youtube/v3/videos"):
            if now.gone { return answer(r, 404) }
            let range = r.value(forHTTPHeaderField: "Content-Range")!
            let sent = Int64(r.httpBody?.count ?? 0)
            if !range.hasPrefix("bytes */") {
                let how = s.change { $0.next.isEmpty ? "" : $0.next.removeFirst() }
                now.during?()
                if how == "drop" { throw URLError(.networkConnectionLost) }
                if how == "500" { return answer(r, 503) }
                if how == "off" { s.change { $0.offline = true }; throw URLError(.networkConnectionLost) }
                s.change { $0.got += sent; if $0.got == $0.total { $0.videos += 1 } }
                if how == "lostoff" { s.change { $0.offline = true }; throw URLError(.networkConnectionLost) }
                if how == "lost" { throw URLError(.networkConnectionLost) }
            }
            let after = s.now
            if after.got == after.total { return answer(r, 201, made) }
            return answer(r, 308, "", after.got > 0 ? ["Range": "bytes=0-\(after.got - 1)"] : [:])
        default: return answer(r, 400)
        }
    }
}

struct Studio {
    let root: URL, index: FakeIndex, vault = FakeVault(), helper = FakeHelper(), youTube = FakeYouTube()
    let clock = Box(Date(timeIntervalSince1970: 1_800_000_000)), settings: Box<StudioSettings>, wait = Box<String?>(nil), signIn = Box(#"{"client_id":"a","client_secret":"b","refresh_token":"c"}"#)
    let engine: StudioEngine, service = FakeService(), purse: Purse, chosen = Box<StudioServiceID?>(.gemini), prompt = Box("Say")

    init(root: URL? = nil, index: FakeIndex = FakeIndex()) throws {
        let root = try root ?? SyntheticMedia.folder()
        self.root = root; self.index = index
        settings = Box(StudioSettings(root: root.appending(path: "Shorts"), plan: .init(days: [1, 2, 3, 4, 5, 6, 7], minute: 19 * 60), madeForKids: false))
        purse = Purse(clock)
        let d = root.appending(path: "in"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("me".utf8).write(to: d.appending(path: "presenter.jpg"))
        engine = Self.make(root, index, vault, helper, youTube, clock, settings, wait, signIn, Self.paying(root, purse, service, chosen, prompt))
    }
    static func paying(_ root: URL, _ purse: Purse, _ service: FakeService, _ chosen: Box<StudioServiceID?>, _ prompt: Box<String>) -> StudioPaying {
        StudioPaying(ledger: purse.open(), service: { _ in service }, key: { _ in service.key.now }, chosen: { chosen.now },
                     text: { s, n in n == PaidRun.picture ? "\(prompt.now) \(s.look)" : "\(prompt.now) \(s.lines[n].text)" }, presenter: { root.appending(path: "in/presenter.jpg") })
    }
    static func make(_ root: URL, _ index: FakeIndex, _ vault: FakeVault, _ helper: FakeHelper, _ youTube: FakeYouTube, _ clock: Box<Date>, _ settings: Box<StudioSettings>,
                     _ wait: Box<String?>, _ signIn: Box<String>, _ paying: StudioPaying) -> StudioEngine {
        StudioEngine(.init(index: index, vault: vault, youTube: YouTubeClient(signIn: { signIn.now }, transport: youTube, now: { clock.now }), helper: helper,
                           privateFolder: root.appending(path: "private"), settings: { settings.now }, wordProblem: { $0.contains("neverword") ? "neverword" : nil },
                           waitReason: { wait.now }, paying: paying, now: { clock.now }, pause: { _ in try Task.checkCancellation(); await Task.yield() }))
    }
    /// The app quits and opens again: a new engine over the same disk, database and Keychain.
    func reopened() async throws -> StudioEngine {
        try await settle()
        let e = fresh()
        try await e.open(); return e
    }
    /// A new engine that isn't opened yet, as at a start with Studio off.
    func fresh(_ other: FakeIndex? = nil) -> StudioEngine { Self.make(root, other ?? index, vault, helper, youTube, clock, settings, wait, signIn, Self.paying(root, purse, service, chosen, prompt)) }
    /// Lets the row writes reach the index.
    func settle() async throws { try await Task.sleep(for: .milliseconds(20)) }
    func file(_ name: String, _ text: String) throws -> URL {
        let d = root.appending(path: "in"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appending(path: name); try Data(text.utf8).write(to: u); return u
    }
    static let script = StudioScript(title: "A title", look: "A park", lines: ["One two three four five six", "b", "c", "d"])!

    func idea() async throws -> String { try await engine.new(app: "Example", topic: "A topic", look: "", script: Self.script).id }
    func atClips() async throws -> String {
        let id = try await idea()
        _ = try await engine.make(id)
        let s = try await engine.add([file("p.png", "pic")], to: id)
        _ = try await engine.usePicture(id, #require(s.picture)); return id
    }
    func atFinishing() async throws -> String {
        let id = try await atClips()
        let s = try await engine.add((1...4).map { try file("\($0).mp4", "clip \($0)") }, to: id)
        _ = try await engine.useClips(id, s.clips.compactMap { $0?.picture }); return id
    }
    func ready() async throws -> String { let id = try await atFinishing(); try await reach(id, .ready); return id }
    func reach(_ id: String, _ state: ShortState, _ e: StudioEngine? = nil, line: Int = #line) async throws {
        for _ in 0..<1_500 { if try await (e ?? engine).short(id).state == state { return }; try await Task.sleep(for: .milliseconds(2)) }
        Issue.record("\(try await (e ?? engine).short(id).state) instead of \(state), \(String(describing: try await (e ?? engine).short(id).problem)), line \(line)")
    }
    /// What the owner does at Watch: looks, and looks again when something changed.
    func look(_ id: String, _ e: StudioEngine? = nil) async throws -> ShownShort {
        let e = e ?? engine, s = try await e.show(id)
        return s.changed ? try await e.lookedAgain(s.id) : s
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

// MARK: Tests

@Suite struct StudioEngineTests {
    @Test func askingYouTubeAgainReadsTheScheduleAndChangesNothing() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        await #expect(throws: (any Error).self) { try await s.engine.onYouTube(id) }
        _ = try await s.engine.yes(try await s.engine.show(id).id)
        try await s.reach(id, .scheduled)
        let before = try await s.engine.short(id), asked = s.youTube.s.now.requests.count
        let there = try await s.engine.onYouTube(id)
        #expect(there.visibility == "scheduled" && there.videoID == "video12345" && there.differences.isEmpty)
        #expect(s.youTube.s.now.requests.dropFirst(asked).allSatisfy { $0.httpMethod == "GET" || $0.url?.host() == "oauth2.googleapis.com" })
        #expect(try await s.engine.short(id) == before)
        s.youTube.s.change { $0.publishAt = "2099-01-02T00:00:00Z" }
        #expect(try await s.engine.onYouTube(id).differences == ["YouTube shows another public time."])
    }

    @Test func aShortFromIdeaToYouTube() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        #expect(try await s.engine.short(id).checks?.words == [.matches])
        let shown = try await s.engine.show(id)
        #expect(shown.approval.channelTitle == "My channel" && shown.approval.aiMark)
        _ = try await s.engine.yes(shown.id)
        try await s.reach(id, .scheduled)
        let end = try await s.engine.short(id), y = s.youTube.s.now
        #expect(end.upload?.videoID == "video12345" && end.upload?.aiMarkConfirmed == true && end.note == nil)
        #expect(y.videos == 1 && y.sessions == 1 && y.body == ["privacy": "private", "ai": "1", "kids": "0"])
        #expect(s.vault.values.now.isEmpty)
        for _ in 0..<500 where s.youTube.s.now.covers == 0 { try await Task.sleep(for: .milliseconds(2)) }
        #expect(s.youTube.s.now.covers == 1)
        // The pass goes only to YouTube, the sign-in only to Google's token address, and no secret is in an address.
        for r in y.requests {
            let token = r.url!.host() == "oauth2.googleapis.com"
            #expect(token || r.url!.host() == "www.googleapis.com")
            #expect((r.value(forHTTPHeaderField: "Authorization") == nil) == token && !r.url!.absoluteString.contains("pass"))
        }
        // Public once its time has passed; still can't be stopped.
        await #expect(throws: StudioError(StudioEngine.onYouTubeText)) { _ = try await s.engine.stop(id) }
        s.clock.change { $0 += 3 * 86_400 }
        #expect(await s.engine.rows().first?.state == .public)
        await s.engine.refreshViews()
        #expect(await s.engine.rows().first?.views == 41)
    }

    @Test func theOwnersYesWorksOnceAndOnlyForWhatWasShown() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), folder = try #require(await s.engine.folder(id))
        func refused(_ edit: () async throws -> Void) async throws {
            let shown = try await s.look(id)
            try await edit()
            await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.yes(shown.id) }
            await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.yes(shown.id) }   // used up
            #expect(try await s.engine.short(id).state == .ready)
        }
        try await refused { _ = try await s.engine.edit(id, title: "Another title") }
        try await refused { _ = try await s.engine.edit(id, publicAt: s.clock.now.addingTimeInterval(9_000)) }
        try await refused { try Data("other video".utf8).write(to: folder.appending(path: "short.mp4")) }
        try await refused { try Data("other cover".utf8).write(to: folder.appending(path: "cover.jpg")) }
        try await refused { s.settings.change { $0.madeForKids = true } }
        try await refused { s.youTube.s.change { $0.channel = "UCtwo" } }
        await #expect(throws: StudioError.self) { _ = try await s.engine.yes(UUID()) }
        #expect(s.youTube.s.now.sessions == 0)
        // Two clicks on the same button: one upload.
        let shown = try await s.look(id)
        async let a = try? s.engine.yes(shown.id); async let b = try? s.engine.yes(shown.id)
        let both = await [a, b].compactMap { $0 }
        #expect(both.count == 1)
        try await s.reach(id, .scheduled)
        #expect(s.youTube.s.now.sessions == 1 && s.youTube.s.now.videos == 1)
    }

    @Test func aReplacedVersionNeedsANewLook() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), folder = try #require(await s.engine.folder(id))
        #expect(try await s.engine.show(id).changed == false)
        func replaced(_ edit: () async throws -> Void) async throws {
            let before = try await s.engine.shownFiles(id), old = try await s.engine.show(id)
            try await edit()
            let now = try await s.engine.show(id), files = try await s.engine.shownFiles(id)
            #expect(now.changed && now.id != old.id)
            #expect(files.video == now.approval.file && files.cover == now.approval.cover)   // the player and cover follow the bytes
            #expect((files != before) == (now.approval.file != old.approval.file || now.approval.cover != old.approval.cover))
            #expect(try await s.engine.show(id).changed)   // showing it again isn't a look
            await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.yes(now.id) }
            #expect(try await s.engine.short(id).state == .ready)
            #expect(try await s.look(id).changed == false)
        }
        try await replaced { try Data("video two".utf8).write(to: folder.appending(path: "short.mp4")) }
        try await replaced { try Data("cover two".utf8).write(to: folder.appending(path: "cover.jpg")) }
        try await replaced { _ = try await s.engine.edit(id, title: "Another title") }
        try await replaced { _ = try await s.engine.edit(id, about: "Another text") }
        try await replaced { _ = try await s.engine.edit(id, publicAt: s.clock.now.addingTimeInterval(9_000)) }
        #expect(s.youTube.s.now.sessions == 0)
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .scheduled)
    }

    @Test func theVideoIsReadInFullOnlyWhenItChangedAndAtTheYes() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), file = try #require(await s.engine.folder(id)).appending(path: "short.mp4")
        let first = try await s.engine.show(id), reads = await s.engine.readsForDisplay
        for _ in 0..<5 { _ = try await s.engine.show(id); _ = try await s.engine.shownFiles(id) }
        #expect(await s.engine.readsForDisplay == reads)
        // Same size, same date, written in place: still noticed.
        let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as! Date
        let h = try FileHandle(forWritingTo: file); try h.write(contentsOf: Data("VIDEO".utf8)); try h.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.yes(first.id) }
        #expect(try await s.engine.show(id).changed)
        #expect(await s.engine.readsForDisplay == reads + 1)
    }

    @Test func theApprovedCopyIsWhatGoesOut() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), shown = try await s.engine.show(id)
        s.youTube.s.change { $0.next = ["off"] }
        _ = try await s.engine.yes(shown.id)
        try await s.reach(id, .problem)
        // Swapped after the click, before the resume: refused, whoever did it.
        try Data("swapped vid".utf8).write(to: s.root.appending(path: "private/\(id)/short.mp4"))
        s.youTube.s.change { $0.offline = false }
        #expect(try await s.engine.short(id).problem?.way == .continueUpload)
        #expect(s.youTube.s.now.videos == 0)
        _ = try await s.engine.carryOn(id)
        _ = try await s.engine.yes(s.engine.show(id).id)   // makes a fresh copy of what is shown now
        try await s.reach(id, .scheduled)
        #expect(s.youTube.s.now.videos == 1)
    }

    @Test(arguments: [["lost"], ["drop", "500", "drop"], ["500"]]) func breaksNeverUploadTwice(_ breaks: [String]) async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.next = breaks }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .scheduled)
        #expect(s.youTube.s.now.videos == 1 && s.youTube.s.now.sessions == 1)
    }

    /// The first Yes arrived although its answer was lost: a second Yes with other values shows what YouTube has, and says so.
    @Test func aSecondYesShowsWhatYouTubeReallyHas() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), first = try await s.engine.short(id), at = try #require(first.publicAt)
        s.youTube.s.change { $0.next = ["lostoff"] }
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .problem)
        _ = try await s.engine.carryOn(id)
        _ = try await s.engine.edit(id, title: "Another title", publicAt: at.addingTimeInterval(86_400))
        s.youTube.s.change { $0.offline = false }
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .scheduled)
        let now = try await s.engine.short(id)
        #expect(s.youTube.s.now.sessions == 1 && now.title == first.title && now.publicAt == at && now.upload?.approval.title == first.title)
        #expect(now.note?.contains("earlier Yes") == true && now.note?.contains("title, public time") == true)
    }

    /// The same when the owner has to say that it is there.
    @Test func whatTheOwnerFoundIsTheFirstVersion() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), first = try await s.engine.short(id)
        s.youTube.s.change { $0.next = ["lostoff"] }
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .problem)
        s.vault.values.change { $0 = [:] }; s.youTube.s.change { $0.offline = false }
        _ = try await s.engine.carryOn(id)
        _ = try await s.engine.edit(id, title: "Another title")
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .problem)
        let now = try await s.engine.settle(id, isThere: true)
        #expect(now.state == .scheduled && now.title == first.title && now.note?.contains("weren't used: title.") == true)
    }

    @Test func aCoverYouTubeRefusedCanBeTriedAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.coverFails = true }
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .scheduled)
        for _ in 0..<500 { if try await s.engine.short(id).upload?.coverDone != nil { break }; try await Task.sleep(for: .milliseconds(2)) }
        #expect(try await s.engine.short(id).upload?.coverDone == false)
        let again = try await s.engine.setCover(id)
        #expect(again.note?.components(separatedBy: "its own cover").count == 2)   // said once
        s.youTube.s.change { $0.coverFails = false }
        let now = try await s.engine.setCover(id)
        #expect(now.upload?.coverDone == true && now.note == nil && s.youTube.s.now.covers == 1)
    }

    @Test func aClipThatCantBeSavedLeavesTheOldOne() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.atClips(), fm = FileManager.default, folder = try #require(await s.engine.folder(id))
        let old = try #require(try await s.engine.add([s.file("1.mp4", "clip 1")], to: id, clip: 0).clips[0])
        let before = Set(try fm.contentsOfDirectory(atPath: folder.path)), file = folder.appending(path: Short.fileName).path
        try fm.setAttributes([.immutable: true], ofItemAtPath: file)   // it can be read and not replaced
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: file) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.add([s.file("2.mp4", "clip 2")], to: id, clip: 0) }
        #expect(try await s.engine.short(id).clips[0] == old)
        #expect(Set(try fm.contentsOfDirectory(atPath: folder.path)).filter { !$0.hasPrefix(".partial") } == before)
        try fm.setAttributes([.immutable: false], ofItemAtPath: file)
        let new = try await s.engine.add([s.file("3.mp4", "clip 3")], to: id, clip: 0)
        #expect(new.clips[0] != old && !fm.fileExists(atPath: folder.appending(path: old.file).path))
    }

    @Test func theEndCardSpeaksTheLanguageOfTheShort() throws {
        func end(_ language: String) throws -> StudioProject.EndCard {
            var s = Short(app: "Example", topic: "T", look: "", language: language); s.icon = "icon.jpg"
            return try #require(StudioEngine.project(s).end)
        }
        #expect(try end("en-GB").line == "On the App Store" && end("nl-NL").note == "Link on my channel")
        #expect(try end("de-DE").line == "Im App Store" && end("es-MX").note == "Enlace en mi canal")
        for l in ["de-DE", "es-ES", "es-MX", "fr-FR", "it-IT", "ja-JP", "ko-KR", "pt-BR", "zh-CN"] {
            #expect(try end(l).line != end("en-US").line && end(l).note != end("en-US").note && end(l).line.contains("App Store"))
        }
    }

    @Test func joinedEmojiStayWhole() {
        #expect(StudioScript.clean("A 👩‍💻\u{7}\nday", 100) == "A 👩‍💻 day")
    }

    @Test func aRestartDuringAnUploadAsksAgainAndNeverRepeats() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.next = ["off"] }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        // As if the app had died in the middle.
        let folder = try #require(await s.engine.folder(id))
        var dead = try ShortFile.read(folder); dead.state = .uploading; dead.problem = nil; dead.upload?.unknown = nil; dead.updated += 1; try ShortFile.write(dead, folder)
        try await s.settle()
        var row = try #require(await s.index.rows().first); row.state = .uploading; row.updated += 2; await s.index.put(row)
        s.youTube.s.change { $0.offline = false; $0.got = $0.total; $0.videos = 1 }   // it had arrived after all
        let e = try await s.reopened()
        #expect(try await e.short(id).problem?.way == .continueUpload)
        _ = try await e.carryOn(id)
        _ = try await e.yes(e.show(id).id)
        try await s.reach(id, .scheduled, e)
        #expect(s.youTube.s.now.videos == 1 && s.youTube.s.now.sessions == 1)
    }

    @Test func quittingBetweenClickAndSendAsksAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), folder = try #require(await s.engine.folder(id))
        try await s.settle()
        var x = try ShortFile.read(folder); x.state = .approved; try ShortFile.write(x, folder)
        var row = try #require(await s.index.rows().first); row.state = .approved; row.updated += 1; await s.index.put(row)
        let e = try await s.reopened()
        #expect(try await e.short(id).state == .ready)
        #expect(s.youTube.s.now.sessions == 0)
    }

    @Test func startedWithoutAnAddressIsNeverRepeatedByItself() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.next = ["off"] }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        s.vault.values.change { $0 = [:] }
        s.youTube.s.change { $0.offline = false }
        _ = try await s.engine.carryOn(id)
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        #expect(try await s.engine.short(id).problem?.way == .lookOnYouTube)
        #expect(s.youTube.s.now.sessions == 1)
        await #expect(throws: StudioError.self) { _ = try await s.engine.carryOn(id) }
        // Only the owner can say it isn't there.
        #expect(try await s.engine.settle(id, isThere: false).state == .ready)
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .scheduled)
    }

    @Test func aLostAddressLooksThroughTheChannelFirst() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.gone = true; $0.found = true }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .scheduled)
        #expect(try await s.engine.short(id).note?.contains("AI mark") == true)
    }

    @Test func stopWhileOfflineSaysItMayBeThere() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.next = ["off"] }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        let stopped = try await s.engine.stop(id)
        #expect(stopped?.state == .stopped && stopped?.note == StudioEngine.maybeText)
        s.youTube.s.change { $0.offline = false; $0.got = $0.total }
        let e = try await s.reopened()   // the connection is back: asked again, found
        try await s.reach(id, .scheduled, e)
        #expect(s.youTube.s.now.sessions == 1)
    }

    @Test func aPassedTimeEndsTheUpload() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        _ = try await s.engine.edit(id, publicAt: s.clock.now.addingTimeInterval(3_600))
        s.youTube.s.change { $0.next = ["off"] }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        s.youTube.s.change { $0.offline = false }
        s.clock.change { $0 += 3_000 }
        _ = try await s.engine.carryOn(id)
        // The old time can't be approved any more; the page gets the next free one, and the old address is dropped.
        let shown = try await s.look(id)
        #expect(shown.approval.publicAt > s.clock.now.addingTimeInterval(StudioRules.leadTime))
        _ = try await s.engine.yes(shown.id)
        try await s.reach(id, .scheduled)
        #expect(s.youTube.s.now.sessions == 2 && s.youTube.s.now.videos == 1)
    }

    /// The whole video arrived, its answer was lost, and the public time came close: it is never sent a second time.
    @Test func aLostAnswerNearThePublicTimeNeverUploadsTwice() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), clock = s.clock
        _ = try await s.engine.edit(id, publicAt: clock.now.addingTimeInterval(3_600))
        s.youTube.s.change { $0.next = ["lostoff"]; $0.during = { clock.change { $0 += 3_000 } } }
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .problem)
        let x = try await s.engine.short(id)
        #expect(x.problem?.way == .continueUpload && x.problem?.text.contains(StudioEngine.maybeText) == true)
        #expect(x.upload?.unknown == true && s.vault.values.now[id] != nil)
        s.youTube.s.change { $0.offline = false; $0.during = nil }
        // Asked again by itself or by the owner's next Yes: both find it.
        if (try? await s.engine.carryOn(id)) != nil, let again = try? await s.look(id) { _ = try? await s.engine.yes(again.id) }
        try await s.reach(id, .scheduled)
        #expect(s.youTube.s.now.sessions == 1 && s.youTube.s.now.videos == 1)
    }

    @Test func onlyAClearAnswerDropsTheAddressNearThePublicTime() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), clock = s.clock
        _ = try await s.engine.edit(id, publicAt: clock.now.addingTimeInterval(3_600))
        s.youTube.s.change { $0.next = ["drop"]; $0.during = { clock.change { $0 += 3_000 } } }
        _ = try await s.engine.yes(s.look(id).id)
        try await s.reach(id, .problem)
        let x = try await s.engine.short(id)
        #expect(x.problem?.way == .newTime && x.upload == nil && s.vault.values.now.isEmpty)
    }

    @Test func foreignUploadAddressesAreRefused() async throws {
        for bad in ["https://evil.example/upload/youtube/v3/videos?upload_id=1", "http://www.googleapis.com/upload/youtube/v3/videos", "https://www.googleapis.com.evil.example/upload/youtube/v3/videos",
                    "https://www.googleapis.com/other", "https://x\u{40}www.googleapis.com/upload/youtube/v3/videos", "https://www.googleapis.com/upload/youtube/v3/videos/../../x"] {
            #expect(!YouTubeClient.isUploadAddress(URL(string: bad)))
        }
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.location = "https://evil.example/upload/youtube/v3/videos" }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        #expect(!s.youTube.s.now.requests.contains { $0.url?.host() == "evil.example" } && s.vault.values.now.isEmpty)
        #expect(try await s.engine.short(id).problem?.text.contains("Nothing was uploaded") == true)
    }

    @Test func withoutRightsOrSignInItCanOnlyBeSaved() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.youTube.s.change { $0.scope = "https://www.googleapis.com/auth/youtube.readonly" }
        await #expect(throws: StudioError.self) { _ = try await s.engine.show(id) }
        #expect(await s.engine.publishProblem(id)?.contains("youtube.upload") == true)
        s.vault.refuses.change { $0 = true }
        #expect(try await s.engine.save(id).state == .saved)
        #expect(try await s.engine.carryOn(id).state == .ready)   // "Back"
    }

    @Test func noKeychainNoUpload() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready()
        s.vault.refuses.change { $0 = true }
        _ = try await s.engine.yes(s.engine.show(id).id)
        try await s.reach(id, .problem)
        #expect(s.youTube.s.now.videos == 0 && s.youTube.s.now.got == 0)
    }

    // MARK: Files

    @Test func refusedFilesAreSaidAndRemoved() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.atClips(), folder = try #require(await s.engine.folder(id))
        try FileManager.default.createSymbolicLink(at: s.root.appending(path: "in/link.mp4"), withDestinationURL: s.file("real.mp4", "clip"))
        let r = try await s.engine.add([s.file("x.mp4", "bad"), s.file("p2.png", "pic"), s.file("j.mp4", "long"), s.file("t.txt", "clip"), s.root.appending(path: "in/link.mp4"), s.file("ok.mp4", "clip ok")], to: id)
        #expect(r.refused.count == 5 && r.clipsArrived == 1 && r.refused.contains { $0.contains("x.mp4") } && !r.refused.contains { $0.contains("raw-") })
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("raw-") || $0.hasPrefix("clip-") }
        #expect(left.count == 2)
        await #expect(throws: StudioError.self) { _ = try await s.engine.useClips(id, r.clips.compactMap { $0?.picture }) }
    }

    @Test func aDownloadIsPickedUpOnce() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.clock.change { $0 = .now - 60 }
        let id = try await s.atClips(), other = try await s.atClips()
        _ = try await s.engine.siteOpened(id)
        let since = try #require(try await s.engine.short(id).openedSite), downloads = s.root.appending(path: "in")
        let one = try s.file("one.mp4", "clip one"), bad = try s.file("two.mp4", "bad")
        func new(_ e: StudioEngine) async -> [String] {
            StudioPickup.newFiles(in: downloads, since: since, known: [], taken: await e.takenFiles(since: since)).map(\.lastPathComponent).filter { $0.hasSuffix("mp4") }.sorted()
        }
        #expect(await new(s.engine) == ["one.mp4", "two.mp4"])
        _ = try await s.engine.add(StudioPickup.newFiles(in: downloads, since: since, known: []).filter { [one, bad].map(\.lastPathComponent).contains($0.lastPathComponent) }, to: id)
        #expect(await new(s.engine).isEmpty)
        _ = try await s.engine.removeClip(id, 0)
        #expect(await new(s.engine).isEmpty)   // after Remove
        let e = try await s.reopened()
        #expect(await new(e).isEmpty)          // after a restart, also for another Short
        #expect(try await e.short(other).clipsArrived == 0)
        // The same name with other content is a new file, and the owner can still hand the old one in by hand.
        try FileManager.default.removeItem(at: one); _ = try s.file("one.mp4", "clip one, made again")
        #expect(await new(e) == ["one.mp4"])
        #expect(try await e.add([s.file("one.mp4", "clip")], to: id).clipsArrived == 1)
    }

    @Test func clipsCanBeRemovedSwappedAndMadeAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.atClips()
        var r = try await s.engine.add((1...4).map { try s.file("\($0).mp4", "clip \($0)") }, to: id)
        let first = r.clips
        r = try await s.engine.swapClips(id, 0, 1)
        #expect(r.clips[0] == first[1] && r.clips[1] == first[0])
        await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.useClips(id, first.compactMap { $0?.picture }) }
        r = try await s.engine.removeClip(id, 2)
        #expect(r.clipsMissing == [2])
        r = try await s.engine.add([s.file("5.mp4", "clip 5")], to: id)
        _ = try await s.engine.useClips(id, r.clips.compactMap { $0?.picture })
        try await s.reach(id, .ready)
        r = try await s.engine.redoClip(id, 3)
        #expect(r.state == .clips && r.clipsMissing == [3] && r.clipsArrived == 3)
        // The old clip stays until the new one is here, or is taken back.
        let folder = try #require(await s.engine.folder(id)), old = try #require(r.kept)
        func there() -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: old.file).path) && FileManager.default.fileExists(atPath: folder.appending(path: old.picture).path) }
        #expect(there())
        await #expect(throws: StudioError.self) { _ = try await s.engine.removeClip(id, 0) }
        r = try await s.engine.keepOld(id)
        #expect(r.clips[3] == old && r.redo == nil && r.kept == nil)
        try await s.reach(id, .ready)
        await #expect(throws: StudioError.self) { _ = try await s.engine.keepOld(id) }
        r = try await s.engine.redoClip(id, 3)
        r = try await s.engine.add([s.file("6.mp4", "clip 6")], to: id)
        #expect(r.kept == nil && !there())
        _ = try await s.engine.useClips(id, r.clips.compactMap { $0?.picture })
        try await s.reach(id, .ready)
        _ = try await s.engine.setPicture(id, s.file("screen.png", "pic"))
        try await s.reach(id, .ready)
        #expect(s.helper.runs.now == 4)
    }

    @Test func aRecordingOfTheAppIsKeptMovedAndTakenOut() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.ready(), folder = try #require(await s.engine.folder(id))
        func there(_ n: String?) -> Bool { n.map { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) } ?? false }
        var r = try await s.engine.setPicture(id, s.file("app.mov", "film"), clip: 1, word: "", until: 2)
        let screen = try #require(r.screen)
        #expect(there(screen.video) && there(screen.picture) && screen.word == nil && screen.until == 2)
        try await s.reach(id, .ready)
        let p = try StudioEngine.project(try await s.engine.short(id))
        #expect(p.clips.map { $0.screen?.video != nil } == [false, true, true, false] && p.clips[2].screen?.goesOn == true && p.clips[1].screen?.goesOn == nil)
        await #expect(throws: StudioError.self) { _ = try await s.engine.moveScreen(id, clip: 2, word: "", until: 1) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.moveScreen(id, clip: 1, word: "", start: 900) }
        r = try await s.engine.moveScreen(id, clip: 3, word: "")
        #expect(r.screen?.clip == 3 && r.screen?.until == nil && r.screen?.video == screen.video && r.state == .finishing)
        try await s.reach(id, .ready)
        let runs = s.helper.runs.now
        #expect(try await s.engine.moveScreen(id, clip: 3, word: "").state == .ready && s.helper.runs.now == runs)   // nothing new, nothing made again
        r = try await s.engine.removeScreen(id)
        #expect(r.screen == nil && !there(screen.video))
        try await s.reach(id, .ready)
    }

    @Test func anAppDemoShowsItInTheMiddle() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.idea()
        _ = try await s.engine.setIdea(id, kind: .demo)
        let r = try await s.engine.setPicture(id, s.file("app.mp4", "film"))
        #expect(r.screen?.clip == 1 && r.screen?.until == 2 && r.screen?.word == nil && r.taken?.count == 1)
        var bad = r; bad.screen?.until = 0
        #expect(!bad.isSane)
        bad = r; bad.screen?.video = "../x.mp4"
        #expect(!bad.isSane)
    }

    @Test func aShortFileFromOutsideIsChecked() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.idea(), folder = try #require(await s.engine.folder(id))
        var x = try ShortFile.read(folder); x.picture = "../../other.jpg"; try ShortFile.write(x, folder)
        await #expect(throws: StudioError.self) { _ = try await s.engine.short(id) }
        #expect(await s.engine.safeFile(id, "../x.jpg") == nil)
        #expect(await s.engine.safeFile(id, "raw-1.mp4") == nil)
    }

    // MARK: Stop, restart, folders

    @Test func everyStateBeforeYouTubeStopsAndContinues() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.wait.change { $0 = "Low Power Mode is on." }
        for (id, state) in [(try await s.idea(), ShortState.idea), (try await s.atClips(), .clips), (try await s.atFinishing(), .finishing)] {
            #expect(try await s.engine.stop(id)?.state == .stopped)
            #expect(try await s.engine.carryOn(id).state == state)
        }
    }

    @Test func aRestartCarriesOnWithFinishingOnly() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let other = try await s.atClips()
        // Everything that needs the helper waits for the one before, so the hold starts only now.
        let id = try await s.atClips()
        let r = try await s.engine.add((1...4).map { try s.file("\($0).mp4", "clip \($0)") }, to: id)
        s.helper.holds.change { $0 = true }
        _ = try await s.engine.useClips(id, r.clips.compactMap { $0?.picture })
        s.helper.holds.change { $0 = false }
        let e = try await s.reopened()
        try await s.reach(id, .ready, e)
        #expect(try await e.short(other).state == .clips)
    }

    @Test func aHelperProblemIsSaidAndCanBeTriedAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.helper.problem.change { $0 = "No room." }
        let id = try await s.atFinishing()
        try await s.reach(id, .problem)
        #expect(try await s.engine.short(id).problem == .init(text: "No room.", way: .finishAgain))
        s.helper.problem.change { $0 = nil }
        _ = try await s.engine.carryOn(id)
        try await s.reach(id, .ready)
    }

    @Test func finishingWaitsForACoolMacUnlessHurried() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.wait.change { $0 = "Low Power Mode is on." }
        let id = try await s.atFinishing()
        #expect(await s.engine.waiting(id) == "Low Power Mode is on." && s.helper.runs.now == 0)
        try await s.engine.finishNow(id)
        try await s.reach(id, .ready)
    }

    @Test func aMissingFolderKeepsItsRowAndStopCountsLater() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.atClips(), folder = try #require(await s.engine.folder(id)), away = s.root.appending(path: "away")
        try FileManager.default.moveItem(at: folder, to: away)
        await #expect(throws: StudioError(StudioEngine.missingText)) { _ = try await s.engine.short(id) }
        #expect(await s.engine.rows().first?.missing == true)
        s.clock.change { $0 += 60 }
        #expect(try await s.engine.stop(id) == nil)
        #expect(try await s.engine.found(away).state == .stopped)
        #expect(try await s.engine.carryOn(id).state == .clips)
    }

    @Test func removingFromTheListKeepsTheFilesAndNeverTrapsAShort() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.atClips(), folder = try #require(await s.engine.folder(id))
        // Unfinished: Stop first.
        await #expect(throws: StudioError("Stop it first.")) { try await s.engine.removeFromList(id) }
        _ = try await s.engine.stop(id)
        s.clock.change { $0 += 60 }
        try await s.engine.removeFromList(id)
        #expect(await s.engine.rows().isEmpty && FileManager.default.fileExists(atPath: folder.path))
        #expect(try await s.engine.found(folder).state == .stopped)
        #expect(await s.engine.rows().map(\.id) == [id])
        // Carried on after being removed: it is listed again.
        try await s.engine.removeFromList(id)
        _ = try await s.engine.carryOn(id)
        #expect(await s.engine.rows().map(\.id) == [id])
        // Folder gone, never stopped: one click is enough.
        try FileManager.default.moveItem(at: folder, to: s.root.appending(path: "gone"))
        await #expect(throws: StudioError(StudioEngine.missingText)) { _ = try await s.engine.short(id) }
        try await s.engine.removeFromList(id)
        #expect(await s.engine.rows().isEmpty)
    }

    @Test func theSameShortInTwoPlacesAndANewFolderSetting() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.idea(), folder = try #require(await s.engine.folder(id)), copy = s.root.appending(path: "copy")
        try FileManager.default.copyItem(at: folder, to: copy)
        await #expect(throws: StudioError.self) { _ = try await s.engine.found(copy) }
        s.settings.change { $0.root = s.root.appending(path: "Elsewhere") }
        #expect(await s.engine.folder(id) == folder)
        let next = try await s.idea()
        #expect(await s.engine.folder(next)?.path.contains("Elsewhere") == true)
        // A restored database without the row: the folder brings it back.
        let e = s.fresh(FakeIndex()); try await e.open()
        #expect(try await e.found(folder).id == id)
    }

    @Test func switchedOffNothingStarts() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        s.helper.holds.change { $0 = true }
        let id = try await s.atFinishing()
        for _ in 0..<500 where s.helper.runs.now == 0 { try await Task.sleep(for: .milliseconds(2)) }
        await s.engine.close()
        s.helper.holds.change { $0 = false }
        try await Task.sleep(for: .milliseconds(30))
        #expect(s.helper.runs.now == 1)
        #expect(try await s.engine.short(id).state == .finishing)
        try await s.engine.open()
        try await s.reach(id, .ready)
    }

    @Test func rulesForWordsAndOldFiles() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.engine.open()
        let id = try await s.idea()
        await #expect(throws: StudioError.self) { _ = try await s.engine.edit(id, title: "neverword") }
        await #expect(throws: StudioError.self) { _ = try await s.engine.edit(id, title: "a < b") }
        await #expect(throws: StudioError.self) { _ = try await s.engine.setScript(id, StudioScript(title: "", lines: ["neverword", "b", "c", "d"])!) }
        #expect(try await s.engine.setScript(id, StudioScript(title: "T", lines: ["This cures your disease", "b", "c", "d"])!).warnings.count == 1)
        _ = try await s.engine.stop(id)
        #expect(await s.engine.oldOnes().isEmpty)
        s.clock.change { $0 += 31 * 86_400 }
        #expect(await s.engine.oldOnes().map(\.id) == [id])
    }
}

@Suite struct StudioRuleTests {
    @Test func postingTimes() throws {
        var c = Calendar(identifier: .gregorian); c.timeZone = try #require(TimeZone(identifier: "UTC"))
        let monday = try #require(c.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 18, minute: 30)))
        let plan = PostingPlan(days: [2, 6, 99], minute: 19 * 60)   // Monday and Friday, 19:00
        let friday = try #require(c.date(from: DateComponents(year: 2027, month: 1, day: 8, hour: 19)))
        #expect(plan.next(after: monday, taken: [], calendar: c) == friday)   // today is less than an hour away
        #expect(plan.next(after: monday, taken: [friday.addingTimeInterval(600)], calendar: c) == friday.addingTimeInterval(3 * 86_400))
        #expect(PostingPlan(days: [], minute: 0).next(after: monday, taken: []) == nil)
    }

    @Test func anEmptyFormIsNotAScript() {
        func written(_ title: String, _ lines: [String]) -> Bool { StudioScript(title: title, lines: lines)?.isWritten ?? false }
        let good = ["Watch this count.", "I put it down.", "It adds one each time.", "Try the app today."]
        #expect(written("A title", good) && !written("…", good) && !written("", good))
        #expect(!written("A title", ["…"] + good.dropFirst()) && !written("A title", good.dropLast() + ["Example"]))
        #expect(written("数を数える", Array(repeating: "カメラが回数を数えます。", count: 4)))
    }

    @Test func scriptsFromAnAnswer() {
        let s = StudioScript(answer: "Sure!\n```json\n{\"title\": \"<b>Hi\", \"lines\": [\"a\\u0007\", \" \", \"b\", \"c\", \"d\"]}\n```")
        #expect(s?.title == "bHi" && s?.lines == ["a", "b", "c", "d"])
        // One line per clip, never more or fewer: the price of a Short counts on it.
        for n in [0, 1, 3, 5, 12] { #expect(StudioScript(title: "T", lines: Array(repeating: "x", count: n)) == nil, "\(n)") }
        #expect(StudioScript(answer: "no json") == nil && StudioScript(answer: "{\"lines\": []}") == nil)
        #expect(StudioRules.healthWarning(["It shows your steps."]) == nil && StudioRules.healthWarning(["Ask your Doctor"]) != nil && StudioRules.healthWarning(["A secure app"]) == nil)
        #expect(StudioEngine.middleWord("One two three four five six") == "four" && StudioEngine.middleWord("a b") == nil)
    }

    @Test func websiteTexts() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/HmunmawiApp/Resources/studio-sites.json")
        let sites = try StudioSites(data: Data(contentsOf: file))
        var s = Short(app: "Example", topic: "T", look: "A park {line}", language: "en-US"); s.lines = [.init(text: "Hello {look}"), .init(text: "Bye")]
        #expect(sites.clip(s, 0)?.contains("“Hello {look}”") == true && sites.clip(s, 2) == nil)   // the user's words are never filled in
        #expect(sites.picture(s).contains("A park {line}") && sites.allClips(s).contains("Clip 2: “Bye”") && sites.allClips(s).contains("2 separate"))
        #expect(sites.credits(site: "flow") == 96 && sites.credits(site: "other") == nil && sites.site("flow")?.pricesFrom != nil)
    }

    @Test func pickupTakesOnlyNewPicturesAndVideos() throws {
        let d = try SyntheticMedia.folder(); defer { try? FileManager.default.removeItem(at: d) }
        for n in ["a.mp4", "b.png", "c.zip", "d.mp4.crdownload", ".e.mp4"] { try Data("x".utf8).write(to: d.appending(path: n)) }
        try FileManager.default.createSymbolicLink(at: d.appending(path: "l.mp4"), withDestinationURL: d.appending(path: "a.mp4"))
        #expect(Set(StudioPickup.newFiles(in: d, since: .now - 60, known: []).map(\.lastPathComponent)) == ["a.mp4", "b.png"])
        #expect(StudioPickup.newFiles(in: d, since: .now + 60, known: []).isEmpty)
        #expect(StudioPickup.newFiles(in: d, since: .now - 60, known: Set(StudioPickup.newFiles(in: d, since: .now - 60, known: []).map(\.path))).isEmpty)
    }
}
