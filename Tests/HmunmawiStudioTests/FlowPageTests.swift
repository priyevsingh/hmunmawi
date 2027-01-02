import Foundation
import Testing
@testable import HmunmawiStudio

private let one = "11111111-aaaa-4bbb-8ccc-000000000001", two = "11111111-aaaa-4bbb-8ccc-000000000002", three = "11111111-aaaa-4bbb-8ccc-000000000003"
private let account = "Google Account: Sam Example (sam@example.com)"
private let project = "https://flow.google.com/u/1/project/aaaaaaaa-1111-2222-3333-444444444444"

private func view(_ labels: [(String, String)] = [], media: [String] = [], text: String = "", dialogs: [String] = [], asks: [FlowView.Ask] = [], url: String = project, account who: String = account) -> FlowView {
    .init(url: url, account: who, text: text, items: labels.enumerated().map { .init(i: $0.offset, role: $0.element.0, label: $0.element.1, aria: false, on: true, checked: nil) },
          tiles: media.map { .init(menu: 0, sources: $0.isEmpty ? [] : ["https://example.com/media/\($0)?sig=\(UUID().uuidString)"]) }, dialogs: dialogs, asks: asks)
}
private func attempt(_ count: Int = 2, before: [String] = [one], started: Date = .now) -> FlowAttempt {
    .init(short: "s", part: FlowAttempt.allClips, count: count, account: "m", project: project, started: started, before: before, failuresBefore: 0, balance: 500, expected: 96, print: "p")
}

@Suite struct FlowPageTests {
    @Test func onlyWholeNamesCount() {
        #expect(FlowName.isExactly("download Download", "Download") && FlowName.isExactly(" Start  generation ", "Start generation"))
        #expect(!FlowName.isExactly("Download all", "Download") && !FlowName.isExactly("Don't Download", "Download") && !FlowName.isExactly("x Download", "Download", aria: true))
        #expect(view([("button", "More options"), ("button", "More options")]).item(.moreOptions) == nil)   // two: not clear which
        #expect(view([("button", "Download")]).item(.download) == nil)                                       // a menu entry is wanted
    }

    @Test func checkingCanNeverStartAddOrAgree() throws {
        let paid: [FlowTarget] = [.startGeneration] + FlowName.agree.map { .creditsOK($0) }
        let free: [FlowTarget] = [.accountDetails, .moreOptions, .download, .quality(FlowName.clipHD), .quality(FlowName.clipPlain)]
        let steps: [FlowTarget] = [.addIngredients, .uploadMedia, .asset("studio-00.jpg"), .addToPrompt, .clearPrompt, .agentSwitch]
        for t in paid {
            for gate in [FlowGate.look, .prepare] {
                #expect(!gate.permits(t, label: t.name, aria: true))
                #expect(throws: StudioError.self) { try gate.take(t) }
            }
        }
        for t in free { #expect(FlowGate.look.permits(t, label: t.name, aria: true) && FlowGate.prepare.permits(t, label: t.name, aria: true)) }
        for t in steps { #expect(!FlowGate.look.permits(t, label: t.name, aria: true) && FlowGate.prepare.permits(t, label: t.name, aria: true), "\(t)") }
        // A name made up to look free is refused by its words.
        for bad in ["4K Upscaled 50 credits", "Generate", "Start generation", "Buy credits"] { #expect(!FlowGate.look.permits(.quality(bad), label: bad, aria: true)) }
        #expect(!FlowGate.look.permits(.download, label: "Start generation", aria: true))
    }

    @Test func aTicketPaysForOnePress() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)/attempts.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let ledger = FlowLedger(file: file), a = attempt(), ticket = try ledger.begin(a), gate = FlowGate.spend(ticket)
        #expect(try FlowLedger(file: file).open() == [a])                       // on disk before anything is pressed
        #expect(ticket.isUnused && gate.permits(.startGeneration, label: "Start generation", aria: true) && !gate.permits(.download, label: "Download", aria: true))
        try gate.take(.startGeneration)
        #expect(!ticket.isUnused)
        #expect(throws: StudioError.self) { try gate.take(.startGeneration) }
        #expect(throws: StudioError.self) { _ = try ledger.begin(attempt()) }   // one at a time
        // After a restart: never started again, Flow's own question answered once.
        let later = FlowGate.spend(FlowLedger(file: file).later(a))
        #expect(throws: StudioError.self) { try later.take(.startGeneration) }
        try later.take(.creditsOK("Approve"))
        #expect(throws: StudioError.self) { try later.take(.creditsOK("Approve")) }
        #expect(throws: StudioError.self) { try gate.take(.creditsOK("Approve")) }
        try ledger.end(a.id, .done)
        _ = try ledger.begin(attempt())
    }

    @Test func aBrokenRecordStopsEverything() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("{".utf8).write(to: file)
        #expect(throws: StudioError.self) { _ = try FlowLedger(file: file).begin(attempt()) }
        #expect(throws: StudioError.self) { _ = try FlowLedger(file: URL(fileURLWithPath: "/dev/null/x/attempts.json")).begin(attempt()) }
    }

