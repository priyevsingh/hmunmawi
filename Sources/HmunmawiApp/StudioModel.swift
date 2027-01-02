import AppKit
import HmunmawiCore
import HmunmawiStudio
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

/// Studio's choices. Kept in the app's preferences, so they are part of every backup; nothing here is a secret.
enum StudioPrefs {
    static let onKey = "HMStudio"
    /// Off by default. Off: no page, no work, no folder or file is looked at.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: onKey) }

    static var defaultRoot: URL { URL.homeDirectory.appending(path: "Movies/Hmunmawi Studio", directoryHint: .isDirectory) }
    static var root: URL {
        guard let p = UserDefaults.standard.string(forKey: "HMStudioFolder"), p.hasPrefix("/") else { return defaultRoot }
        return URL(fileURLWithPath: p, isDirectory: true)
    }
    static var site: String { UserDefaults.standard.string(forKey: "HMStudioSite") ?? "flow" }
    static var otherAddress: URL? { UserDefaults.standard.string(forKey: "HMStudioSiteAddress").flatMap(InputCheck.httpsURL) }
    static var siteChosen: Bool { UserDefaults.standard.string(forKey: "HMStudioSite") != nil }
    static var kids: Bool? { UserDefaults.standard.object(forKey: "HMStudioKids") as? Bool }
    static var days: Set<Int> { Set((UserDefaults.standard.array(forKey: "HMStudioDays") as? [Int] ?? []).filter { (1...7).contains($0) }) }
    static var minute: Int { UserDefaults.standard.object(forKey: "HMStudioMinute") as? Int ?? 19 * 60 }
    static let accountsKey = "HMStudioAccounts", accountKey = "HMStudioAccount"

    /// The owner's accounts at the video website: a name and what they typed. Never a password.
    /// The single credits entry kept before there were accounts becomes the first one.
    static var accounts: [StudioAccount] {
        let d = UserDefaults.standard
        if let data = d.data(forKey: accountsKey), let all = decoded(data), !all.isEmpty { return all }
        return [StudioAccount(id: "1", name: "Account 1", left: d.object(forKey: "HMStudioCredits") as? Int,
                              day: d.string(forKey: "HMStudioCreditsDay") ?? "", resets: d.double(forKey: "HMStudioCreditsResets"))]
    }
    private static let lastAccounts = Mutex<(data: Data, all: [StudioAccount]?)?>(nil)
    /// Read on every keystroke of the page, so the same bytes are decoded once.
    private static func decoded(_ data: Data) -> [StudioAccount]? {
        lastAccounts.withLock { last in
            if let last, last.data == data { return last.all }
            let all = try? JSONDecoder().decode([StudioAccount].self, from: data)
            last = (data, all)
            return all
        }
    }
    static var account: StudioAccount {
        let all = accounts, id = UserDefaults.standard.string(forKey: accountKey)
        return all.first { $0.id == id } ?? all[0]
    }
    static func saveAccounts(_ all: [StudioAccount]) {
        let d = UserDefaults.standard
        guard !all.isEmpty, let data = try? JSONEncoder().encode(all) else { return }
        d.set(data, forKey: accountsKey)
        for old in ["HMStudioCredits", "HMStudioCreditsDay", "HMStudioCreditsResets"] { d.removeObject(forKey: old) }
    }
    static func save(_ account: StudioAccount) { saveAccounts(accounts.map { $0.id == account.id ? account : $0 }) }
    static func use(_ id: String) { UserDefaults.standard.set(id, forKey: accountKey) }

    nonisolated static func newAccountName(_ all: [StudioAccount]) -> String {
        var n = 1
        while all.contains(where: { $0.name.caseInsensitiveCompare("Account \(n)") == .orderedSame }) { n += 1 }
        return "Account \(n)"
    }

    /// Another account that has enough for a Short, the fullest first. One whose reset day has passed is unknown, so it is not offered.
    nonisolated static func otherAccount(_ all: [StudioAccount], than id: String, needing n: Int, now: Date = .now) -> StudioAccount? {
        guard let current = all.first(where: { $0.id == id }), let left = current.left, left < n,
              current.resets == 0 || current.resets > now.timeIntervalSince1970 else { return nil }
        return all.filter { $0.id != id && ($0.left ?? 0) >= n && ($0.resets == 0 || $0.resets > now.timeIntervalSince1970) }
            .max { ($0.left ?? 0) < ($1.left ?? 0) }
    }

    static var credits: (left: Int, day: String)? { account.left.map { ($0, account.day) } }
    /// When the chosen account's credits reset, as the owner copied it from there. Nil when not given.
    static var creditsReset: Date? { account.resets > 0 ? Date(timeIntervalSince1970: account.resets) : nil }

