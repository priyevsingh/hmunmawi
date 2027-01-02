import AppKit
import Foundation
import Synchronization
import Testing
import WebKit
@testable import HmunmawiApp
@testable import HmunmawiStudio

/// A made-up page with the parts of Flow that Studio uses. Like the real one it ignores made-up clicks where it matters.
@MainActor private final class FakeFlow: NSObject, WKNavigationDelegate {
    static let address = "https://flow.google.com/u/1/project/aaaaaaaa-1111-2222-3333-444444444444"
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1_000, height: 700))
    private var loaded: CheckedContinuation<Void, Never>?

    func open() async {
        web.navigationDelegate = self
        await withCheckedContinuation { c in loaded = c; web.loadHTMLString(Self.html, baseURL: URL(string: Self.address)) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?.resume(); loaded = nil }
    func run(_ code: String) async throws -> String { "\(try await web.evaluateJavaScript(code) ?? "")" }

    static let html = #"""
    <!doctype html><meta charset=utf-8><style>body{margin:0;font:14px sans-serif}button,[role=menuitem],[role=option]{display:inline-block;min-width:40px;min-height:20px}.ProseMirror{white-space:pre-wrap;min-height:40px;width:400px}
    .cdk-overlay-backdrop{position:fixed;inset:0}#panel,#menu{position:fixed;top:60px;left:300px;background:#fff;z-index:5}#space{height:1200px}</style>
    <div aria-label="Google Account: Sam Example (sam@example.com)">S</div><button aria-label="Account details" id=acc>A</button><button>left_panel_close Collapse</button>
    <div id=tiles></div><div id=space></div>
    <div id=box><div class=ProseMirror contenteditable=true></div><span id=chips></span><button aria-label="Add ingredients to the prompt box" id=add>+</button>
    <button aria-label="Clear prompt" id=clear>x</button><button aria-label="Start generation" id=go>go</button></div><div id=ask></div><div id=over></div>
    <script>
    Object.defineProperty(document,'visibilityState',{get:function(){return 'visible'}});
    var $=function(i){return document.getElementById(i)},ed=document.querySelector('.ProseMirror'),assets=[],made=0;window.log=[];window.credits=954;window.asks=0;
    function tile(n){var d=document.createElement('div');d.innerHTML='<video src="https://media.example.com/11111111-aaaa-4bbb-8ccc-00000000000'+n+'?s='+Math.random()+'"></video><button aria-label="More options">m</button><button>Clip '+n+'</button>';
      d.children[1].onclick=function(){over('<div id=menu role=menu><div role=menuitem id=dl>download Download</div></div>');$('dl').onclick=function(){$('menu').innerHTML='<div role=menuitem data-real=hd><i>hd</i> <span>1080p</span> <span>Upscaled</span></div><div role=menuitem data-real=sd>720p Original size</div>'}};
      $('tiles').prepend(d)}
    tile(1);
    function over(h){$('over').innerHTML='<div class=cdk-overlay-backdrop></div>'+h;document.querySelector('.cdk-overlay-backdrop').onclick=function(){$('over').innerHTML=''}}
    $('acc').onclick=function(){over('<div id=panel role=dialog>bolt<br>'+window.credits+' Google Flow credits<br>Resets on 28 Jan at 14:22<br><button>Upgrade</button></div>')};
    function list(){$('opts').innerHTML=assets.map(function(a){return '<div role=option>image '+a+' Image</div>'}).join('');Array.prototype.forEach.call($('opts').children,function(o){o.onclick=function(){$('addto').hidden=false}})}
    $('add').onclick=function(){over('<div id=panel role=dialog><button id=up>upload Upload media</button><div id=opts></div><button id=addto hidden>Add to prompt</button></div>');list();
      $('up').onclick=function(){var f=document.createElement('input');f.type='file';f.onchange=function(){var x=f.files[0];window.log.push('file '+x.name+' '+x.size);setTimeout(function(){assets.push(x.name);list()},100)};f.click()};
      $('addto').onclick=function(){$('chips').innerHTML='<button aria-label="Image ingredient">i</button>';$('over').innerHTML=''}};
    $('clear').onclick=function(){ed.textContent='';$('chips').innerHTML=''};
    ed.addEventListener('paste',function(e){e.preventDefault();ed.textContent+=e.clipboardData.getData('text/plain')});
    $('go').onclick=function(){window.log.push('ignored click on create')};
    function start(){window.log.push('create');ed.textContent='';$('chips').innerHTML='';for(var i=0;i<(window.count||4);i++)tile(2+made++)}
    window.real=function(x,y){var e=document.elementFromPoint(x,y);e=e&&e.closest('button,[role=menuitem]');if(!e)return 'nothing';
      if(e.id==='go'){if(window.asks){$('ask').innerHTML='<p>This uses '+window.asks+' credits</p><button id=yes>Approve</button>'}else start()}
      else if(e.id==='yes'){window.log.push('approve');$('ask').innerHTML='';start()}else if(e.dataset.real){window.log.push(e.dataset.real);$('over').innerHTML=''}
      return e.innerText};
    </script>
    """#
}

private struct FakeTab: FlowTab {
    let page: FakeFlow
    func js(_ code: String) async throws -> String { try await page.run(code) }
    func show() async -> Bool { true }
}
private final class FakeMouse: FlowMouse, Sendable {
    let page: FakeFlow, pressed = Mutex<[String]>([]), after: @Sendable (String) -> Void
    init(_ page: FakeFlow, after: @escaping @Sendable (String) -> Void = { _ in }) { self.page = page; self.after = after }
    func press(_ name: String, spot: @escaping @Sendable () async throws -> FlowSpot?, commit: @escaping @Sendable () throws -> Void) async throws {
        guard let s = try await spot(), s.hit, s.on, s.visible, !FlowGeometry.points(s, areas: []).isEmpty || s.y <= s.innerHeight else { throw StudioError("not reachable: \(name)") }
        try commit()
        pressed.withLock { $0.append(name) }
        _ = try await page.run("window.real(\(s.x),\(s.y))")
        after(name)
    }
    func aim(_ name: String, spot: @escaping @Sendable () async throws -> FlowSpot?) async throws -> (found: Bool, there: String) { (try await spot()?.hit == true, "") }
}

@MainActor @Suite(.serialized) struct StudioFlowTests {
    private func robot(_ page: FakeFlow, _ mouse: FakeMouse, _ gate: FlowGate = .prepare) throws -> FlowRobot {
        let mark = try #require(FlowIdentity(label: "Google Account: Sam Example (sam@example.com)")).mark
        return FlowRobot(tab: FakeTab(page: page), mouse: mouse, gate: gate, mark: mark, project: FakeFlow.address, tick: .milliseconds(30))
    }

    @Test func fromThePictureToFourNewClips() async throws {
        let page = FakeFlow(); await page.open()
        let mouse = FakeMouse(page), r = try robot(page, mouse), jpeg = Data((0..<300_000).map { UInt8($0 % 251) }), words = "Make 4 clips:\n“Save 20% of \\ your \"time\"”\n👩‍💻 done"
        _ = try await r.arrive()
        #expect(try await r.balance().credits == 954)
        #expect(try await r.look().dialogs.isEmpty)
        try await r.clearBox()
        try await r.attach(jpeg, name: "studio-0011.jpg")
        #expect(try await page.run("window.log.join()") == "file studio-0011.jpg 300000")
        try await r.write(words)
        let v = try await r.look(), item = try #require(v.item(.startGeneration)), before = FlowMedia.all(v).compactMap { $0 }
        #expect(v.attached == 1 && before.count == 1)
        // The free way can't press it, and the page ignores anything but the mouse.
        await #expect(throws: StudioError.self) { try await r.press(.startGeneration, item) }
        #expect(try await page.run(FlowScript.press(item)) == "refused")
        #expect(mouse.pressed.withLock { $0 }.isEmpty)

        let file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)/a.json"), ledger = FlowLedger(file: file)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        _ = try await page.run("window.asks=96;1")
        let a = FlowAttempt(short: "s", part: FlowAttempt.allClips, count: 4, account: "m", project: FakeFlow.address, before: before, failuresBefore: 0, balance: 954, expected: 96, print: "p")
        let payer = r.with(.spend(try ledger.begin(a)))
        try await payer.press(.startGeneration, item)
        #expect(try await payer.started(a, seconds: 10))
        #expect(mouse.pressed.withLock { $0 } == ["Start generation", "Approve"])
        guard case .ready(let media) = a.verdict(try await r.look()) else { Issue.record("no clips"); return }
        #expect(media.count == 4)
        // A second press of the same attempt is impossible.
        await #expect(throws: StudioError.self) { try await payer.press(.startGeneration, try #require(try await r.look().item(.startGeneration))) }
        #expect(mouse.pressed.withLock { $0 }.count == 2)
        // The same picture isn't uploaded twice.
        try await r.attach(jpeg, name: "studio-0011.jpg")
        #expect(try await page.run("window.log.filter(function(x){return x.indexOf('file')===0}).length+''") == "1")
    }

    @Test func tooManyCreditsAreNeverAgreedTo() async throws {
        let page = FakeFlow(); await page.open()
        let mouse = FakeMouse(page), r = try robot(page, mouse), item = try #require(try await r.look().item(.startGeneration))
        _ = try await page.run("window.asks=400;1")
        let file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)/a.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let a = FlowAttempt(short: "s", part: 0, count: 1, account: "m", project: FakeFlow.address, before: [], failuresBefore: 0, balance: 954, expected: 24, print: "p")
        let payer = r.with(.spend(try FlowLedger(file: file).begin(a)))
        try await payer.press(.startGeneration, item)
        await #expect(throws: StudioError.self) { _ = try await payer.started(a, seconds: 5) }
        #expect(mouse.pressed.withLock { $0 } == ["Start generation"])
    }

    /// A question that was there before Studio pressed anything is somebody else's.
    @Test func aQuestionFromBeforeStopsTheStart() async throws {
        let page = FakeFlow(); await page.open()
        let mouse = FakeMouse(page), r = try robot(page, mouse), file = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)/a.json"), ledger = FlowLedger(file: file)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        _ = try await page.run("$('ask').innerHTML='<p>This uses 20 credits</p><button id=yes>Approve</button>';1")
        let a = FlowAttempt(short: "s", part: 0, count: 1, account: "m", project: FakeFlow.address, before: [], failuresBefore: 0, balance: 954, expected: 24, print: "p")
        let ticket = try ledger.begin(a), payer = r.with(.spend(ticket)), v = try await r.look()
        #expect(FlowAsk.shows(v))
        await #expect(throws: StudioError.self) { try await payer.press(.startGeneration, try #require(v.item(.startGeneration))) }
        #expect(ticket.isUnused)
        await #expect(throws: StudioError.self) { _ = try await payer.answerAsk(v, a) }
        #expect(mouse.pressed.withLock { $0 }.isEmpty)
        #expect(try ledger.open().first?.pressed == false)
    }

    /// An agent opens Flow only when Studio works there by itself and the owner accepted the notice.
    @Test func agentsWaitForTheOwnersYes() {
        let d = UserDefaults.standard, keys = ["HMStudioSite", "HMStudioWay", StudioPrefs.flowWayKey, StudioPrefs.flowAgreedKey]
        defer { for k in keys { d.removeObject(forKey: k) } }
        d.set("flow", forKey: "HMStudioSite")
        #expect(StudioCommands.flowRefusal?.contains("notice") == true)
        d.set(true, forKey: StudioPrefs.flowAgreedKey); #expect(StudioCommands.flowRefusal == nil)
        d.set("hand", forKey: StudioPrefs.flowWayKey); #expect(StudioCommands.flowRefusal?.contains("by hand") == true)
        d.removeObject(forKey: StudioPrefs.flowWayKey); d.set("key", forKey: "HMStudioWay"); #expect(StudioCommands.flowRefusal != nil)
    }

    @Test func checkingReadsAndDownloadsButMakesNothing() async throws {
        let page = FakeFlow(); await page.open()
        let root = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)"), downloads = root.appending(path: "in"), to = root.appending(path: "out")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let mouse = FakeMouse(page) { name in
            // Flow's file, and one from somewhere else at the same time.
            for (file, from) in [("other.mp4", "https://cdn.example.com/other.mp4"), ("clip.mp4", "blob:https://flow.google.com/1")] {
                let f = downloads.appending(path: file), note = try? PropertyListSerialization.data(fromPropertyList: [from], format: .binary, options: 0)
                try? Data(name.utf8).write(to: f)
                _ = note?.withUnsafeBytes { setxattr(f.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, $0.count, 0, 0) }
            }
        }, r = try robot(page, mouse, .look)
        #expect(try await r.balance().credits == 954)
        let media = try #require(FlowMedia.all(try await r.look()).first ?? nil)
        let got = try #require(try await StudioFlow.collect(try await StudioFlow.press(media, robot: r, hd: true, endings: StudioRules.clipEndings, downloads: downloads, limit: .seconds(10)), endings: StudioRules.clipEndings, to: to, downloads: downloads, limit: .seconds(10)))
        #expect(try String(contentsOf: got, encoding: .utf8) == "1080p Upscaled" && FileManager.default.contentsOfDirectory(atPath: downloads.path) == ["other.mp4"])
        // Only the foreign one is left: nothing to take, and it stays.
        #expect(try await StudioFlow.collect([], endings: StudioRules.clipEndings, to: to, downloads: downloads, idle: .seconds(2)) == nil)
        #expect(mouse.pressed.withLock { $0 } == ["1080p Upscaled"])
        await #expect(throws: StudioError.self) { try await r.write("x") }
        await #expect(throws: StudioError.self) { try await r.attach(Data("x".utf8), name: "studio-1.jpg") }
        await #expect(throws: StudioError.self) { try await r.press(.startGeneration, try #require(try await r.look().item(.startGeneration))) }
        #expect(try await page.run("window.log.join()") == "hd")
    }

    /// The page script presses only what was free, and the mouse is used in one place.
    @Test func nothingElseInTheAppClicks() throws {
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let clicking = try files.filter { try String(contentsOf: $0, encoding: .utf8).contains("post(tap:") }.map(\.lastPathComponent)
        #expect(clicking == ["FlowRobot.swift"])
        let flow = try String(contentsOf: src.appending(path: "HmunmawiApp/StudioFlow.swift"), encoding: .utf8)
        let check = try #require(flow.components(separatedBy: "// MARK: Checking, without using anything").last)
        // It may write a test line (to light up the create button) and clear it; nothing that spends or starts.
        #expect(!check.contains(".spend") && !check.contains("begin(a") && !check.contains(".press("))
        #expect(!FlowGate.prepare.permits(.startGeneration, label: "Start generation", aria: true))
        #expect(StudioCommands.ownerOnly.isSuperset(of: ["flowStarts", "addFromFlow"]))
    }

    @Test func automaticIsTheDefaultForFlowOnly() {
        let d = UserDefaults.standard, keys = ["HMStudioSite", "HMStudioWay", StudioPrefs.flowWayKey, StudioPrefs.flowQualityKey]
        defer { for k in keys { d.removeObject(forKey: k) } }
        d.set("flow", forKey: "HMStudioSite")
        #expect(StudioPrefs.flowItself && StudioPrefs.flowHD && StudioPrefs.flowAsks && !StudioPrefs.flowAgreed)
        d.set("hand", forKey: StudioPrefs.flowWayKey); #expect(!StudioPrefs.flowItself)
        d.removeObject(forKey: StudioPrefs.flowWayKey); d.set("other", forKey: "HMStudioSite"); #expect(!StudioPrefs.flowItself)
        d.set("flow", forKey: "HMStudioSite"); d.set("key", forKey: "HMStudioWay"); #expect(!StudioPrefs.flowItself)
    }

    @Test func offStartsNothing() async {
        let d = UserDefaults.standard; d.set(true, forKey: StudioPrefs.flowAgreedKey); d.removeObject(forKey: StudioPrefs.onKey)
        defer { d.removeObject(forKey: StudioPrefs.flowAgreedKey) }
        StudioFlow.shared.start("x"); StudioFlow.shared.check(); await StudioFlow.shared.refresh()
        #expect(!StudioFlow.shared.busy && StudioFlow.shared.open == nil)
    }
}

@MainActor @Suite struct StudioFlowAskTests {
    @Test func aStopIsTriedAgainThenAskedAbout() async throws {
        var runs = 0, asked: [String] = [], retries = 0
        try await StudioFlow.patiently(pause: .milliseconds(1), trying: { retries += 1 }, {
            runs += 1
            if runs < 5 { throw FlowStuck("sign in") }
        }) { asked.append($0); return true }
        #expect(runs == 5 && asked == ["sign in", "sign in"] && retries == 2)
    }

    @Test func theReasonIsShownInItsOwnWords() {
        #expect(StudioModel.plain(FlowStuck("sign in")) == "sign in")
        #expect(FlowLedger.broken.final)
    }

    @Test func declinedOrFinalEndsTheRun() async {
        var runs = 0
        await #expect(throws: FlowStuck.self) { try await StudioFlow.patiently(pause: .milliseconds(1), { runs += 1; throw FlowStuck("blocked") }) { _ in false } }
        #expect(runs == 2)
        await #expect(throws: StudioError.self) {
            try await StudioFlow.patiently(pause: .milliseconds(1), { throw StudioError("too few credits", final: true) }) { _ in Issue.record("asked"); return true }
        }
    }
}