    @Test func onlyNewMediaInTheRightNumberCounts() {
        let old = Date.now.addingTimeInterval(-300), veryOld = Date.now.addingTimeInterval(-3_600)
        #expect(attempt().verdict(view(media: [two, three, one])) == .ready([two, three]))
        #expect(attempt().verdict(view(media: [two, two, one])) == .working(nil))
        #expect(attempt().verdict(view(media: [two, three, one], text: "a\n45%\nb")) == .working(45))
        #expect(attempt().verdict(view(media: [two, three, one], text: "save 45% now")) == .ready([two, three]))
        #expect(attempt().verdict(view(media: ["", one])) == .working(nil))                          // not drawn yet
        #expect(attempt(started: old).verdict(view(media: [one])) == .nothing)
        guard case .stop = attempt(1).verdict(view(media: [two, three, one])) else { Issue.record("too many"); return }
        guard case .stop = attempt(started: veryOld).verdict(view(media: [two, one])) else { Issue.record("too few"); return }
        guard case .stop = attempt().verdict(view(media: [one], text: "Generation failed")) else { Issue.record("failed"); return }
    }

    @Test func mediaIsToldApartByItsOwnId() {
        #expect(FlowMedia.id(["https://a.example/x/\(one)/v.mp4?s=\(two)"], project: nil) == one)
        #expect(FlowMedia.id(["/project/\(two)/edit/\(one)"], project: two) == one)
        #expect(FlowMedia.id(["https://a.example/get?name=\(one)&s=abc"], project: nil) == one)
        #expect(FlowMedia.id(["blob:https://flow.google.com/\(one)"], project: nil) == nil)
        #expect(FlowMedia.id(["https://a.example/AbCdEfGhIjKlMnOpQrStUvWxYz0=w200"], project: nil) == "AbCdEfGhIjKlMnOpQrStUvWxYz0")
        #expect(FlowMedia.id(["https://a.example/pic.jpg"], project: nil) == nil)
    }

