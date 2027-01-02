import AppKit
import ApplicationServices
import HmunmawiStudio
import Synchronization

/// One page Studio works in. The app: its own tagged Safari tab. Tests: a made-up page.
protocol FlowTab: Sendable {
    func js(_ code: String) async throws -> String
    /// Brings the page to the front, so a real click reaches it.
    func show() async -> Bool
}

/// The real mouse. Tests use a stand-in.
protocol FlowMouse: Sendable {
    /// Presses the button `name`. `spot` is asked again and again, `commit` is called once, right before the button goes down.
    func press(_ name: String, spot: @escaping @Sendable () async throws -> FlowSpot?, commit: @escaping @Sendable () throws -> Void) async throws
    /// Whether the button could be reached, without touching anything; and what is there, for a report.
    func aim(_ name: String, spot: @escaping @Sendable () async throws -> FlowSpot?) async throws -> (found: Bool, there: String)
}

/// The steps on Flow's page. Every press asks `gate` first; finding, pressing and looking at the result belong together.
struct FlowRobot: Sendable {
    let tab: any FlowTab
    let mouse: any FlowMouse
    var gate: FlowGate
    /// Fingerprint of the account that has to be signed in. Nil only while checking.
    var mark: String?
    var project: String?
    var tick: Duration = .milliseconds(500)

    func with(_ gate: FlowGate) -> FlowRobot { var r = self; r.gate = gate; return r }

    func look() async throws -> FlowView {
        guard let v = try? JSONDecoder().decode(FlowView.self, from: Data(try await tab.js(FlowScript.view).utf8)) else { throw StudioError("Flow's page can't be read right now.") }
        return v
    }

    /// Looks until `good` has an answer. Anything Flow puts in the way ends it at once. `ours`: a panel Studio opened is on screen.
    func wait<T: Sendable>(_ seconds: Double, _ problem: String, ours: Bool = false, _ good: (FlowView) throws -> T?) async throws -> T {
        guard let t = try await maybe(seconds, ours: ours, good) else { throw StudioError(problem) }
        return t
    }
    /// The same, with nil when the time is over.
    func maybe<T: Sendable>(_ seconds: Double, ours: Bool = false, _ good: (FlowView) throws -> T?) async throws -> T? {
        let end = ContinuousClock.now + .seconds(seconds)
        while true {
            try Task.checkCancellation()
            let v = try await look()
            if let b = FlowBlock.of(v, mark: mark, project: project, ours: ours) { throw StudioError(b.text) }
            if let t = try good(v) { return t }
            guard ContinuousClock.now < end else { return nil }
            try await Task.sleep(for: tick)
        }
    }

    /// Opens with the page still loading: the account shows last.
    func arrive() async throws -> FlowView {
        let end = ContinuousClock.now + .seconds(25)
        while true {
            try Task.checkCancellation()
            let v = try await look(), b = FlowBlock.of(v, mark: mark, project: project)
            if b == nil, v.boxes > 0 || project == nil { return v }
            if b == .otherAccount || b == .robotCheck || b == .signIn || ContinuousClock.now >= end {
                throw StudioError(b?.text ?? "Flow shows no prompt box in this project.")
            }
            try await Task.sleep(for: tick)
        }
    }

    /// The only way anything is pressed.
    func press(_ t: FlowTarget, _ item: FlowView.Item, asked: (ask: FlowView.Ask, expected: Int)? = nil) async throws {
        try Task.checkCancellation()
        guard gate.permits(t, label: item.label, aria: item.aria) else { throw StudioError("Studio may not press “\(t.name)” here.") }
        if t.needsMouse {
            let gate = gate
            try await mouse.press(t.name, spot: {
                // Asked again until the button goes down, so a question that turns up meanwhile is noticed.
                if t == .startGeneration, FlowAsk.shows(try await look()) { throw StudioError(FlowBlock.question.text) }
                if let asked { guard FlowAsk.decide(try await look(), expected: asked.expected) == .allow(asked.ask) else { return nil } }
                return try await spot(item)
            }, commit: { try gate.take(t) })
        } else {
            guard try await tab.js(FlowScript.press(item)) == "pressed" else { throw StudioError("“\(t.name)” changed on Flow before it could be pressed. Try again.") }
        }
    }