    /// "Resets 28 January at 2:22 PM, in 27 days."
    nonisolated static func resetText(_ reset: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        guard reset > now else { return "The reset day has passed." }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: reset)).day ?? 0
        let away = days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
        return "Resets \(reset.formatted(.dateTime.day().month(.wide).hour().minute())), \(away)."
    }

    /// The line under an idea: what a Short uses, what is left, and when that changes. Nothing is guessed after a reset.
    nonisolated static func creditsLine(perShort n: Int, left: Int?, reset: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
        let plain = "Uses about \(n) credits at the video website."
        guard let left else { return reset.map { "\(plain) \(resetText($0, now: now, calendar: calendar))" } ?? plain }
        if let reset, reset <= now { return "\(plain) Your credits have reset since you typed \(left): type the new number in Studio settings." }
        let shorts = n > 0 ? left / n : 0
        let first = n > 0 && shorts == 0 ? "Not enough credits for a Short: \(left) left, about \(n) needed."
            : "Uses about \(n) of your \(left) credits\(n > 0 ? ", enough for about \(shorts) \(shorts == 1 ? "Short" : "Shorts")" : "")."
        return reset.map { "\(first) \(resetText($0, now: now, calendar: calendar))" } ?? first
    }

    /// The owner's wish for place and outfit, followed when a Short's own field is left empty.
    static var usualLook: String { StudioScript.clean(UserDefaults.standard.string(forKey: "HMStudioUsualLook") ?? "", 300) }

    /// The mood chosen for an app. Without one, the usual wish counts as before.
    static let moodsKey = "HMStudioMoods"
    static func mood(_ app: String) -> StudioMood? { (UserDefaults.standard.dictionary(forKey: moodsKey)?[app] as? String).flatMap(StudioMood.init) }
    static func setMood(_ mood: StudioMood?, _ app: String) {
        var all = UserDefaults.standard.dictionary(forKey: moodsKey) as? [String: String] ?? [:]
        all[app] = mood?.rawValue
        UserDefaults.standard.set(all, forKey: moodsKey)
    }

    static var youTube: Bool { UserDefaults.standard.bool(forKey: "HMStudioYouTube") }
    static var youTubeAnswered: Bool { UserDefaults.standard.object(forKey: "HMStudioYouTube") != nil }
    static var language: String { UserDefaults.standard.string(forKey: "HMStudioLanguage") ?? "en-US" }

    static var folder: URL { URL.hmSupport.appending(path: "Studio", directoryHint: .isDirectory) }
    static var presenter: URL { folder.appending(path: "presenter.jpg") }

    static func settings() -> StudioSettings {
        StudioSettings(root: root, language: language, plan: days.isEmpty ? nil : PostingPlan(days: days, minute: minute), madeForKids: kids)
    }
}

/// Rows of the Shorts in the app's own database.
struct StudioStoreIndex: ShortIndex {
    let store: Store
    func rows() async throws -> [ShortRow] {
        let d = JSONDecoder()
        return try await store.studioRows().compactMap { try? d.decode(ShortRow.self, from: Data($0.utf8)) }
    }
    func put(_ row: ShortRow) async throws {
        try await store.putStudioRow(id: row.id, updated: Millis(row.updated.timeIntervalSince1970 * 1000), row: String(decoding: JSONEncoder().encode(row), as: UTF8.self))
    }
}

/// Upload addresses count as secrets: Keychain only, never a file.
struct StudioKeychain: StudioVault {
    static let area = "studio-upload"
    func get(_ name: String) -> String? { (try? KeychainSecretStore().peekSecret(plugin: Self.area, name: name)) ?? nil }
    func set(_ name: String, _ value: String) throws { try KeychainSecretStore().setSecret(value, plugin: Self.area, name: name) }
    func remove(_ name: String) { KeychainSecretStore().deleteSecret(plugin: Self.area, name: name) }
}

struct StudioNetwork: StudioTransport {
    /// Redirects are refused and answers are capped there.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { try await URLSessionTransport().send(request) }
}

/// One account at the video website.
struct StudioAccount: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var left: Int?
    /// The day the number was typed.
    var day = ""
    /// When it resets, in seconds since 1970; 0 when not given.
    var resets = 0.0
    /// For Google Flow: the project's address, and a fingerprint of the signed-in account (never its address). Missing until chosen.
    var flowProject: String?
    var flowMark: String?
}

/// A topic the user or an agent wrote down.
struct StudioTopic: Codable, Identifiable, Equatable {
    var id = UUID().uuidString.lowercased()
    var app: String
    var text: String
}

/// What the Studio page shows. It only mirrors the engine: every file, hash and helper job runs there, off the main thread.
@MainActor @Observable
final class StudioModel {
    static let shared = StudioModel()