    @Test func creditsAreReadOrNot() throws {
        var c = Calendar(identifier: .gregorian); c.timeZone = .gmt
        let now = Date(timeIntervalSince1970: 1_798_800_000)   // 1 January 2027
        let b = try #require(FlowBalance.read("bolt\n954 Google Flow credits\nResets on 28 Jan at 14:22", now: now, calendar: c))
        let at = try #require(b.resets)
        #expect(b.credits == 954 && c.dateComponents([.year, .month, .day, .hour, .minute], from: at) == DateComponents(year: 2027, month: 1, day: 28, hour: 14, minute: 22))
        for (t, n) in [("1,050 Google Flow credits", 1050), ("12.500 Google Flow credits", 12_500), ("1\u{202F}050 Google Flow credits", 1050), ("0 Google Flow credits", 0)] { #expect(FlowBalance.read(t)?.credits == n) }
        for bad in ["", "Google Flow credits", "Get 500 Google Flow credits", "1.5 Google Flow credits", "9 Google Flow credits\n8 Google Flow credits"] { #expect(FlowBalance.read(bad) == nil, "\(bad)") }
        #expect(FlowBalance.read("9 Google Flow credits\nResets soon")?.resets == nil)
    }

    @Test func whatOnlyTheOwnerAnswersStops() throws {
        let mark = try #require(FlowIdentity(label: account)).mark
        func block(_ v: FlowView) -> FlowBlock? { FlowBlock.of(v, mark: mark, project: project) }
        #expect(block(view()) == nil)
        #expect(block(view(account: "Google Account: Sam Example (other@example.com)")) == .otherAccount)
        #expect(block(view(account: "")) == .noAccount && block(view([("button", "Sign in")], account: "")) == .signIn)
        #expect(block(view(url: "https://accounts.google.com/x")) == .signIn && block(view(url: "https://flow.google.com/u/1/")) == .elsewhere && block(view(url: "https://example.com/")) == .elsewhere)
        #expect(block(view(dialogs: ["Upgrade to get more credits"])) == .purchase && block(view(dialogs: ["New terms. I agree"])) == .consent && block(view(dialogs: ["What's new"])) == .question)
        var robot = view(); robot.robotCheck = true
        #expect(block(robot) == .robotCheck)
        let who = try #require(FlowIdentity(label: account))
        #expect(who.name == "Sam Example" && !who.mark.contains("sam") && FlowIdentity(label: "Google Account: sam@example.com")?.name == "this account")
    }

    @Test func creditsAreAllowedOnlyUpToWhatWasExpected() {
        func decide(_ text: String) -> FlowAsk { FlowAsk.decide(view(asks: [.init(i: 0, label: "Approve", text: text)]), expected: 96) }
        guard case .allow = decide("This uses 96 credits. Approve") else { Issue.record("fits"); return }
        for bad in ["This uses 97 credits", "This uses some credits", "Buy 50 credits", "4 x 24 credits, 480 Flow credits in all"] { guard case .stop = decide(bad) else { Issue.record("\(bad)"); return } }
        #expect(decide("Allow the microphone?") == .none)
    }

    @Test func placesOnTheScreen() {
        let s = FlowSpot(x: 100, y: 50, innerWidth: 1_000, innerHeight: 600, outerWidth: 1_300, outerHeight: 700, screenX: 20, screenY: 30)
        #expect(FlowGeometry.points(s, areas: []) == [CGPoint(x: 420, y: 180)])                                                 // the sidebar is part of the difference
        #expect(FlowGeometry.points(s, areas: [CGRect(x: 320, y: 130, width: 1_000, height: 600)]) == [CGPoint(x: 420, y: 180)])  // both ways agree
        #expect(FlowGeometry.points(s, areas: [CGRect(x: 320, y: 130, width: 1_500, height: 900)]).first == CGPoint(x: 470, y: 205)) // zoomed to 150%
        #expect(FlowGeometry.points(s, areas: [CGRect(x: 320, y: 80, width: 1_000, height: 650)]).contains(CGPoint(x: 420, y: 180)))  // reaches under the toolbar
        var out = s; out.y = 700
        #expect(FlowGeometry.points(out, areas: []).isEmpty)
        #expect(FlowHit.isOn("Start generation", [.init(role: "AXImage", names: []), .init(role: "AXButton", names: ["Start generation"]), .init(role: "AXGroup", names: [])]))
        #expect(!FlowHit.isOn("Start generation", [.init(role: "AXButton", names: ["Clear prompt"]), .init(role: "AXButton", names: ["Start generation"])]))
        #expect(!FlowHit.isOn("Download", [.init(role: "AXStaticText", names: ["Download"])]))
        #expect(FlowHit.isOn("1080p Upscaled", [.init(role: "AXMenuItem", names: ["1080pUpscaled"])]))
    }

    @Test func theOwnersHandsComeFirst() {
        #expect(FlowCalm.isBusy(idle: 0.1, ours: nil) && FlowCalm.isBusy(idle: 0.1, ours: 5) && !FlowCalm.isBusy(idle: 0.4, ours: 0.3) && !FlowCalm.isBusy(idle: 10, ours: nil))
    }

    @Test func clipsGoToTheLineTheySay() {
        #expect(FlowOrder.places([[0.1, 0.95], [0.97, 0.2]]).map { $0.places == [1, 0] && $0.sure } == true)
        #expect(FlowOrder.places([[0.7, 0.1], [0.1, 0.95]])?.sure == false)
        #expect(FlowOrder.places([[0.95, 0.1], [0.95, 0.1]]) == nil && FlowOrder.places([[0.8, 0.75], [0.1, 0.9]]) == nil && FlowOrder.places([[], []]) == nil)
        #expect(FlowOrder.places([[0.1, 0.1, 0.95], [0.97, 0.2, 0.1]])?.places == [2, 0] && FlowOrder.places([[0.9], [0.95]]) == nil)
    }

    @Test func oneFinishedFile() {
        let e = StudioRules.clipEndings
        let flow = ["blob:https://flow.google.com/1234"], other = ["https://cdn.example.com/b.mp4", "https://example.com/"]
        func state(_ before: Set<String>, _ now: [String], _ from: [String: [String]] = [:]) -> FlowDownload { FlowDownload.state(before: before, now: now, endings: e) { from[$0] ?? [] } }
        #expect(state(["a.mp4"], ["a.mp4", ".x", "n.txt"], ["a.mp4": flow]) == .waiting && state([], ["b.mp4.download"]) == .growing)
        #expect(state([], ["b.mp4"], ["b.mp4": flow]) == .one("b.mp4") && state([], ["b.mp4", "c.mp4"], ["b.mp4": flow, "c.mp4": flow]) == .many)
        // Somebody else's file is neither taken nor in the way.
        #expect(state([], ["b.mp4"], ["b.mp4": other]) == .waiting && state([], ["b.mp4"]) == .waiting)
        #expect(state([], ["b.mp4", "c.mp4", "d.zip.download"], ["b.mp4": other, "c.mp4": flow]) == .one("c.mp4"))
    }

    @Test func onlyFlowsOwnDownloadsAreTaken() throws {
        for good in [["blob:https://flow.google.com/1"], ["https://flow.google.com/x.mp4"], ["https://storage.googleapis.com/a/b.mp4", "https://flow.google.com/u/1/project/x"],
                     ["https://lh3.googleusercontent.com/abc", "https://flow.google.com/"], ["https://storage.googleapis.com/a/b.mp4"]] { #expect(FlowDownload.isFromFlow(good), "\(good)") }
        for bad in [[], [""], ["blob:https://example.com/1"], ["https://storage.googleapis.com/a.mp4", "https://example.com/"], ["https://flow.google.com.example.com/a"], ["http://flow.google.com/a"],
                    ["https://example.com/a.mp4", "https://flow.google.com/"], ["blob:https://storage.googleapis.com/1"], ["https://evilgoogleusercontent.com/a"], ["https://lh3.googleusercontent.com/a", "https://drive.google.com/"]] { #expect(!FlowDownload.isFromFlow(bad), "\(bad)") }
        let file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("x".utf8).write(to: file)
        #expect(FlowDownload.origins(of: file).isEmpty)
        let note = try PropertyListSerialization.data(fromPropertyList: ["blob:https://flow.google.com/1"], format: .binary, options: 0)
        #expect(note.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, note.count, 0, 0) } == 0)
        #expect(FlowDownload.origins(of: file) == ["blob:https://flow.google.com/1"])
    }

    @Test func anotherProgramsWindowIsNoticed() {
        let page = ["https://flow.google.com/u/1/project/x"]
        #expect(FlowHit.isFlow(owner: 5, safari: 5, pages: page) && FlowHit.isFlow(owner: 5, safari: 5, pages: ["about:blank"] + page))
        #expect(!FlowHit.isFlow(owner: 6, safari: 5, pages: page) && !FlowHit.isFlow(owner: nil, safari: nil, pages: page) && !FlowHit.isFlow(owner: nil, safari: 5, pages: page))
        #expect(!FlowHit.isFlow(owner: 5, safari: 5, pages: []) && !FlowHit.isFlow(owner: 5, safari: 5, pages: ["https://example.com/?flow.google.com"]))
    }

    @Test func nothingIsAgreedToBeforeStudiosOwnPress() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)/attempts.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let ledger = FlowLedger(file: file), a = attempt(), gate = FlowGate.spend(try ledger.begin(a))
        #expect(throws: StudioError.self) { try gate.take(.creditsOK("Approve")) }
        #expect(try ledger.open().first?.pressed == false)
        try gate.take(.startGeneration)
        #expect(try ledger.open().first?.pressed == true)
        try gate.take(.creditsOK("Approve"))
        #expect(FlowAsk.shows(view(asks: [.init(i: 0, label: "Approve", text: "This uses 1 credit")])) && !FlowAsk.shows(view(asks: [.init(i: 0, label: "Allow", text: "")])))
    }

    @Test func menuSizesAndAddresses() {
        let both = view([("menuitem", "hd 1080p Upscaled"), ("menuitem", "720p Original size"), ("menuitem", "4K Upscaled 50 credits")]).items
        #expect(FlowName.download(both, hd: true) == "1080p Upscaled" && FlowName.download(both, hd: false) == "720p Original size")
        let picture = view([("menuitem", "2K Original size (2K)"), ("menuitem", "4K Upscaled Upgrade")]).items
        #expect(FlowName.download(picture, hd: true) == "2K Original size (2K)")
        #expect(FlowName.download(view([("menuitem", "4K Upscaled")]).items, hd: true) == nil)
        #expect(FlowAddress.project(project + "/?x=1") == project && FlowAddress.project("https://flow.google.com.example.com/project/abcdefg") == nil)
        for bad in ["http://flow.google.com/project/abcdefg", "https://flow.google.com/", "https://flow.google.com/project/../x"] { #expect(FlowAddress.project(bad) == nil) }
    }
}

@Suite struct FlowEngineTests {
    @Test func filesFromFlowAreSortedByTheirWords() async throws {
        #expect(StudioEngine.flowName(Data("a".utf8)) == StudioEngine.flowName(Data("a".utf8)) && StudioEngine.flowName(Data("a".utf8)) != StudioEngine.flowName(Data("b".utf8)))
        #expect(!FlowName.spends(StudioEngine.flowName(Data("a".utf8)) + " Image"))
    }

    private func started(_ id: String, _ e: StudioEngine, part: Int = FlowAttempt.allClips, count: Int = 4) async throws -> FlowAttempt {
        .init(short: id, part: part, count: count, account: "m", project: project, before: [], failuresBefore: 0, balance: 500, expected: 96, print: try await e.short(id).flowPrint(part))
    }

    /// One clip of four can't be used: a later try brings only that one, to the line that is still missing.
    @Test func onlyTheRestIsHandedInAgain() async throws {
        let s = try Studio(), id = try await s.atClips(), a = try await started(id, s.engine)
        func clips(_ third: String) throws -> [(media: String, file: URL)] {
            try [("m1", "says 4"), ("m2", "says 2"), ("m3", third), ("m4", "says 1")].map { ($0.0, try s.file("\($0.0)-\(third.count).mp4", $0.1)) }
        }
        var r = try await s.engine.addFromFlow(clips("bad"), for: a)
        #expect(r.clipsMissing == [2] && r.has(a) == ["m1", "m2", "m4"] && !r.hasAll(a) && r.refused.count == 1)
        let before = r.clips
        await #expect(throws: StudioError.self) { _ = try await s.engine.useFromFlow(a, r.clips.compactMap { $0?.picture }) }
        // Also after the app was closed in between.
        let e = try await s.reopened()
        r = try await e.addFromFlow(clips("says 3"), for: a)
        #expect(r.clipsMissing.isEmpty && r.hasAll(a) && r.fromFlow?.sure == true && r.refused.isEmpty)
        for n in [0, 1, 3] { #expect(r.clips[n] == before[n]) }
        let again = try await e.addFromFlow(clips("says 3"), for: a)
        #expect(again.revision == r.revision)   // nothing left to hand in
        #expect(try await e.useFromFlow(a, r.clips.compactMap { $0?.picture }).state == .finishing)
    }

    @Test func aResultForOtherWordsIsNotUsed() async throws {
        let s = try Studio(), id = try await s.idea()
        _ = try await s.engine.make(id)
        let a = try await started(id, s.engine, part: FlowAttempt.picture, count: 1), pic = [(media: "m1", file: try s.file("f.png", "pic"))]
        try await s.engine.stillFits(a)
        _ = try await s.engine.setOwnPrompt(id, "Another prompt")
        await #expect(throws: StudioError.self) { try await s.engine.stillFits(a) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.addFromFlow(pic, for: a) }
        #expect(try await s.engine.short(id).picture == nil)
        _ = try await s.engine.setOwnPrompt(id, nil)
        let p = try #require(try await s.engine.addFromFlow(pic, for: a).picture)
        // Changed between the import and going on.
        _ = try await s.engine.setOwnPrompt(id, "Another prompt")
        await #expect(throws: StudioError.self) { _ = try await s.engine.useFromFlow(a, [p]) }
        #expect(try await s.engine.short(id).state == .picture)
        // Another picture chosen: clips made from the old one don't fit.
        let id2 = try await s.atClips(), b = try await started(id2, s.engine)
        _ = try await s.engine.anotherPicture(id2)
        await #expect(throws: StudioError.self) { _ = try await s.engine.addFromFlow([(media: "m", file: try s.file("c.mp4", "says 1"))], for: b) }
    }

    @Test func aClipThatIsThereIsNotReplaced() async throws {
        let s = try Studio(), id = try await s.atClips(), a = try await started(id, s.engine, part: 1, count: 1)
        let mine = try await s.engine.add([s.file("own.mp4", "clip own")], to: id, clip: 1)
        await #expect(throws: StudioError.self) { _ = try await s.engine.addFromFlow([(media: "m", file: try s.file("c.mp4", "says 2"))], for: a) }
        #expect(try await s.engine.short(id).clips == mine.clips)
    }
}

@Test func flowWindowFillsTheScreenItIsOn() {
    let main = (frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 48, width: 1512, height: 901))
    let beside = (frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), visible: CGRect(x: 1512, y: 0, width: 2560, height: 1415))
    #expect(FlowGeometry.filling(CGRect(x: 216, y: 33, width: 800, height: 600), screens: [main, beside]) == CGRect(x: 0, y: 33, width: 1512, height: 901))
    #expect(FlowGeometry.filling(CGRect(x: 1700, y: 100, width: 800, height: 600), screens: [main, beside]) == CGRect(x: 1512, y: -433, width: 2560, height: 1415))
    #expect(FlowGeometry.filling(.zero, screens: []) == nil)
}