    func spot(_ item: FlowView.Item) async throws -> FlowSpot? {
        try? JSONDecoder().decode(FlowSpot.self, from: Data(try await tab.js(FlowScript.spot(item)).utf8))
    }

    /// Finds the button, presses it and looks for its result; a free one that did nothing is tried once more.
    func pressFree<T: Sendable>(_ t: FlowTarget, ours: Bool = true, _ result: (FlowView) -> T?) async throws -> T {
        for turn in 1...2 {
            let item = try await wait(10, "Studio can't find “\(t.name)” on Flow. Flow may have changed.", ours: ours) { $0.item(t) }
            try await press(t, item)
            if let r = try await maybe(turn == 1 ? 6 : 12, ours: ours, result) { return r }
        }
        throw StudioError("“\(t.name)” did nothing on Flow. Flow may have changed.")
    }

    func closePanels() async throws { _ = try await tab.js(FlowScript.closePanels); try await Task.sleep(for: tick) }

    /// Opens the account panel, reads the credits and closes it again.
    func balance() async throws -> FlowBalance {
        let b = try await pressFree(.accountDetails) { FlowBalance.read($0.text) }
        for _ in 0..<4 {
            try await closePanels()
            if FlowBalance.read(try await look().text) == nil { return b }
        }
        throw StudioError("Flow's account panel can't be closed.")
    }

    /// Nothing of an earlier try may be left in the prompt box.
    func clearBox() async throws {
        let v = try await look()
        guard !FlowName.plain(v.written).isEmpty || v.attached > 0 else { return }
        _ = try await pressFree(.clearPrompt, ours: false) { FlowName.plain($0.written).isEmpty && $0.attached == 0 ? true : nil }
    }

    /// Flow's Agent makes several clips from one message. Without such a switch there is nothing to do.
    func agentOn() async throws {
        let v = try await look()
        guard v.item(.agentSwitch)?.checked == false else { return }
        _ = try await pressFree(.agentSwitch, ours: false) { $0.item(.agentSwitch)?.checked == true ? true : nil }
    }

    /// Adds a picture to the prompt box. It is uploaded only when the project doesn't have exactly this one yet.
    func attach(_ jpeg: Data, name: String) async throws {
        let asset = FlowTarget.asset(name), before = try await look().attached
        _ = try await pressFree(.addIngredients) { $0.found(.uploadMedia).isEmpty ? nil : true }
        try await Task.sleep(for: tick * 3)   // the list of pictures fills after the panel is there
        if try await look().found(asset).isEmpty { try await upload(jpeg, name: name) }
        let list = try await wait(10, "The picture isn't in Flow's list.", ours: true) { $0.found(asset).isEmpty ? nil : $0.found(asset) }
        // The same content under the same name: any of them is the right one.
        guard let first = list.first(where: \.on) else { throw StudioError("The picture can't be chosen on Flow.") }
        try await press(asset, first)
        // Some versions add it at once, others with a button.
        let next = try await wait(10, "The picture can't be added on Flow.", ours: true) { v -> Int? in v.attached > before ? 0 : v.item(.addToPrompt) != nil ? 1 : nil }
        if next == 1, let add = try await look().item(.addToPrompt) { try await press(.addToPrompt, add) }
        _ = try await wait(15, "The picture didn't arrive in Flow's prompt box.", ours: true) { $0.attached > before ? true : nil }
        try await closePanels()
    }

    private func upload(_ jpeg: Data, name: String) async throws {
        guard jpeg.count <= 12_000_000 else { throw StudioError("The picture is too large for Flow.") }
        guard case .prepare = gate else { throw StudioError("Studio may not add a picture here.") }
        _ = try await tab.js(FlowScript.catchFileField)
        do {
            let item = try await wait(10, "Studio can't find “Upload media” on Flow. Flow may have changed.", ours: true) { $0.item(.uploadMedia) }
            try await press(.uploadMedia, item)
            var there = false
            for _ in 0..<20 where !there { there = try await tab.js(FlowScript.hasFileField) == "yes"; if !there { try await Task.sleep(for: tick) } }
            guard there else { throw StudioError("Flow's upload button opened no file field. Flow may have changed.") }
            var rest = Substring(jpeg.base64EncodedString()), sent = 0
            while !rest.isEmpty {
                let part = rest.prefix(180_000)   // one command line holds less than 1 MB
                sent += part.count
                guard try await tab.js(FlowScript.part(part)) == "\(sent)" else { throw StudioError("The picture couldn't be handed to Flow.") }
                rest = rest.dropFirst(part.count)
            }
            guard try await tab.js(FlowScript.handIn(name)) == "handed in \(jpeg.count)" else { throw StudioError("The picture couldn't be handed to Flow.") }
        } catch {
            _ = try? await tab.js(FlowScript.letGo)   // the page's own button works as before
            throw error
        }
        _ = try await wait(90, "Flow didn't finish taking the picture.", ours: true) { $0.found(.asset(name)).isEmpty ? nil : true }
    }

