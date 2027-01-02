import AppKit
import HmunmawiCore
import HmunmawiStudio
import SwiftUI

extension StudioPrefs {
    static let flowWayKey = "HMStudioFlowWay", flowQualityKey = "HMStudioFlowQuality", flowAskKey = "HMStudioFlowAsk", flowAgreedKey = "HMStudioFlowAgreed"
    /// Studio works in Google Flow itself. Only for Flow, and only until the owner chooses "By hand".
    static var flowItself: Bool { !withKey && site == "flow" && UserDefaults.standard.string(forKey: flowWayKey) != "hand" }
    static var flowHD: Bool { UserDefaults.standard.string(forKey: flowQualityKey) != "720" }
    /// The picture is looked at before its video uses credits.
    static var flowAsks: Bool { UserDefaults.standard.object(forKey: flowAskKey) as? Bool ?? true }
    /// The owner read the notice and chose the account.
    static var flowAgreed: Bool { UserDefaults.standard.bool(forKey: flowAgreedKey) }
    static var flowFolder: URL { folder.appending(path: "Flow", directoryHint: .isDirectory) }
}

/// A run stopped at Flow's page (or on the way to it) by something the owner may be able to clear.
struct FlowStuck: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Lets Studio work in Google Flow: one job at a time, in short visits with its own Safari tab. It never buys anything, never
/// answers a sign-in, a robot check or terms, and never presses create twice for the same thing.
@MainActor @Observable
final class StudioFlow {
    static let shared = StudioFlow()

    struct Found: Sendable, Equatable { var name: String, mark: String, credits: Int?, project: String? }

    /// The Short being worked on right now.
    private(set) var running: String?
    private(set) var line = ""
    /// It waits because the owner uses the Mac.
    private(set) var paused = false
    /// Stopped on something the owner can clear: Studio waits, and goes on with “Continue”.
    private(set) var ask: Ask?
    private var answer: Bool?
    struct Ask: Sendable, Equatable { var short: String, text: String, page: String? }
    /// Why it stopped, and for which Short.
    private(set) var problem: (short: String, text: String)?
    /// Sent to Flow and not here yet.
    private(set) var open: FlowAttempt?
    /// Flow shows nothing of it: the owner says whether it may be started again.
    private(set) var unclear = false
    /// What the check found (the first-time card and `studio-flow-check`).
    private(set) var found: Found?
    private(set) var checking = false
    private(set) var report: [String: Any]?
    private(set) var checkProblem: String?

    private var task: Task<Void, Never>?
    private var turn = 0
    @ObservationIgnored private lazy var ledger = FlowLedger(file: StudioPrefs.flowFolder.appending(path: "attempts.json"))

    var busy: Bool { task != nil }
    static let busyText = "Studio is working on Google Flow already."

    /// Read when the page needs it, never while Studio is off.
    func refresh() async {
        guard StudioPrefs.isOn, StudioPrefs.flowItself, task == nil else { return }
        if let engine = StudioModel.shared.engine { try? await settle(engine) }
        guard task == nil else { return }
        let now = (try? ledger.open())?.first
        if now != open { open = now }
    }

    // MARK: Start and stop

    func start(_ id: String) {
        guard StudioPrefs.isOn, StudioPrefs.flowItself, StudioPrefs.flowAgreed, task == nil else { return }
        problem = nil; unclear = false; running = id; line = "Opening Google Flow…"
        begin {
            try await Self.patiently(trying: { self.line = "Flow didn't answer as expected. Trying once more…" }, { try await self.work(id) }) { try await self.needsYou(id, $0) }
        }
    }

    // MARK: Asking the owner instead of giving up

    /// A stop at Flow is tried once more by itself, then the owner is asked, as often as they say “Continue”. Trying again is
    /// safe: what was already sent is in the ledger and is only looked for, never sent a second time.
    static func patiently(pause: Duration = .seconds(15), trying: () -> Void = {}, _ job: () async throws -> Void, ask: (String) async throws -> Bool) async throws {
        var again = false
        while true {
            do { return try await job() } catch let stop as FlowStuck {
                try Task.checkCancellation()
                if !again { again = true; trying(); try await Task.sleep(for: pause); continue }
                guard try await ask(stop.message) else { throw stop }
                again = false
            }
        }
    }