    private(set) var engine: StudioEngine?
    private(set) var rows: [ShortRow] = []
    /// The Short on the page.
    var short: Short?
    private(set) var folder: URL?
    private(set) var progress: [String: Double] = [:]
    private(set) var waiting: String?
    private(set) var shown: ShownShort?
    /// The hashes of the video and cover on screen: the player is made anew when they change.
    private(set) var files: ShownFiles?
    /// The button works only for a version that was looked at.
    var mayApprove: Bool { shown.map { !$0.changed && $0.files == files } == true && busy == nil }
    /// Why it can only be saved, or what is missing for the Yes.
    private(set) var publishProblem: String?
    private(set) var looking = false
    private(set) var busy: String?
    var message: String?
    private(set) var sites: StudioSites?
    private(set) var topics: [StudioTopic] = []
    private(set) var old: [ShortRow] = []
    private(set) var uploading = false
    /// A paid call is on its way right now.
    private(set) var paying = false
    /// Quitting now would cut something off.
    var outside: Bool { uploading || paying }
    /// Limit, cost and switch from the protected record.
    var money = StudioLedger.State()
    /// Services with a saved Studio key.
    var keys: Set<StudioServiceID> = []
    /// The paid buttons on the page, always those of the step the Short is at.
    var offers: PaidOffers {
        get { short.map(fixedOffers.fitting) ?? PaidOffers() }
        set { fixedOffers = newValue }
    }
    private var fixedOffers = PaidOffers()
    var picking = false
    private(set) var settingCover = false
    private(set) var hasPresenter = false
    /// Counts up with every new presenter picture, so the old one isn't shown from memory.
    private(set) var presenterTurn = 0
    /// What is still to choose before the first Short.
    private(set) var setupOpen = true
    var channelName: String?
    /// A sign-in waits for the owner's browser.
    var signing: Bool { signTask != nil }
    var signTask: Task<YouTubeSignedIn, any Error>?
    var signAddress: URL?
    /// Shorts on the channel that weren't made here, posting days without one, and whether videos on YouTube may be changed.
    var elsewhere: [ChannelShort] = []
    var emptyDays: [Date] = []
    var mayChange = false
    @ObservationIgnored var dayWatch: Task<Void, Never>?
    /// Whether percent watched can be read.
    var watchedState = WatchedState.unknown
    /// The page is the one on screen (the window may still be behind others).
    var pageShown = false { didSet { if pageShown, !oldValue { Task { await looked() } } } }

    private var opening: Task<StudioEngine, any Error>?
    /// Studio was switched off; this one only fetches what is already paid and then rests. Switched on again, it goes on.
    private var resting: StudioEngine?
    private var closing: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    private var pickup: StudioDownloads?
    private var awake: (any NSObjectProtocol)?
    private var afterUpload: [() -> Void] = []
    private var powerWatch: [any NSObjectProtocol] = []

    // MARK: On and off

    /// The engine, started on first use. Throws while Studio is off or the app is still opening its database.
    func ready() async throws -> StudioEngine {
        guard StudioPrefs.isOn else { throw StudioError("Studio is off.") }
        if let engine { return engine }
        if let opening { return try await opening.value }
        guard let store = AppDelegate.model?.liveStore else { throw StudioError("The app is still starting. Try again in a moment.") }
        let rested = resting, closed = closing
        let t = Task { () throws -> StudioEngine in
            await closed?.value
            let e = rested ?? Self.make(store)
            try await e.open()
            return e
        }
        opening = t
        defer { opening = nil }
        let e = try await t.value
        guard StudioPrefs.isOn else { closing = Task { await e.close() }; resting = e; throw StudioError("Studio is off.") }
        if engine == nil { engine = e; resting = nil; listen(e); watchPower(e); load(); watchDays() }
        return e
    }

    private static func make(_ store: Store) -> StudioEngine {
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/hmunmawi-studio-helper")
        return StudioEngine(.init(index: StudioStoreIndex(store: store), vault: StudioKeychain(),
                                  youTube: YouTubeClient(signIn: { StudioPrefs.youTube ? Self.signInInUse() : nil }, transport: StudioNetwork()),
                                  helper: StudioHelper(program: helper), privateFolder: StudioPrefs.folder.appending(path: "Approved", directoryHint: .isDirectory),
                                  settings: { StudioPrefs.settings() }, wordProblem: { Wording.rules.problem($0) }, waitReason: { Self.waitReason() }, paying: StudioMoney.paying()))
    }

    /// Unit tests only: an engine with stand-ins for the website's files and YouTube.
    func attach(testEngine e: StudioEngine) async { resting = nil; paying = false; engine = e; listen(e); load(); await refresh() }

    /// Called once after launch, only when Studio is on: finishes what was cut off.
    func startIfOn() {
        guard StudioPrefs.isOn else {
            // Off, but something paid is still at the service: it is fetched, then nothing runs any more.
            guard StudioPrefs.openRuns, let store = AppDelegate.model?.liveStore else { return }
            Task {
                try? await Task.sleep(for: .seconds(6))
                guard !StudioPrefs.isOn, engine == nil, resting == nil else { return }
                let e = Self.make(store)
                resting = e; listen(e); try? await e.collectOnly()
            }
            return
        }
        Task { try? await Task.sleep(for: .seconds(6)); _ = try? await ready() }
    }