    func write(_ words: String) async throws {
        guard case .prepare = gate else { throw StudioError("Studio may not write here.") }
        guard try await look().boxes == 1 else { throw StudioError("Studio can't tell which box on Flow takes the text. Flow may have changed.") }
        _ = try await tab.js(FlowScript.write(words))
        func tight(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        _ = try await wait(8, "Flow didn't take the whole text.") { tight($0.written) == tight(words) ? true : nil }
    }

    /// Right after the press: until something is surely being made. Answers Flow's own question about credits, once.
    /// False: nothing shows it; it is not pressed again.
    func started(_ a: FlowAttempt, seconds: Double = 90) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        var emptied = false
        while ContinuousClock.now < end {
            try Task.checkCancellation()
            let v = try await look()
            if try await answerAsk(v, a) { continue }
            if let b = FlowBlock.of(v, mark: mark, project: project) { throw StudioError(b.text) }
            if !v.percents.isEmpty || FlowMedia.all(v).contains(nil) { return true }   // everything had an id before
            if case .ready = a.verdict(v) { return true }
            if FlowName.plain(v.written).isEmpty { emptied = true }
            try await Task.sleep(for: tick * 4)
        }
        return emptied
    }

    /// True when it was answered now.
    func answerAsk(_ v: FlowView, _ a: FlowAttempt) async throws -> Bool {
        switch FlowAsk.decide(v, expected: a.expected) {
        case .none: return false
        case .stop(let why): throw StudioError(why)
        case .allow(let ask):
            guard let item = v.items.first(where: { $0.i == ask.i }), let word = FlowName.agree.first(where: { FlowName.isExactly(item.label, $0, aria: item.aria) }) else { throw StudioError(FlowBlock.question.text) }
            if let b = FlowBlock.of(v, mark: mark, project: project, ours: true) { throw StudioError(b.text) }
            try await press(.creditsOK(word), item, asked: (ask, a.expected))
            try await Task.sleep(for: tick * 4)
            return true
        }
    }

    /// Opens the Download menu of one picture or clip, found by its id, and presses the wanted size. False: no sizes were
    /// offered, so the download either began by itself or not at all.
    func download(_ media: String, hd: Bool) async throws -> Bool {
        try await closePanels()
        let menu = try await wait(20, "The new one can't be found on Flow any more.") { v -> FlowView.Item? in
            guard let n = FlowMedia.all(v).firstIndex(of: media) else { return nil }
            return v.items.first { $0.i == v.tiles[n].menu && $0.on }
        }
        try await press(.moreOptions, menu)
        // Pressed once only: without a list of sizes this may be the download itself.
        let entry = try await wait(8, "Flow's menu has no “Download”. Flow may have changed.", ours: true) { $0.item(.download) }
        try await press(.download, entry)
        guard let size = try await maybe(6, ours: true, { v -> String? in FlowName.download(v.items, hd: hd) }) else { return false }
        let item = try await wait(5, "Flow's download menu closed again.", ours: true) { $0.item(.quality(size)) }
        try await press(.quality(size), item)
        return true
    }
}

/// Studio's own tab in Safari, found by its tag as everywhere in the app.
struct SafariFlowTab: FlowTab {
    let tab: SafariAuto.Tab
    func js(_ code: String) async throws -> String {
        do { return try await tab.js(code, allowed: ["flow.google.com"]) } catch { throw StudioError(SafariFlowTab.plain(error)) }
    }
    func show() async -> Bool { await tab.revealInSafari() }