    /// The note on the screen. It waits half an hour; without an answer the run ends with the same words on the page.
    private func needsYou(_ id: String, _ why: String) async throws -> Bool {
        answer = nil; paused = false
        ask = Ask(short: id, text: why, page: StudioPrefs.account.flowProject.flatMap(FlowAddress.project))
        line = "Studio waits for you."
        StudioModel.shared.tell(id, "Studio needs you on Google Flow", why)
        StudioAskPanel.show(self)
        defer { ask = nil; StudioAskPanel.close() }
        let end = ContinuousClock.now + .seconds(1800)
        while answer == nil, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(300)) }
        if answer == true { line = "Opening Google Flow…" }
        return answer == true
    }

    /// Only the owner's click calls it.
    func goOn() { if ask != nil { answer = true } }

    /// The project in a Safari tab of the owner's own, to sign in or to answer what Flow asks.
    func openFlow() {
        guard let page = ask?.page.flatMap(URL.init(string:)), let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else { return }
        NSWorkspace.shared.open([page], withApplicationAt: safari, configuration: NSWorkspace.OpenConfiguration())
    }

    /// What was sent stays at Flow; it is looked for again with the next start.
    func stop() { task?.cancel() }

    /// The owner looked on Flow: nothing was made. Only the page's button calls it.
    func wasNotSent() {
        guard task == nil, let a = open else { return }
        do { try ledger.end(a.id, .dropped); open = nil; unclear = false; problem = nil } catch { problem = (a.short, StudioModel.plain(error)) }
    }

    private func begin(_ job: @escaping () async throws -> Void) {
        turn += 1
        let mine = turn
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .automaticTerminationDisabled], reason: "Making a video on Google Flow")
        task = Task {
            var why: String?
            do { try await job() } catch is CancellationError { } catch { why = Task.isCancelled ? nil : StudioModel.plain(error) }
            ProcessInfo.processInfo.endActivity(awake)
            guard mine == turn else { return }
            let id = running
            task = nil; running = nil; paused = false; checking = false; line = ""
            if let id, let why { problem = (id, why); StudioModel.shared.tell(id, "Your Short needs you", why) } else if id == nil { checkProblem = why }
            await refresh()
            await StudioModel.shared.refresh()
        }
    }

    // MARK: One Short

    /// After a crash between two steps: what is in its Short completely is done, and what was never pressed is forgotten.
    private func settle(_ engine: StudioEngine) async throws {
        for a in try ledger.open() {
            if !a.pressed { try ledger.end(a.id, .dropped) }
            else if let s = try? await engine.short(a.short), s.hasAll(a) { try ledger.end(a.id, .done); try? FileManager.default.removeItem(at: Self.stage(a)) }
        }
    }

    private func work(_ id: String) async throws {
        let studio = StudioModel.shared, engine = try await studio.ready()
        while true {
            try await settle(engine)
            let s = try await engine.short(id)
            guard s.state == .picture && s.picture == nil || s.state == .clips && !s.clipsMissing.isEmpty else { return }
            let there = try ledger.open(short: id)
            if let there { try await engine.stillFits(there) }
            let ready = try await engine.flowStarts(id)
            await studio.refresh()   // the page stops watching Downloads
            let a = if let there { there } else { try await send(ready, engine) }
            open = a
            let media = try await wait(for: a, soon: there != nil)
            try await engine.stillFits(a)
            let here = try await engine.short(id).has(a)
            let files = try await fetch(a, media.filter { !here.contains($0) }, of: media.count)
            line = "Checking the files…"
            let made = try await engine.addFromFlow(files, for: a)
            // What did arrive is in the Short; a later try hands in only the rest.
            guard made.hasAll(a) else { throw StudioError(made.refused.first ?? "Some files from Flow can't be used.") }
            try ledger.end(a.id, .done); open = nil
            try? FileManager.default.removeItem(at: Self.stage(a))
            await studio.refresh()
            if made.state == .picture, let p = made.picture {
                guard !StudioPrefs.flowAsks else { studio.tell(id, "Your picture is ready", "Does your presenter look right?"); return }
                _ = try await engine.useFromFlow(a, [p])
                await studio.refresh()
                continue
            }
            // Only when every clip clearly says its own line; else the owner looks at the order.
            if made.fromFlow?.sure == true, made.clipsMissing.isEmpty { _ = try await engine.useFromFlow(a, made.clips.compactMap { $0?.picture }); await studio.refresh() }
            else { studio.tell(id, "Your clips are here", "Look at their order, then use them.") }
            return
        }
    }

    private static func stage(_ a: FlowAttempt) -> URL { StudioPrefs.flowFolder.appending(path: a.id, directoryHint: .isDirectory) }

    /// One visit: prepare everything, write the attempt down, press create once.
    private func send(_ s: Short, _ engine: StudioEngine) async throws -> FlowAttempt {
        let studio = StudioModel.shared, account = StudioPrefs.account
        guard let mark = account.flowMark, let project = account.flowProject.flatMap(FlowAddress.project) else { throw StudioError("Choose your Flow account and project first.") }
        guard let words = studio.text(s), let picture = StudioCommands.addPicture(s, await engine.folder(s.id)) else { throw StudioError("The text or the picture for this step is missing.") }
        let jpeg = try await Task.detached { try Data(contentsOf: picture, options: .mappedIfSafe) }.value, name = StudioEngine.flowName(jpeg)
        let all = s.state == .clips && s.redo == nil && studio.site?.allClipsFirst == true && s.clipsArrived == 0
        let part = s.state == .picture ? FlowAttempt.picture : all ? FlowAttempt.allClips : s.clipsMissing.first ?? 0
        let count = all ? s.lines.count : 1
        let expected = s.state == .picture ? studio.site?.creditsPerPicture ?? 0 : (studio.site?.creditsPerClip ?? 0) * count
        guard s.state == .picture || expected > 0 else { throw StudioError("Studio doesn't know what this uses on Flow.") }
        let ledger = ledger
        return try await visit(project, mark: mark, front: true) { robot in
            await self.say("Reading your credits…")
            let balance = try await robot.balance()
            await self.remember(balance, account.id)
            guard balance.credits >= expected else { throw StudioError("Flow shows \(balance.credits) credits; about \(expected) are needed. Nothing was started.", final: true) }
            await self.say("Adding the picture and the text…")
            try await robot.clearBox(); try await robot.agentOn()
            try await robot.attach(jpeg, name: name)
            try await robot.write(words)
            let ready = try await robot.wait(15, "Flow's create button isn't ready.") { v -> (FlowView.Item)? in v.attached == 1 ? v.item(.startGeneration) : nil }
            let now = try await robot.look(), media = FlowMedia.all(now)
            guard !FlowAsk.shows(now) else { throw StudioError(FlowBlock.question.text) }
            guard !media.contains(nil), now.percents.isEmpty else { throw StudioError("Something else is being made in this Flow project, or Studio can't tell its pictures apart. Nothing was started.") }
            // Stopped or changed while the page was being filled: nothing is pressed.
            guard try await engine.short(s.id).revision == s.revision else { throw StudioError("This Short changed in the meantime, so nothing was started.", final: true) }
            try Task.checkCancellation()
            let a = FlowAttempt(short: s.id, part: part, count: count, account: mark, project: project, before: media.compactMap { $0 }, failuresBefore: now.failures, balance: balance.credits, expected: expected, print: s.flowPrint(part))
            let ticket = try ledger.begin(a), payer = robot.with(.spend(ticket))
            await self.say("Starting it on Flow…")
            do { try await payer.press(.startGeneration, ready) } catch {
                if ticket.isUnused { try? ledger.end(a.id, .dropped) }   // surely not pressed
                throw error
            }
            await self.sent(a)
            guard try await payer.started(a) else { throw StudioError("Flow didn't show that it started. It won't be pressed again; Studio can look once more.") }
            return a
        }
    }

    /// Short looks with pauses in between, without the mouse and without coming to the front.
    private func wait(for a: FlowAttempt, soon: Bool) async throws -> [String] {
        var first = soon
        while true {
            line = a.count == 1 ? "Flow is making it. You can use your Mac." : "Flow is making \(a.count) clips. You can use your Mac."
            if !first { try await Task.sleep(for: .seconds(45)) }
            first = false
            let ledger = ledger
            enum Seen: Sendable { case verdict(FlowAttempt.Verdict), asks }
            let seen = try await visit(a.project, mark: a.account, front: false) { robot -> Seen in
                var last: FlowAttempt.Verdict?
                for _ in 0..<4 {
                    let v = try await robot.look()
                    if let b = FlowBlock.of(v, mark: a.account, project: a.project, ours: FlowAsk.decide(v, expected: a.expected) != .none) { throw StudioError(b.text) }
                    if FlowAsk.decide(v, expected: a.expected) != .none { return .asks }
                    let now = a.verdict(v)
                    if case .working(.some) = now { return .verdict(now) }
                    // The same answer twice: a page that is still drawing isn't believed.
                    if now == last { return .verdict(now) }
                    last = now
                    try await Task.sleep(for: .seconds(4))
                }
                return .verdict(.working(nil))
            }
            switch seen {
            case .asks:
                _ = try await visit(a.project, mark: a.account, front: true) { robot in try await robot.with(.spend(ledger.later(a))).answerAsk(try await robot.look(), a) }
            case .verdict(.working): continue
            case .verdict(.ready(let media)): return media
            case .verdict(.nothing): unclear = true; throw StudioError("Flow shows nothing new. Look at your project there: if nothing was made, you can start it again.")
            case .verdict(.stop(let why)): throw StudioError(why)
            }
        }
    }

    /// Downloads each new one; what is here already stays. Safari is free again between two of them.
    private func fetch(_ a: FlowAttempt, _ media: [String], of all: Int) async throws -> [(media: String, file: URL)] {
        let stage = Self.stage(a), here = (try ledger.open(short: a.short))?.files ?? [:]
        var out: [(media: String, file: URL)] = []
        for (n, m) in media.enumerated() {
            if let name = here[m], case let f = stage.appending(path: name), FileManager.default.fileExists(atPath: f.path) { out.append((m, f)); continue }
            let text = all == 1 ? "Downloading it…" : "Downloading clip \(n + 1 + all - media.count) of \(all)…"
            let f = try await save(m, a.project, mark: a.account, text, endings: a.part == FlowAttempt.picture ? StudioRules.pictureEndings : StudioRules.clipEndings, to: stage)
            try ledger.keep(a.id, media: m, file: f.lastPathComponent)
            out.append((m, f))
        }
        if let account = StudioPrefs.accounts.first(where: { $0.flowMark == a.account })?.id,
           let b = try? await visit(a.project, mark: a.account, front: false, { try await $0.balance() }) { remember(b, account) }
        try Task.checkCancellation()
        return out
    }

    /// One file, in up to three short visits: after the press Safari is held only until the download runs, at most four minutes.
    private func save(_ media: String, _ project: String, mark: String?, _ text: String, endings: Set<String>, to folder: URL) async throws -> URL {
        let hd = StudioPrefs.flowHD
        for turn in 0..<3 {
            line = text
            let before = try await visit(project, mark: mark, front: true) { try await Self.press(media, robot: $0, hd: hd, endings: endings) }
            if turn < 2 { line = "Flow is preparing the file. You can use your Mac." }
            if let f = try await Self.collect(before, endings: endings, to: folder) { return f }
        }
        throw FlowStuck("No finished download from Flow arrived in Downloads. Safari has to save its downloads there. Files from anywhere else weren't touched.")
    }

    /// Presses one download and stays until it runs, so the page isn't closed under it. Gives back what was in Downloads before.
    nonisolated static func press(_ media: String, robot: FlowRobot, hd: Bool, endings: Set<String>, downloads: URL = .downloadsDirectory, limit: Duration = .seconds(240), stay: Duration = .seconds(20)) async throws -> Set<String> {
        let fm = FileManager.default
        guard let before = try? Set(fm.contentsOfDirectory(atPath: downloads.path)) else { throw StudioError("Studio can't look into Downloads. Allow it in System Settings → Privacy & Security → Files and Folders.") }
        let end = try await robot.download(media, hd: hd) ? ContinuousClock.now + limit : ContinuousClock.now + min(limit, .seconds(40))
        var runs: ContinuousClock.Instant?
        while ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(500))
            switch state(before, endings, downloads) {
            case .one, .many: return before
            case .growing:
                // A file the page puts together itself is done within moments; a real download goes on without the page.
                if let runs, runs.duration(to: .now) > stay { return before }
                runs = runs ?? .now
            case .waiting: runs = nil
            }
        }
        return before
    }

    private nonisolated static func state(_ before: Set<String>, _ endings: Set<String>, _ downloads: URL) -> FlowDownload {
        FlowDownload.state(before: before, now: (try? FileManager.default.contentsOfDirectory(atPath: downloads.path)) ?? [], endings: endings) { FlowDownload.origins(of: downloads.appending(path: $0)) }
    }

    /// Takes exactly the one new, finished file from Flow out of Downloads, without Safari. Nil: none came within `idle`.
    nonisolated static func collect(_ before: Set<String>, endings: Set<String>, to folder: URL, downloads: URL = .downloadsDirectory, limit: Duration = .seconds(600), idle: Duration = .seconds(30)) async throws -> URL? {
        let fm = FileManager.default, end = ContinuousClock.now + limit
        var size = -1, quiet = ContinuousClock.now + idle
        while ContinuousClock.now < end, ContinuousClock.now < quiet {
            try await Task.sleep(for: .seconds(1))
            switch state(before, endings, downloads) {
            case .waiting: size = -1
            case .growing: size = -1; quiet = .now + idle
            case .many: throw StudioError("More than one new file from Flow arrived in Downloads, so Studio can't tell which one is right. Drop the right ones here.")
            case .one(let name):
                quiet = .now + idle
                let file = downloads.appending(path: name), v = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard v?.isRegularFile == true, v?.isSymbolicLink != true, let now = v?.fileSize, now > 0, now == size else { size = v?.fileSize ?? -1; continue }
                let target = folder.appending(path: "\(UUID().uuidString.prefix(8).lowercased()).\(file.pathExtension.lowercased())")
                do {
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    try fm.moveItem(at: file, to: target)
                } catch { throw StudioError("The downloaded file can't be moved into Studio's folder.") }
                return target
            }
        }
        return nil
    }

    // MARK: Safari

    /// One visit to Flow: own tab, closed on every path, Safari free again afterwards. `front`: the mouse is needed.
    private func visit<T: Sendable>(_ address: String, mark: String?, front: Bool, _ job: @escaping @Sendable (FlowRobot) async throws -> T) async throws -> T {
        let before = NSWorkspace.shared.frontmostApplication, session = SafariAuto.Session(job: "studio-flow")
        // The window the owner had, made to fill its screen while Studio works, and put back afterwards.
        var page: SafariAuto.Tab?, had: CGRect?
        func leave() async {
            if let had, let page { await page.restoreWindow(had) }
            await session.exit()
            if front, let before, before.bundleIdentifier != "com.apple.Safari", NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Safari" { before.activate() }
        }
        do {
            try await session.enter(timeout: 300)
            try Task.checkCancellation()
            let tab = SafariFlowTab(tab: try await session.open(url: address, needle: "flow.google.com", seconds: 40))
            page = tab.tab
            let mouse = SystemFlowMouse { on in Task { @MainActor in self.paused = on } }
            let robot = FlowRobot(tab: tab, mouse: mouse, gate: front && mark != nil ? .prepare : .look, mark: mark, project: FlowAddress.project(address))
            if front {
                guard await tab.show() else { throw StudioError("Studio's tab in Safari can't be brought to the front.") }
                // Flow lays its page out by the window's size: in a small one, panels fold away and buttons move.
                // Where this can't be done (a full-screen window), Studio works with the window as it is.
                if let now = await tab.tab.windowFrame(),
                   let full = FlowGeometry.filling(now, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) }), full != now {
                    had = now   // noted first: the window is put back even when the answer to the change is lost
                    _ = await tab.tab.windowFrame(to: full)
                    try await Task.sleep(for: .seconds(1))
                }
            }
            _ = try await robot.arrive()
            let r = try await job(robot)
            await leave()
            return r
        } catch {
            await leave()
            if error is CancellationError || (error as? StudioError)?.final == true { throw error }
            throw FlowStuck(error is SafariAuto.Failure ? SafariFlowTab.plain(error) : StudioModel.plain(error))
        }
    }

    private func say(_ text: String) { line = text }
    private func sent(_ a: FlowAttempt) { open = a }

    /// What Flow's own page says replaces the typed number.
    private func remember(_ b: FlowBalance, _ account: String) {
        guard var a = StudioPrefs.accounts.first(where: { $0.id == account }) else { return }
        a.left = b.credits; a.day = Date.now.localDay
        if let at = b.resets { a.resets = at.timeIntervalSince1970 }
        StudioPrefs.save(a)
    }

    // MARK: Checking, without using anything

    /// Opens Flow, reads the account and the credits, and looks whether the buttons can be found and reached. `downloads`: how
    /// many of the project's own pictures or clips to save into `folder`. Nothing here can make, add or agree to anything.
    func check(project: String? = nil, downloads: Int = 0, folder: URL? = nil, upload: URL? = nil) {
        guard StudioPrefs.isOn, task == nil else { return }
        checking = true; checkProblem = nil; report = nil; found = nil; line = "Opening Google Flow…"
        let account = StudioPrefs.account
        let address = project ?? account.flowProject.flatMap(FlowAddress.project) ?? FlowAddress.home
        begin {
            await StudioModel.shared.refresh()   // the page stops watching Downloads
            let seen = try await self.visit(address, mark: nil, front: true) { robot in try await Self.look(robot, self, account, upload) }
            var r = seen.value
            if downloads > 0 {
                let to = folder ?? FileManager.default.temporaryDirectory.appending(path: "studio-flow-check-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory), n = min(downloads, seen.media.count)
                var files: [String] = []
                do {
                    for m in seen.media.prefix(n) {
                        files.append(try await self.save(m, address, mark: nil, "Downloading \(files.count + 1) of \(n)…", endings: StudioRules.clipEndings.union(StudioRules.pictureEndings), to: to).path)
                    }
                } catch { try Task.checkCancellation(); r["download_problem"] = StudioModel.plain(error) }
                r["downloaded"] = files
            }
            self.report = r
        }
    }

    private struct Report: @unchecked Sendable { let value: [String: Any], media: [String] }

    private nonisolated static func look(_ robot: FlowRobot, _ me: StudioFlow, _ account: StudioAccount, _ upload: URL?) async throws -> Report {
        let v = try await robot.look()
        guard let who = FlowIdentity(label: v.account) else { throw StudioError(FlowBlock.noAccount.text) }
        let project = FlowAddress.project(v.url)
        await me.saw(.init(name: who.name, mark: who.mark, credits: nil, project: project))
        var r: [String: Any] = ["accessibility": AXIsProcessTrusted(), "safari": true, "project_open": project != nil,
                                "account": account.flowMark == nil ? "readable, not chosen yet" : account.flowMark == who.mark ? "the chosen one" : "another one than chosen",
                                "credits_used": 0]
        do {
            let b = try await robot.balance()
            await me.saw(.init(name: who.name, mark: who.mark, credits: b.credits, project: project))
            r["credits"] = b.credits; if let at = b.resets { r["credits_reset_at"] = at.ISO8601Format() }
            if account.flowMark == who.mark { await me.remember(b, account.id) }
        } catch { r["credits_problem"] = StudioModel.plain(error) }
        let media = FlowMedia.all(v), names = media.compactMap { $0 }
        r["buttons_found"] = [FlowTarget.accountDetails, .addIngredients, .clearPrompt, .agentSwitch, .startGeneration].reduce(into: [String: Int]()) { $0[$1.name] = v.found($1).count }
        r["prompt_boxes"] = v.boxes
        r["pictures_and_clips"] = ["shown": media.count, "told_apart": Set(names).count]
        // Looked at only: this finds out whether the mouse would reach it.
        // A greyed button can't be hit by a mouse, so an empty box gets a test line, which is cleared again. Never over a draft.
        let first = try await robot.look(), hand = robot.with(.prepare)
        let type = first.found(.startGeneration).first?.on == false && FlowName.plain(first.written).isEmpty && first.attached == 0
        if !first.found(.startGeneration).isEmpty {
            do {
                if type { try await hand.write("Studio check, not sent") }
                if let start = try await robot.look().found(.startGeneration).first {
                    let aim = try await robot.mouse.aim(FlowTarget.startGeneration.name) { try await robot.spot(start) }
                    r["create_button_reachable"] = aim.found
                    if !aim.found { r["create_button_problem"] = aim.there }
                }
            } catch { r["create_button_problem"] = StudioModel.plain(error) }
            if type { do { try await hand.clearBox() } catch { r["clear_problem"] = StudioModel.plain(error) } }
        }
        // The upload on its own, when asked: the picture is put by the prompt box and taken out again. Costs nothing.
        if let upload {
            let now = try await robot.look()
            if FlowName.plain(now.written).isEmpty, now.attached == 0 {
                do {
                    let jpeg = try Data(contentsOf: upload, options: .mappedIfSafe)
                    try await hand.attach(jpeg, name: StudioEngine.flowName(jpeg))
                    r["picture_upload"] = try await robot.look().attached > 0 ? "added by the prompt box" : "not seen by the prompt box"
                } catch { r["upload_problem"] = StudioModel.plain(error) }
                do { try await hand.clearBox() } catch { r["clear_problem"] = StudioModel.plain(error) }
            } else { r["upload_problem"] = "Flow's prompt box already has something in it." }
        }
        return Report(value: r, media: names)
    }
    private func saw(_ f: Found) { found = f }

    /// The owner's click on "Use this account". Only the page calls it.
    func useFound() {
        guard let f = found, let project = f.project else { return }
        var a = StudioPrefs.account
        a.flowMark = f.mark; a.flowProject = project
        if let n = f.credits { a.left = n; a.day = Date.now.localDay }
        StudioPrefs.save(a)
        UserDefaults.standard.set(true, forKey: StudioPrefs.flowAgreedKey)
        checkProblem = nil
    }
}