    func setOn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: StudioPrefs.onKey)
        if on { Task { await act { _ = $0 } } } else {
            pickup = nil; cancelSignIn(); dayWatch?.cancel(); elsewhere = []; emptyDays = []; mayChange = false; watchedState = .unknown; StudioFlow.shared.stop()
            for w in powerWatch { NotificationCenter.default.removeObserver(w) }
            powerWatch = []
            // Kept: a paid call is left to finish, and it says so here.
            if let e = engine { resting = e; closing = Task { await e.close() } }
            uploading = false; settled()
            engine = nil; offers = PaidOffers(); money = .init(); short = nil; shown = nil; files = nil; rows = []; trail = []; progress = [:]; publishProblem = nil; sites = nil; topics = []
        }
    }

    nonisolated static func waitReason() -> String? {
        let p = ProcessInfo.processInfo
        if p.isLowPowerModeEnabled { return "Your Mac is in Low Power Mode, so this waits." }
        return [.serious, .critical].contains(p.thermalState) ? "Your Mac is hot, so this waits until it has cooled down." : nil
    }

    private func watchPower(_ e: StudioEngine) {
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            powerWatch.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in Task { await e.wake() } })
        }
    }

    private func load() {
        if let url = BundledFile.url("studio-sites.json"), let data = try? Data(contentsOf: url) { sites = try? StudioSites(data: data) }
        topics = (try? JSONDecoder().decode([StudioTopic].self, from: Data(contentsOf: Self.topicsFile))) ?? []
        settingsChanged()
    }

    // MARK: Settings

    func settingsChanged() {
        hasPresenter = FileManager.default.fileExists(atPath: StudioPrefs.presenter.path)
        checkSetup()
        if !StudioPrefs.youTube { channelName = nil }
        if short?.state == .ready { Task { await refresh() } }
    }

    func checkSetup() {
        let open = !(hasPresenter && (StudioPrefs.withKey ? keyReady : StudioPrefs.siteChosen) && StudioPrefs.youTubeAnswered)
        if open != setupOpen { setupOpen = open }
    }

    /// Only after the owner said they have the rights to the picture.
    func choosePresenter() async {
        guard let file = Self.pickFile([.png, .jpeg, .heic], "Choose the picture of your presenter") else { return }
        await act("Checking the picture…") { e in
            try FileManager.default.createDirectory(at: StudioPrefs.folder, withIntermediateDirectories: true)
            try await e.importPicture(file, to: StudioPrefs.presenter)
            self.presenterTurn += 1
        }
        settingsChanged()
    }

    nonisolated static func savedSignIn() -> String? { (try? KeychainSecretStore().peekSecret(plugin: "youtube", name: "signIn")) ?? nil }

    /// Uses the Google sign-in that is there already, Studio's own or the saved one. Nil when it works, else why videos can only be saved for now.
    func connectYouTube(read: @escaping @Sendable () -> String? = { StudioModel.signInInUse() }) async -> String? {
        guard busy == nil else { return nil }
        busy = "Asking YouTube…"; defer { busy = nil }
        // The Keychain can take its time, so it is never asked on the main thread.
        guard let saved = await Task.detached(operation: read).value, !saved.isEmpty else {
            return Self.noSignIn
        }
        let client = YouTubeClient(signIn: { saved }, transport: StudioNetwork())
        do {
            if let p = try await client.missingRights() { return p }
            channelName = try await client.channel().title
            UserDefaults.standard.set(true, forKey: "HMStudioYouTube")
            await engine?.newSignIn()
            settingsChanged()
            return nil
        } catch { return Self.plain(error) }
    }

    /// Studio stops using the sign-in. The saved sign-in itself belongs to the YouTube connection and stays.
    func withoutYouTube() { UserDefaults.standard.set(false, forKey: "HMStudioYouTube"); settingsChanged() }

    static func pickFile(_ types: [UTType], _ title: String, folder: Bool = false) -> URL? {
        // The window that asked (Settings) comes back to the front afterwards, not the main window.
        let asker = NSApp.keyWindow
        defer { asker?.makeKeyAndOrderFront(nil) }
        let p = NSOpenPanel()
        p.message = title; p.canChooseFiles = !folder; p.canChooseDirectories = folder; p.canCreateDirectories = folder; p.allowsMultipleSelection = false
        if !folder { p.allowedContentTypes = types }
        return p.runModal() == .OK ? p.url : nil
    }

    /// A Short whose folder was moved, or that is missing after a restore.
    func removeFromList(_ id: String) async {
        if await act(nil, { try await $0.removeFromList(id) }) {
            if short?.id == id { await open_(nil, remember: false) }
            await refresh()
        }
    }

    func findFolder() async {
        guard let folder = Self.pickFile([], "Choose the folder of the Short", folder: true) else { return }
        await act { self.short = try await $0.found(folder) }
    }

    private var heard: ObjectIdentifier?
    private func listen(_ e: StudioEngine) {
        // The same engine is heard once, also when Studio was off in between.
        guard heard != ObjectIdentifier(e) else { Task { await refresh() }; return }
        heard = ObjectIdentifier(e); listening?.cancel()
        listening = Task { [weak self] in
            await self?.refresh()
            for await event in e.events {
                guard let self, !Task.isCancelled else { return }
                await self.take(event)
            }
        }
    }

    /// Nothing is on its way any more: the Mac may sleep, and an app update that waited goes on.
    private func settled() {
        guard !outside else { return }
        sleepAllowed()
        let after = afterUpload; afterUpload = []; for f in after { f() }
    }

    private func take(_ event: StudioEngine.Event) async {
        switch event {
        case .paying(let on): paying = on; if on { stayAwake() } else { settled() }; await refresh(); return
        case .collecting(let on):
            if StudioPrefs.openRuns != on { UserDefaults.standard.set(on, forKey: "HMStudioOpenRuns") }
            return
        default: guard engine != nil else { return }   // switched off: nothing is shown or told
        }
        switch event {
        case .paying, .collecting: break
        case .look(let id): await refresh(); tell(id, "Your picture is ready", "Does your presenter look right?")
        case .progress(let id, let done): progress[id] = done
        case .changed(let id):
            if [.ready, .scheduled, .stopped, .saved].contains(rows.first { $0.id == id }?.state) { progress[id] = nil }
            await refresh()
            if let row = rows.first(where: { $0.id == id }), row.state != .ready { await settleCards(id) }
        case .ready(let id):
            progress[id] = nil
            await refresh(); tell(id, "Your Short is ready", "Watch it to the end, then decide.")
        case .stuck(let id): await refresh(); tell(id, "Your Short needs you", "Open Studio to see what happened.")
        case .scheduled(let id): progress[id] = nil; await refresh(); tell(id, "Your Short is scheduled", "It stays private until its time."); await readChannel()
        case .uploading(let on):
            uploading = on
            if on { stayAwake() } else { settled() }
            await refresh()
        }
    }

    func tell(_ id: String, _ title: String, _ text: String) {
        if pageShown, NSApp?.isActive == true, short?.id == id { return }
        MacNotifier.shared.studio(title: title, text: (rows.first { $0.id == id }.map { "“\($0.title.prefix(80))”. " } ?? "") + text)
    }

    /// Lists and the open Short, read again. The list comes from memory, never from folders.
    func refresh() async {
        guard let engine else { return }
        let now = await engine.rows()
        if now != rows { rows = now }
        old = await engine.oldOnes()
        await readMoney()
        guard let id = short?.id else { return }
        await show(id)
    }

    private func show(_ id: String) async {
        guard let engine else { return }
        let s = try? await engine.short(id)
        folder = await engine.folder(id)
        waiting = await engine.waiting(id)
        settingCover = await engine.isSettingCover(id)
        if s != short { short = s }
        if s?.state != .ready {
            // A finished Short keeps its player; anything else has nothing to play.
            var playable: ShownFiles?
            if let s, s.checks != nil, [.scheduled, .public, .saved].contains(s.state) { playable = try? await engine.shownFiles(s.id) }
            if short?.id == id, files != playable { files = playable }
        }
        if let s, let p = shown, p.approval.shortID != s.id || s.state != .ready { shown = nil }
        await watchDownloads()
        let paid = StudioPrefs.withKey ? await engine.paidOffers(id, onScreen: pageShown) : PaidOffers()
        if short?.id == id, paid != fixedOffers { offers = paid }
        if s?.state == .ready { await fix() } else { publishProblem = nil }
    }

    /// Fixes what is on screen at Watch: the values, the file and its hash, and the live channel.
    private func fix() async {
        guard let engine, let s = short, s.state == .ready, pageShown else { return }
        func read() async { let f = try? await engine.shownFiles(s.id); if short?.id == s.id, f != files { files = f } }
        await read()
        guard StudioPrefs.youTube else { shown = nil; publishProblem = nil; return }
        looking = true; defer { looking = false }
        do {
            let p = try await engine.show(s.id)
            guard short?.id == s.id else { return }
            if p != shown { shown = p }
            if files != p.files { files = p.files }   // the player shows what the button stands for
            publishProblem = nil
            if let now = try? await engine.short(s.id), now != short { short = now }
        } catch { shown = nil; publishProblem = Self.plain(error) }
    }

    private func looked() async {
        guard StudioPrefs.isOn else { return }
        _ = try? await ready()
        await refresh()
        if short == nil, let open = rows.first(where: { !$0.state.isOver && !$0.missing }) { await open_(open.id, remember: false) }
        await readResults()
        await readChannel()
    }

    /// Pages looked at before this one, newest last; nil is the new-Short page. Back walks it.
    private(set) var trail: [String?] = []
    func back() async {
        while let id = trail.popLast() {
            if id == short?.id { continue }
            if let id, !rows.contains(where: { $0.id == id && !$0.missing }) { continue }
            return await open_(id, remember: false)
        }
    }

    func open_(_ id: String?, remember: Bool = true) async {
        if remember, id != short?.id { trail = Array((trail + [short?.id]).suffix(20)) }
        message = nil; shown = nil; files = nil; offers = PaidOffers(); publishProblem = nil
        guard let id else { short = nil; folder = nil; pickup = nil; return }
        await act { self.short = try await $0.short(id) }
    }

    nonisolated static func plain(_ error: any Error) -> String {
        (error as? StudioError)?.message ?? (error as? YouTubeProblem)?.text ?? (error as? WireError)?.message ?? (error as? FlowStuck)?.message
            ?? (error is URLError ? "YouTube can't be reached right now." : "Something went wrong. Try again.")
    }

    /// Runs one step and shows its problem, if any, in plain words.
    @discardableResult
    func act(_ busy: String? = nil, _ step: (StudioEngine) async throws -> Void) async -> Bool {
        message = nil
        if let busy { guard self.busy == nil else { return false }; self.busy = busy }
        defer { if busy != nil { self.busy = nil } }
        do { try await step(try await ready()); await refresh(); return true } catch is CancellationError { return false } catch {
            let text = Self.plain(error)
            await refresh()
            message = text
            return false
        }
    }

    // MARK: Ideas and words

    static var topicsFile: URL { StudioPrefs.folder.appending(path: "topics.json") }

    private func saveTopics() {
        try? FileManager.default.createDirectory(at: StudioPrefs.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(topics).write(to: Self.topicsFile, options: .atomic)
    }

    func addTopic(app: String, text: String) throws {
        let text = StudioScript.clean(text.filter { !"<>".contains($0) }, StudioRules.titleMax)
        guard !text.isEmpty else { throw StudioError("Say what the Short is about.") }
        guard topics.count < 200 else { throw StudioError("There are 200 topics already.") }
        guard !topics.contains(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame && $0.app == app }) else { throw StudioError("This topic is on the list already.") }
        topics.append(.init(app: InputRule.name.clean(app), text: text)); saveTopics()
    }
    func dropTopic(app: String, text: String) { topics.removeAll { $0.app == app && $0.text == text }; saveTopics() }

    static func apps(_ model: AppModel) -> [String] {
        var seen: Set<String> = []
        return model.snapshots("app.snapshot").compactMap { $0.app.map(ComingSoon.shortName) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The saved topics first, then the newest version of each of the user's own apps.
    func ideas(_ model: AppModel, app: String? = nil) -> [StudioTopic] {
        let used = Set(rows.map { $0.title.lowercased() })
        let fresh = Self.apps(model).compactMap { a in ReleaseDates.shared.live[a].map { StudioTopic(id: "version-\(a)", app: a, text: "What's new in \(a) \($0.version)") } }
        return (topics + fresh).filter { (app == nil || $0.app == app || $0.app.isEmpty) && !used.contains($0.text.lowercased()) }
    }

    /// Earlier Shorts, newest first: what the next one should differ from.
    private var before: [ShortRow] { rows.filter { $0.id != short?.id || short?.state != .idea }.sorted { $0.updated > $1.updated } }
    var openings: [String] { before.compactMap(\.opening) }

    /// Place and outfit for an app with a mood; nil without one. Used by the page, the commands and "Make Shorts by itself".
    func scene(_ app: String, not now: String = "") -> String? {
        StudioPrefs.mood(app).map { StudioScenes.pick($0, before: ([now] + before.compactMap(\.look)).filter { !$0.isEmpty }) }
    }
    /// What a Short gets when nothing was typed: a scene, else nothing (the usual wish or the AI then decides).
    func look(_ typed: String, app: String) -> String { typed.isEmpty ? scene(app) ?? "" : typed }

    func hints(_ lines: [String], app: String, topic: String, besides id: String?, facts: String? = nil) -> [String] {
        ScriptCheck.hints(lines, openings: rows.filter { $0.id != id }.sorted { $0.updated > $1.updated }.compactMap(\.opening), facts: facts ?? Self.facts(app), topic: topic)
    }
    static func facts(_ app: String) -> String { storeFacts(app: app, releases: AppDelegate.model?.snapshots("release.snapshot") ?? []) }

    func kind(app: String, topic: String) -> ShortKind { .next(news: topic.hasPrefix("What's new in ") && Self.news(app), before: before.map(\.kind)) }

    private static func page(_ app: String) -> JSONValue? {
        (AppDelegate.model?.snapshots("release.snapshot") ?? []).filter { $0.app.map(ComingSoon.shortName) == ComingSoon.shortName(app) && $0.payload[path: "live_description"]?.string != nil }
            .max { $0.occurredAt < $1.occurredAt }?.payload
    }
    /// The store page says what is new, so a Short can be about it.
    static func news(_ app: String) -> Bool { page(app)?[path: "live_whats_new"]?.string?.isEmpty == false }

    /// The live description and "What's new" that App Store Connect reported for this app; empty without them.
    static func storeFacts(app: String, releases: [StoredEvent]) -> String {
        let mine = releases.filter { $0.app.map(ComingSoon.shortName) == ComingSoon.shortName(app) && $0.payload[path: "live_description"]?.string != nil }
        guard let p = mine.max(by: { $0.occurredAt < $1.occurredAt })?.payload else { return "" }
        return StudioScript.storeFacts(about: p[path: "live_description"]?.string, whatsNew: p[path: "live_whats_new"]?.string)
    }

    /// The saved AI key (inside its budget), else Apple's AI on this Mac, else nothing: then the user or an agent writes it.
    static func write(app: String, topic: String, look: String, kind: ShortKind, mayPay: Bool) async throws -> StudioScript {
        let facts = storeFacts(app: app, releases: AppDelegate.model?.snapshots("release.snapshot") ?? [])
        let prompt = StudioScript.prompt(app: app, topic: topic, look: look, language: StudioPrefs.language, facts: facts, usualLook: StudioPrefs.usualLook, kind: kind, not: shared.openings)
        let ai = AISettings.shared
        // A paid AI is asked once. The one on this Mac costs nothing and gets a second try.
        for _ in 0..<2 {
            var answer: String?, paid = false
            if mayPay, ai.hasKey, ai.budgetLeft, !ai.model.isEmpty { paid = true; answer = try await AIWriter.draft(prompt) }
            else if OnDeviceAI.available { answer = try await OnDeviceAI.draft(prompt, instructions: "You write short, honest video scripts. Answer with JSON only.", tokens: 900) }
            guard let answer else { throw StudioError("No AI is set up to write the words. Write them yourself below, ask your agent, or add an AI key in Settings → General.") }
            if let script = StudioScript(answer: answer), script.isWritten { return script }
            if paid { break }
        }
        throw StudioError("The AI's answer can't be used. Try again or write the words yourself.")
    }

    /// With words: the picture is next. Without: the words are written and shown first, so nothing is made from unread ones.
    func make(app: String, topic: String, look: String, lines: [String]?, ownPrompt: String? = nil, kind: ShortKind? = nil) async -> Bool {
        await act("Writing the words…") { e in
            // With the owner's own words no AI picks a place, so the usual one is used.
            var look = self.look(look, app: app)
            if look.isEmpty, lines != nil { look = StudioPrefs.usualLook }
            let kind = kind ?? (lines == nil ? self.kind(app: app, topic: topic) : nil)
            var id = self.short?.state == .idea ? self.short?.id : nil
            // The prompt is saved first, so it survives if the words are then refused. With a key it is left as it was.
            let keepPrompt = StudioPrefs.withKey
            if let known = id {
                var s = try await e.setIdea(known, app: app, topic: topic, look: look, kind: kind)
                if !keepPrompt { s = try await e.setOwnPrompt(known, ownPrompt) }
                self.short = s
            }
            if id == nil {
                var s = try await e.new(app: app, topic: topic, look: look, kind: kind, script: nil)
                id = s.id
                if !keepPrompt { s = try await e.setOwnPrompt(s.id, ownPrompt) }
                self.short = s
            }
            guard let id else { return }
            if let lines {
                guard let script = StudioScript(title: "", lines: lines) else { throw StudioError("A Short needs exactly \(Short.clipCount) lines, one per clip.") }
                _ = try await e.setScript(id, script)
            }
            else {
                self.short = try await e.setScript(id, try await Self.write(app: app, topic: topic, look: look, kind: kind ?? .talk, mayPay: true))
                return
            }
            await self.addIcon(id, e)
            self.short = try await e.byOwner(id) { try $0.make(id) }
            self.dropTopic(app: app, text: topic)
            await e.goOn(id)   // only the app's own Short goes on without a click
        }
    }

    /// The app's own icon for the end card, when the app has one saved.
    func addIcon(_ id: String, _ e: StudioEngine) async {
        guard let s = try? await e.short(id), s.icon == nil, let url = AppDelegate.model?.iconURL(for: s.app) else { return }
        let file = IconCache.shared.file(for: url)
        if FileManager.default.isReadableFile(atPath: file.path) { _ = try? await e.setPicture(id, file, icon: true) }
    }

    // MARK: The website

    var site: StudioSites.Site? { sites?.site(StudioPrefs.site) }
    var siteAddress: URL? { site?.address.flatMap { URL(string: $0) } ?? StudioPrefs.otherAddress }

    /// The text for the current step: the picture, one clip, or all clips in one message.
    func text(_ s: Short, clip: Int? = nil) -> String? {
        guard let sites else { return nil }
        if s.state == .picture { return sites.picture(s) }
        if let clip { return sites.websiteClip(s, clip) }
        if let redo = s.redo { return sites.websiteClip(s, redo) }
        if site?.allClipsFirst == true, s.clipsArrived == 0 { return sites.websiteAllClips(s) }
        return s.clipsMissing.first.flatMap { sites.websiteClip(s, $0) }
    }

    /// Opens the website in the default browser. A sealed test copy can say HM_NO_BROWSER=1, so a test never opens one.
    static func browse(_ url: URL) -> Bool { TestProfile.testOnlyEnv("HM_NO_BROWSER") != nil || NSWorkspace.shared.open(url) }

    static func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }

    /// Copies the text and opens the website in the user's own browser. From now on new downloads are noticed.
    func openSite(copying: Bool = true) async {
        guard let s = short else { return }
        await act { e in
            if copying, let t = self.text(s) { Self.copy(t) }
            self.short = try await e.siteOpened(s.id)
            if let url = self.siteAddress, !Self.browse(url) { throw StudioError("The website can't be opened. Open it yourself; the text is copied.") }
        }
    }

    /// Looks at Downloads only while a Short waits for files and the website was opened for it.
    private func watchDownloads() async {
        // While Studio itself downloads from Flow, nobody else takes files out of Downloads.
        guard !StudioFlow.shared.busy, let s = short, s.state == .picture || s.state == .clips, let since = s.openedSite, s.state == .picture ? s.picture == nil : !s.clipsMissing.isEmpty else { pickup = nil; return }
        if pickup?.id == s.id, pickup?.since == since { return }
        let taken = await engine?.takenFiles(since: since) ?? []
        guard short?.id == s.id, short?.openedSite == since, pickup?.id != s.id || pickup?.since != since else { return }
        pickup = StudioDownloads(id: s.id, since: since, taken: taken) { [weak self] files in Task { await self?.arrived(files, for: s.id) } }
    }

    private func arrived(_ files: [URL], for id: String) async {
        for _ in 0..<60 where busy != nil { try? await Task.sleep(for: .milliseconds(500)) }
        await add(files, to: id)
    }

    func add(_ files: [URL], to id: String? = nil) async {
        guard let id = id ?? short?.id, !files.isEmpty else { return }
        await act("Checking the files…") { e in _ = try await e.add(files, to: id) }
    }

    // MARK: Publishing

    /// The owner's click. Only the page's button calls this.
    func yes(_ p: ShownShort) async {
        shown = nil
        await act("Starting the upload…") { e in self.short = try await e.yes(p.id) }
    }

    /// The owner's click on "I looked at it again".
    func lookedAgain(_ p: ShownShort) async {
        guard let engine else { return }
        if let now = try? await engine.lookedAgain(p.id) { if shown?.id == p.id { shown = now } } else { await refresh() }
    }

    private func stayAwake() {
        guard awake == nil else { return }
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .automaticTerminationDisabled], reason: "Uploading or making a video")
        Task { try? await Task.sleep(for: .seconds(1_800)); self.sleepAllowed() }
    }
    private func sleepAllowed() { if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil } }

    /// An app update waits for a running upload.
    func whenUploaded(_ then: @escaping () -> Void) { if outside { afterUpload.append(then) } else { then() } }

    /// Waiting agent cards for a Short that moved on are finished: the page is where it was decided.
    func settleCards(_ id: String, _ model: AppModel? = AppDelegate.model) async {
        guard let model else { return }
        let row = rows.first { $0.id == id }
        for w in model.waiting where AppModel.studioShort(w.job) == id {
            // A card about making it stays until it is being made or no longer needs making.
            let making = w.job.payload[path: "command"]?.string == "studio-generate"
            if making, (row?.runs ?? 0) == 0, [.picture, .clips, .problem].contains(row?.state) { continue }
            await model.expire(w.job)
        }
    }

    /// From a card, notification or agent: shows this Short on the page.
    func reveal(_ id: String?) {
        if NSApp != nil { WindowOpener.show(page: "studio") }
        if let id, !id.isEmpty { Task { await open_(id) } }
    }
}