    static func plain(_ error: any Error) -> String {
        switch error as? SafariAuto.Failure {
        case .busy: return "Another job uses Safari right now. Try again in a few minutes."
        case .script(let s) where s.contains("accounts.google.com"): return FlowBlock.signIn.text
        case .noTab: return "Studio's tab in Safari was closed."
        case .script(let s) where s.contains("JavaScript from Apple Events"): return "Safari doesn't let Studio read the page yet. In Safari: Settings → Advanced → Show features for web developers, then Develop → Allow JavaScript from Apple Events."
        case .script(let s) where s.contains("-1743") || s.contains("Not authori"): return "macOS doesn't let Hmunmawi control Safari yet. Allow it in System Settings → Privacy & Security → Automation."
        case .script: return "Safari can't be used right now. Is it open and answering?"
        case nil: return StudioModel.plain(error)
        }
    }
}

/// The real mouse in Safari's window. This is the only place in the app that clicks. It presses only while the screen is
/// unlocked, Safari is in front, nobody uses the Mac, and Accessibility names the wanted button at exactly that place.
actor SystemFlowMouse: FlowMouse {
    /// Told when it waits for the owner (true) and when it goes on.
    private let paused: @Sendable (Bool) -> Void
    private let patience: Duration
    private var lastMove: ContinuousClock.Instant?
    private let cover: Duration = .seconds(60)
    init(patience: Duration = .seconds(180), paused: @escaping @Sendable (Bool) -> Void) { self.patience = patience; self.paused = paused }

    static let needsAccess = "Studio needs the Mac's permission to click. Allow Hmunmawi in System Settings → Privacy & Security → Accessibility."

    func press(_ name: String, spot: @escaping @Sendable () async throws -> FlowSpot?, commit: @escaping @Sendable () throws -> Void) async throws {
        guard AXIsProcessTrusted() else { throw StudioError(Self.needsAccess) }
        let end = ContinuousClock.now + patience
        var told = false
        var missing: ContinuousClock.Instant?   // since when the button can't be reached
        defer { if told { paused(false) } }
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < end else { throw StudioError(missing == nil ? "You are using the Mac, so Studio didn't click. Try again when you can leave it alone for a minute." : "Studio can't reach “\(name)” with the mouse in Safari, so nothing was pressed.") }
            guard isCalm() else { missing = nil; if !told { told = true; paused(true) }; try await Task.sleep(for: .milliseconds(400)); continue }
            if told { told = false; paused(false) }
            guard let place = try await settle(spot), let p = reach(name, place) else {
                // A banner of Flow can lie over a button for a while. It goes away by itself, so Studio waits for it.
                let since = missing ?? .now
                missing = since
                guard since.duration(to: .now) < cover else { throw StudioError("Studio can't reach “\(name)” with the mouse in Safari, so nothing was pressed.") }
                try await Task.sleep(for: .milliseconds(500)); continue
            }
            missing = nil
            move(to: p)
            try await Task.sleep(for: .milliseconds(150))
            // Once more, now that the pointer is there: same place, same button, still nobody else.
            guard let again = try await spot(), FlowGeometry.still(place, again), again.hit, again.on, again.visible, isCalm(),
                  FlowHit.isOn(name, chain(at: p)), let at = CGEvent(source: nil)?.location, hypot(at.x - p.x, at.y - p.y) < 3 else { continue }
            try Task.checkCancellation()
            guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left) else { throw StudioError("The mouse can't be used right now.") }
            try commit()
            down.post(tap: .cghidEventTap)
            usleep(60_000)
            up.post(tap: .cghidEventTap)
            lastMove = .now
            return
        }
    }

    func aim(_ name: String, spot: @escaping @Sendable () async throws -> FlowSpot?) async throws -> (found: Bool, there: String) {
        guard AXIsProcessTrusted() else { throw StudioError(Self.needsAccess) }
        guard let place = try await settle(spot, enabled: false) else { return (false, "not in view") }
        if reach(name, place) != nil { return (true, "") }
        let frames = frames()
        let there = FlowGeometry.points(place, areas: frames).map { p in chain(at: p).prefix(3).map { "\($0.role) \($0.names.first?.prefix(40) ?? "")" }.joined(separator: " < ") }
        return (false, "\(frames.count) page frames; " + there.joined(separator: " | "))
    }

    /// Two looks in a row at the same place.
    /// `enabled: false`: only looking where it is; Flow greys its create button while the box is empty.
    private func settle(_ spot: @Sendable () async throws -> FlowSpot?, enabled: Bool = true) async throws -> FlowSpot? {
        var last: FlowSpot?
        for _ in 0..<12 {
            let now = try await spot()
            if let now, now.hit, now.on || !enabled, now.visible, let last, FlowGeometry.still(last, now) { return now }
            last = now
            try await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    private func reach(_ name: String, _ s: FlowSpot) -> CGPoint? { FlowGeometry.points(s, areas: frames()).first { FlowHit.isOn(name, chain(at: $0)) } }

    private func move(to p: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        lastMove = .now
    }

    // MARK: The Mac

    private func isCalm() -> Bool {
        if (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true { return false }
        guard let app = safari(), attribute(app, kAXFrontmostAttribute) as? Bool == true else { return false }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let ours = lastMove.map { Double(($0.duration(to: .now)).components.seconds) + Double($0.duration(to: .now).components.attoseconds) / 1e18 }
        return !FlowCalm.isBusy(idle: idle, ours: ours)
    }

    private func safari() -> AXUIElement? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        return app
    }
    private func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private func element(_ v: CFTypeRef?) -> AXUIElement? { v.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? unsafeDowncast($0, to: AXUIElement.self) : nil } }
    private func children(_ e: AXUIElement) -> [AXUIElement] { attribute(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private func frame(_ e: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a = attribute(e, kAXPositionAttribute), let b = attribute(e, kAXSizeAttribute), CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(a, to: AXValue.self), .cgPoint, &p), AXValueGetValue(unsafeDowncast(b, to: AXValue.self), .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    /// Flow's page in Safari's front window: the frame it scrolls in, then its own.
    private func frames() -> [CGRect] {
        guard let app = safari(), let window = element(attribute(app, kAXFocusedWindowAttribute)) ?? element(attribute(app, kAXMainWindowAttribute)) else { return [] }
        var queue = [(window, 0)], looked = 0
        while !queue.isEmpty, looked < 1_500 {
            let (e, depth) = queue.removeFirst(); looked += 1
            if attribute(e, kAXRoleAttribute) as? String == "AXWebArea" {
                guard let url = attribute(e, "AXURL").map({ "\($0)" }), url.contains("flow.google.com") else { continue }
                let parent = element(attribute(e, kAXParentAttribute))
                let around = parent.flatMap { attribute($0, kAXRoleAttribute) as? String == "AXScrollArea" ? frame($0) : nil }
                return [around, frame(e)].compactMap { $0 }
            }
            if depth < 16 { queue += children(e).map { ($0, depth + 1) } }
        }
        return []
    }

    /// What is on top at a place of the screen, from the inside out. Empty unless that is Flow's page in Safari's own window.
    /// The window decides whose it is: parts of a page can belong to Safari's helper programs.
    private func chain(at p: CGPoint) -> [FlowHit] {
        let screen = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(screen, 2)
        var hit: AXUIElement?, out: [FlowHit] = [], pages: [String] = [], owner: pid_t?
        guard AXUIElementCopyElementAtPosition(screen, Float(p.x), Float(p.y), &hit) == .success else { return [] }
        for _ in 0..<80 {
            guard let e = hit else { break }
            let role = attribute(e, kAXRoleAttribute) as? String ?? ""
            if role == "AXWebArea" { pages.append(attribute(e, "AXURL").map { "\($0)" } ?? "") }
            if role == "AXWindow" || role == "AXSheet" || role == "AXApplication" {
                var pid: pid_t = 0
                if AXUIElementGetPid(e, &pid) == .success { owner = pid }
                break
            }
            if pages.isEmpty, out.count < 8 {
                let own = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { attribute(e, $0) as? String }.filter { !$0.isEmpty }
                let inside = words(e, 0).joined(separator: " ")
                out.append(.init(role: role, names: own + (inside.isEmpty ? [] : [inside])))
            }
            hit = element(attribute(e, kAXParentAttribute))
        }
        let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first?.processIdentifier
        return FlowHit.isFlow(owner: owner, safari: safari, pages: pages) ? out : []
    }
    private func words(_ e: AXUIElement, _ depth: Int) -> [String] {
        if attribute(e, kAXRoleAttribute) as? String == "AXStaticText" { return [attribute(e, kAXValueAttribute) as? String ?? ""] }
        return depth > 4 ? [] : children(e).prefix(12).flatMap { words($0, depth + 1) }
    }
}