/// Notices new files in Downloads through the system, without asking again and again. Gone when nothing waits.
private final class StudioDownloads: @unchecked Sendable {
    let id: String, since: Date
    private let source: any DispatchSourceFileSystemObject
    private let queue = DispatchQueue(label: "studio.downloads", qos: .utility)
    private let taken: Set<Short.Taken>
    private var known: Set<String> = [], sizes: [String: Int] = [:], looking = false
    private let found: @Sendable ([URL]) -> Void

    init?(id: String, since: Date, taken: Set<Short.Taken>, found: @escaping @Sendable ([URL]) -> Void) {
        self.id = id; self.since = since; self.taken = taken; self.found = found
        let fd = open(URL.downloadsDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: queue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in self?.soon() }
        source.resume()
        queue.async { [weak self] in self?.soon() }
    }
    deinit { source.cancel() }

    private func soon() {
        guard !looking else { return }
        looking = true
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.look() }
    }

    /// A file counts once its size stayed the same between two looks.
    private func look() {
        looking = false
        let files = StudioPickup.newFiles(in: .downloadsDirectory, since: since, known: known, taken: taken)
        var done: [URL] = [], growing = false
        for f in files {
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if sizes[f.path] == size { done.append(f); known.insert(f.path) } else { sizes[f.path] = size; growing = true }
        }
        if !done.isEmpty { found(done) }
        if growing { soon() }
    }
}
