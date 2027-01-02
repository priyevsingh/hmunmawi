import Foundation

public struct StudioSettings: Sendable, Equatable {
    public var root: URL
    public var language: String
    public var plan: PostingPlan?
    /// Nil until the owner has answered the made-for-kids question.
    public var madeForKids: Bool?
    public init(root: URL, language: String = "en-US", plan: PostingPlan? = nil, madeForKids: Bool? = nil) {
        self.root = root; self.language = language; self.plan = plan; self.madeForKids = madeForKids
    }
}

/// The helper program as the engine sees it (tests use a stand-in).
public protocol StudioHelping: Sendable {
    func finish(_ folder: URL, onStep: @escaping @Sendable (FinishingHelper.Step) -> Void) async throws -> StudioResult
    func check(_ intake: StudioIntake, _ folder: URL) async throws -> [StudioIntake.Answer]
    func stop() async
}

public struct StudioHelper: StudioHelping {
    let program: URL
    public init(program: URL) { self.program = program }
    public func finish(_ folder: URL, onStep: @escaping @Sendable (FinishingHelper.Step) -> Void) async throws -> StudioResult {
        try await FinishingHelper.shared.finish(folder: folder, helper: program, onStep: onStep)
    }
    public func check(_ intake: StudioIntake, _ folder: URL) async throws -> [StudioIntake.Answer] {
        try await FinishingHelper.shared.check(intake, folder: folder, helper: program)
    }
    public func stop() async { await FinishingHelper.shared.stop() }
}

/// What the page shows at Watch. The button's Yes counts only for exactly this.
public struct ShownShort: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let approval: Approval
    public let video: URL
    public let cover: URL
    /// Something differs from what the owner last saw here: a new look (`lookedAgain`) comes before the Yes.
    public var changed = false
    public var files: ShownFiles { ShownFiles(video: approval.file, cover: approval.cover) }
}

/// What the player and the cover picture are keyed to: other bytes, another key.
public struct ShownFiles: Sendable, Equatable {
    public let video: String, cover: String
}

/// Everything Studio does, used by the page and by the `hm studio-*` commands alike. Files, hashes and the helper are
/// handled here, never on the main thread. Nothing runs until `open()` is called, and nothing repeats by itself.
public actor StudioEngine {
    public struct Tools: Sendable {
        /// Nil: nothing can be paid, only the website is used.
        public var paying: StudioPaying?
        public var index: any ShortIndex
        public var vault: any StudioVault
        public var youTube: YouTubeClient
        public var helper: any StudioHelping
        /// The app's own folder for approved copies.
        public var privateFolder: URL
        public var settings: @Sendable () -> StudioSettings
        /// The owner's "Words I never use".
        public var wordProblem: @Sendable (String) -> String?
        /// Why finishing should wait (Low Power Mode, a hot Mac), or nil.
        public var waitReason: @Sendable () -> String?
        public var now: @Sendable () -> Date
        public var pause: @Sendable (Duration) async throws -> Void
        public init(index: any ShortIndex, vault: any StudioVault, youTube: YouTubeClient, helper: any StudioHelping, privateFolder: URL,
                    settings: @escaping @Sendable () -> StudioSettings, wordProblem: @escaping @Sendable (String) -> String? = { _ in nil },
                    waitReason: @escaping @Sendable () -> String? = { nil }, paying: StudioPaying? = nil, now: @escaping @Sendable () -> Date = { .now },
                    pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
            self.paying = paying; self.index = index; self.vault = vault; self.youTube = youTube; self.helper = helper; self.privateFolder = privateFolder
            self.settings = settings; self.wordProblem = wordProblem; self.waitReason = waitReason; self.now = now; self.pause = pause
        }
    }

    public enum Event: Sendable, Equatable {
        case changed(String)
        case progress(String, Double)
        /// Worth a notification when the page isn't open.
        case ready(String), stuck(String), scheduled(String)
        case uploading(Bool)
        /// A paid call is on its way right now: the app shouldn't quit.
        case paying(Bool)
        /// Paid results are still to be fetched from the service, also after a restart.
        case collecting(Bool)
        /// The new picture is there and waits for the owner.
        case look(String)
    }

    public static let onYouTubeText = "This video is already on YouTube."
    public static let changedText = "This changed, please look again."
    public static let missingText = "Folder not found."

    let tools: Tools
    public nonisolated let events: AsyncStream<Event>
    let tell: AsyncStream<Event>.Continuation
    var table: [String: ShortRow] = [:]
    var opened = false
    private var shown: [UUID: ShownShort] = [:]
    /// What the owner last saw at Watch, per Short.
    private var seen: [String: Approval] = [:]
    private var hashes: [String: (stamp: FileStamp, hash: String)] = [:]
    /// How many files were read in full for the page (tests).
    private(set) var readsForDisplay = 0
    private var queue: [String] = [], working: String?, workTask: Task<Void, Never>?
    private var hurry: Set<String> = []
    private var helperTurn: Task<Void, Never>?
    private var upload: (id: String, task: Task<Void, Never>)?
    private var asking: Task<Void, Never>?
    private var covers: [String: Task<Void, Never>] = [:]
    // YouTube's reports (StudioWatched.swift): in memory only, apart from the percent in each row.
    var watchedAsked: Date?, watchedState = WatchedState.unknown
    var curves: [String: (asked: Date, curve: WatchCurve?)] = [:]
    // The channel's other Shorts, and videos being changed there (StudioChannel.swift).
    var channelAsked: Date?, channelShorts: [ChannelShort] = [], channelKnown = false, channelTask: Task<[ChannelShort], any Error>?, changing: Set<String> = []
    // Paid runs (StudioPaying.swift).
    var offers: [UUID: PaidOffer] = [:]
    /// What the owner last saw beside a paid button, by Short, and the Shorts that differ from it now.
    var paidSeen: [String: PaidOffer.Agreed] = [:], paidChanged: Set<String> = []
    var making: [String: Task<Void, Never>] = [:]
    var gathering: [String: Task<Void, Never>] = [:]
    var uncollected: Set<String> = []

    public init(_ tools: Tools) {
        self.tools = tools
        (events, tell) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
    }

    // MARK: Opening and closing

    /// Reads the rows and carries on where it stopped. Uploads wait for a new click.
    public func open() async throws {
        guard !opened else { return }
        for row in try await tools.index.rows() where table[row.id] == nil { table[row.id] = row }
        guard !opened else { return }
        opened = true
        for row in table.values where row.state == .approved || row.state == .uploading {
            _ = try? change(row.id) { s in
                guard s.state == .approved || s.state == .uploading else { return }
                if s.upload == nil { s.state = .ready; return }   // quit between the click and the send: asked again
                s.state = .problem; s.resume = .ready
                s.problem = .init(text: "The upload was cut off. Look at the Short once more to continue it.", way: .continueUpload)
            }
        }
        for row in table.values where row.kind == ShortKind.ownKey && row.state == .idea && row.removed != true { dropUnfinishedOwn(row.id, URL(fileURLWithPath: row.folder)) }
        for row in table.values.sorted(by: { $0.updated < $1.updated }) where row.state == .finishing { queue.append(row.id) }
        next()
        askAgain()
        await recover()
    }

    /// Studio is off and paid results are still at the service: they are fetched, then nothing runs any more.
    public func collectOnly() async throws {
        guard !opened else { return }
        for row in try await tools.index.rows() where table[row.id] == nil { table[row.id] = row }
        await recover()
        while let t = gathering.values.first { await t.value }
    }

    /// Studio was switched off: nothing new starts, sending ends at once. A paid call is left to
    /// finish and paid results are still fetched, because their money is spent.
    public func close() async {
        opened = false; offers = [:]; queue = []; shown = [:]; asking?.cancel(); asking = nil
        for task in covers.values { task.cancel() }
        if let u = upload { _ = try? await stop(u.id) }
        workTask?.cancel()
        await tools.helper.stop()
    }

    /// True while the cover of a scheduled video is still being set.
    public func isSettingCover(_ id: String) -> Bool { covers[id] != nil }

    public var isUploading: Bool { upload != nil }

    // MARK: Lists

    /// Newest first. Reads no folder.
    public func rows() -> [ShortRow] {
        for row in table.values where row.state == .scheduled && (row.publicAt ?? .distantFuture) <= tools.now() {
            // The Short's own file knows better than an older row: taken off, being changed, or set to a later time.
            if let s = try? load(row.id).short, s.state == .scheduled, case let at = Self.publicTime(s), at.map({ $0 > tools.now() }) ?? true {
                var r = row; r.publicAt = at; keep(r); continue
            }
            var r = row; r.state = .public; r.updated = tools.now(); keep(r)
            _ = try? change(row.id) { if $0.state == .scheduled { $0.state = .public } }
        }
        return table.values.filter { $0.removed != true }.sorted { ($0.updated, $0.id) > ($1.updated, $1.id) }
    }

    static func publicTime(_ s: Short) -> Date? { s.held == true || s.unsettled == true ? nil : s.upload?.approval.publicAt ?? s.publicAt }

    public func short(_ id: String) throws -> Short { try load(id).short }

    /// What YouTube says about an uploaded Short right now. It only reads: nothing here or there changes.
    public struct OnYouTube: Sendable, Equatable {
        public var videoID: String
        /// "scheduled", "private", "unlisted", "public" or "missing".
        public var visibility: String
        public var publicTime: Date?
        /// Where YouTube and what the owner approved disagree. Empty: they agree.
        public var differences: [String]
    }

    public func onYouTube(_ id: String) async throws -> OnYouTube {
        guard let u = try load(id).short.upload, let video = u.videoID else { throw StudioError("This Short hasn't been uploaded to YouTube.") }
        guard let seen = try await tools.youTube.look(video) else { return OnYouTube(videoID: video, visibility: "missing", differences: ["YouTube doesn't have this video."]) }
        let waiting = seen.isPrivate && seen.publishAt != nil
        if try load(id).short.held == true {
            let off = seen.isPrivate && !waiting ? [] : ["It was taken off the schedule here, but YouTube shows it as \(waiting ? "scheduled" : seen.privacy ?? "private")."]
            return OnYouTube(videoID: video, visibility: waiting ? "scheduled" : seen.privacy ?? "private", publicTime: seen.publishAt, differences: off)
        }
        var differences: [String] = []
        let due = u.approval.publicAt
        if let at = seen.publishAt, abs(at.timeIntervalSince(due)) > 60 { differences.append("YouTube shows another public time.") }
        if due > tools.now() {
            if !seen.isPrivate { differences.append("It isn't private, and its time hasn't come yet.") }
            else if seen.publishAt == nil { differences.append("It is private with no public time set.") }
        } else if seen.privacy != "public" { differences.append("Its time has passed and it isn't public.") }
        if let kids = seen.kids, kids != u.approval.madeForKids { differences.append("YouTube shows another made-for-kids answer.") }
        return OnYouTube(videoID: video, visibility: waiting ? "scheduled" : seen.privacy ?? "private", publicTime: seen.publishAt, differences: differences)
    }

    public func folder(_ id: String) -> URL? { table[id].map { URL(fileURLWithPath: $0.folder, isDirectory: true) } }

    /// A file of a Short that is safe to show: only what the helper made.
    public func safeFile(_ id: String, _ name: String?) -> URL? {
        guard let name, name.hasSuffix(".jpg") || name == StudioFolder.videoName, let folder = folder(id) else { return nil }
        return try? StudioFolder(folder).file(name, maxBytes: 2_000_000_000)
    }

    // MARK: The file of one Short

    func load(_ id: String) throws -> (short: Short, folder: URL) {
        guard let row = table[id] else { throw StudioError("There is no Short with this id.") }
        let folder = URL(fileURLWithPath: row.folder, isDirectory: true)
        guard ShortFile.exists(folder) else {
            if !row.missing { table[id]?.missing = true }
            throw StudioError(Self.missingText)
        }
        var short = try ShortFile.read(folder)
        guard short.id == id else { throw StudioError("Another Short is in this folder.") }
        // Stopped while its folder was away: the latest step counts.
        if row.state == .stopped, short.state != .stopped, !short.state.isOnYouTube, row.updated > short.updated {
            short.resume = short.state == .problem ? short.resume : short.state; short.state = .stopped; short.problem = nil; short.updated = row.updated
        }
        if row.missing { table[id]?.missing = false }
        return (short, folder)
    }

    func keep(_ row: ShortRow) {
        table[row.id] = row
        let index = tools.index
        Task { try? await index.put(row) }
    }

    /// Reads, changes and saves in one go; nothing else can come in between.
    @discardableResult
    func change(_ id: String, _ edit: (inout Short) throws -> Void) throws -> Short {
        let (before, folder) = try load(id)
        var s = before
        try edit(&s)
        guard s != before else { return s }
        try save(&s, folder)
        return s
    }

    private func save(_ s: inout Short, _ folder: URL) throws {
        s.revision += 1; s.updated = max(tools.now(), s.updated.addingTimeInterval(0.001))
        guard s.isSane else { throw StudioError("A text or file name of this Short is too long.") }
        try ShortFile.write(s, folder)
        var row = table[s.id] ?? ShortRow(id: s.id, folder: folder.path, state: s.state, title: s.title, app: s.app, updated: s.updated)
        row.folder = folder.path; row.state = s.state; row.title = s.title.isEmpty ? s.topic : s.title; row.app = s.app
        row.publicAt = Self.publicTime(s); row.updated = s.updated; row.videoID = s.upload?.videoID; row.missing = false
        row.runs = s.runs?.count
        row.look = s.look.isEmpty ? nil : s.look; row.kind = s.own == true ? ShortKind.ownKey : s.kind; row.opening = s.own == true ? nil : s.lines.first?.text
        if s.state != .stopped, s.state != .saved { row.removed = nil }   // it moved on, so it is listed again
        keep(row)
        tell.yield(.changed(s.id))
    }

    func mustBe(_ s: Short, _ states: ShortState...) throws {
        if s.state.isOnYouTube { throw StudioError(Self.onYouTubeText) }
        guard states.contains(s.state) else {
            throw StudioError(s.state == .stopped ? "This Short is stopped. Continue it first." : "That isn't possible at this step.")
        }
    }

    func notMaking(_ s: Short) throws {
        if s.isMaking { throw StudioError("The service is still making this. Wait until it is here, or stop it.") }
    }

    func enoughSpace(_ folder: URL) throws {
        guard StudioFolder(folder).freeBytes() >= StudioRules.freeBytesNeeded else { throw StudioError("There isn't enough free space: 2 GB are needed for a Short.") }
    }

    // MARK: 1. Idea

    public func new(app: String, topic: String, look: String, kind: ShortKind? = nil, script: StudioScript?) throws -> Short {
        let root = tools.settings().root
        var s = Short(app: StudioScript.clean(app, 100), topic: StudioScript.clean(topic, 200), look: StudioScript.clean(look, 300), language: tools.settings().language, now: tools.now())
        guard !s.topic.isEmpty else { throw StudioError("Say what the Short is about first.") }
        s.kind = kind?.rawValue
        let folder = try ShortFile.newFolder(for: s, in: root, now: tools.now())
        do {
            try enoughSpace(folder)
            if let script { apply(script, to: &s) }
            try save(&s, folder)
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
        return s
    }

    private func apply(_ script: StudioScript, to s: inout Short) {
        s.lines = script.lines.map { .init(text: $0) }
        if s.look.isEmpty, let look = script.look { s.look = look }
        // Typed words keep the offers they were chosen from.
        if !script.openings.isEmpty { s.openings = ([script.lines[0]] + script.openings) }
        if !script.title.isEmpty { s.title = script.title }
        if let about = script.about, !about.isEmpty { s.about = about }
        s.warnings = warnings(s)
    }

    private func warnings(_ s: Short) -> [String] { StudioRules.healthWarning(s.lines.map(\.text) + [s.title, s.about]).map { [$0] } ?? [] }

    public func setScript(_ id: String, _ script: StudioScript) throws -> Short {
        try change(id) { s in
            try mustBe(s, .idea, .picture); try notMaking(s); try notOwn(s)
            if let p = tools.wordProblem(script.lines.joined(separator: "\n")) { throw StudioError("Words you never use: \(p)") }
            apply(script, to: &s)
            s.clips = []; s.redo = nil; s.kept = nil
        }
    }

    /// The owner's own prompt for the video website; empty goes back to the standard text.
    public func setOwnPrompt(_ id: String, _ text: String?) throws -> Short {
        try change(id) { s in
            try mustBe(s, .idea, .picture); try notMaking(s)
            let own = text.flatMap(StudioScript.cleanPrompt)
            guard (own?.count ?? 0) <= StudioScript.promptMax else { throw StudioError("The prompt can be \(StudioScript.promptMax) characters at most.") }
            s.ownPrompt = own
        }
    }

    public func setIdea(_ id: String, app: String? = nil, topic: String? = nil, look: String? = nil, kind: ShortKind? = nil) throws -> Short {
        try change(id) { s in
            try mustBe(s, .idea, .picture); try notMaking(s); try notOwn(s)
            let oldTopic = s.topic, oldApp = s.app
            if let app { s.app = StudioScript.clean(app, 100) }
            if let topic, case let t = StudioScript.clean(topic, 200), !t.isEmpty { s.topic = t }
            if let look { s.look = StudioScript.clean(look, 300) }
            if let kind { s.kind = kind.rawValue }
            if s.topic != oldTopic || s.app != oldApp { s.lines = []; s.openings = nil; if kind == nil { s.kind = nil }; s.ownPrompt = nil; s.clips = []; s.redo = nil; s.kept = nil; s.title = String(s.topic.prefix(StudioRules.titleMax)); s.warnings = [] }
            if s.state == .picture { s.state = .idea; s.picture = nil }
        }
    }

    /// "Make this Short": the words are there, so the picture is next.
    public func make(_ id: String) throws -> Short {
        try enoughSpace(load(id).folder)
        return try change(id) { s in
            try mustBe(s, .idea); try notOwn(s)
            guard !s.lines.isEmpty else { throw StudioError("This Short has no words yet.") }
            guard !s.look.isEmpty else { throw StudioError("Say where the presenter is and what they wear.") }
            if let p = tools.wordProblem(s.lines.map(\.text).joined(separator: "\n")) { throw StudioError("Words you never use: \(p)") }
            s.state = .picture; s.picture = nil; s.openedSite = nil; s.clips = s.lines.map { _ in nil }; s.redo = nil; s.kept = nil; s.checks = nil; s.refused = []
        }
    }

    // MARK: 2. Make

    public func siteOpened(_ id: String) throws -> Short {
        try change(id) { s in try mustBe(s, .picture, .clips); s.openedSite = tools.now(); s.refused = [] }
    }

    func checked(_ intake: StudioIntake, _ folder: URL) async throws -> [StudioIntake.Answer] {
        try await myTurn { [tools] in try await tools.helper.check(intake, folder) }
    }

    /// One helper job at a time: the next one starts only when the last one is really gone.
    private func myTurn<T: Sendable>(_ job: @escaping @Sendable () async throws -> T) async throws -> T {
        let before = helperTurn
        let mine = Task { () async throws -> T in await before?.value; try Task.checkCancellation(); return try await job() }
        helperTurn = Task { _ = try? await mine.value }
        return try await withTaskCancellationHandler { try await mine.value } onCancel: { mine.cancel() }
    }

    /// Copies a file into the Short's folder without opening it. Links and anything but normal files are refused.
    func bring(_ file: URL, into folder: URL, most: Int = StudioRules.maxFileBytes) throws -> String {
        let end = file.pathExtension.lowercased(), name = StudioScript.clean(file.lastPathComponent, 80)
        guard StudioRules.pictureEndings.contains(end) || StudioRules.clipEndings.contains(end) else { throw StudioError("“\(name)” isn't a normal picture or video.") }
        let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard v?.isRegularFile == true, v?.isSymbolicLink != true, let size = v?.fileSize, size > 0 else { throw StudioError("“\(name)” can't be opened.") }
        guard size <= most else { throw StudioError("“\(name)” is too large.") }
        let raw = "raw-\(UUID().uuidString.prefix(8).lowercased()).\(end)"
        do { try FileManager.default.copyItem(at: file, to: folder.appending(path: raw)) } catch { throw StudioError("“\(name)” can't be copied.") }
        return raw
    }

    func drop(_ names: [String?], _ folder: URL) {
        for name in names.compactMap({ $0 }) where !name.contains("/") { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    /// Takes in files from the website: each is checked by the helper first and shown before it is used.
    public func add(_ files: [URL], to id: String, clip: Int? = nil) async throws -> Short { try await take(files, to: id, clip: clip, flow: nil) }

    /// `flow`: what Studio fetched from Flow itself, with one media id per file. Those clips come in any order, so each one goes
    /// to the line it says; never over a clip or picture that is there.
    func take(_ files: [URL], to id: String, clip: Int?, flow: (attempt: FlowAttempt, media: [String])?) async throws -> Short {
        let (start, folder) = try load(id)
        try mustBe(start, .picture, .clips); try notMaking(start)
        try enoughSpace(folder)
        if let clip, !start.clips.indices.contains(clip) { throw StudioError("There is no clip \(clip + 1).") }
        let wantsPicture = start.state == .picture, byWords = flow != nil && clip == nil && !wantsPicture
        var refused: [String] = [], items: [StudioIntake.Item] = [], names: [String: String] = [:], media: [String: String] = [:]
        for (at, file) in files.prefix(20).enumerated() {
            do {
                let raw = try bring(file, into: folder)
                names[raw] = StudioScript.clean(file.lastPathComponent, 80)
                if let flow, flow.media.indices.contains(at) { media[raw] = flow.media[at] }
                items.append(.init(file: raw, kind: nil, name: (wantsPicture ? "picture-" : "clip-") + UUID().uuidString.prefix(8).lowercased(),
                                   lines: byWords ? start.lines.map(\.text) : nil, language: byWords ? start.language : nil))
            } catch { refused.append((error as? StudioError)?.message ?? "A file can't be opened.") }
        }
        var answers: [StudioIntake.Answer] = []
        if !items.isEmpty {
            do { answers = try await checked(StudioIntake(items: items), folder) } catch { drop(items.map(\.file), folder); throw error }
        }
        // Only the good clips, and only the lines that still miss one.
        let missing = start.clipsMissing, good = answers.filter { $0.kind == .clip && $0.problem == nil && ($0.seconds ?? 0) <= 20 }
        let order = byWords ? FlowOrder.places(good.map { a in a.likeness?.count == start.lines.count ? missing.map { a.likeness?[$0] ?? 0 } : [] }) : nil
        let places = order.map { o in Dictionary(zip(good.map(\.file), o.places.map { missing[$0] })) { $1 } } ?? [:]
        let new: [String?] = items.map(\.file) + answers.map(\.picture)
        var leftover = new, saved = false
        // Not saved: what was there before is still in use, only the new files go.
        defer { drop(saved ? leftover : new, folder) }
        let made = try change(id) { s in
            // Stopped or moved on while the files were being checked: they aren't used.
            guard s.state == start.state, s.redo == start.redo, !s.isMaking else { throw StudioError("This Short moved on in the meantime, so the files weren't used.") }
            if let flow {
                try Self.fits(s, flow.attempt)
                guard s.clipsMissing == missing, wantsPicture ? s.picture == nil : clip.map(missing.contains) ?? true else { throw StudioError("This Short moved on in the meantime, so the files weren't used.") }
            }
            var arrived: [String] = []
            for a in answers {
                let name = names[a.file] ?? "A file"
                if let p = a.problem { refused.append(p.replacingOccurrences(of: a.file, with: name)); continue }
                guard let picture = a.picture else { continue }
                if wantsPicture {
                    guard a.kind == .picture else { refused.append("“\(name)” is a video. The picture comes first."); continue }
                    leftover.append(s.picture); s.picture = picture; leftover.removeAll { $0 == picture }
                    if let m = media[a.file] { arrived.append(m) }
                } else {
                    guard a.kind == .clip else { refused.append("“\(name)” is a picture. Clips are needed now."); continue }
                    if (a.seconds ?? 0) > 20, s.clips.count > 1 {
                        refused.append("“\(name)” looks like one joined video. Use one text per clip instead, so each clip is its own file."); continue
                    }
                    guard let place = clip ?? places[a.file] ?? s.clipsMissing.first else { refused.append("“\(name)” wasn't needed: all clips are there."); continue }
                    if let old = s.clips[place] { leftover += [old.file, old.picture] }
                    if s.redo == place, let old = s.kept { leftover += [old.file, old.picture]; s.kept = nil }
                    s.clips[place] = .init(file: a.file, picture: picture, seconds: a.seconds ?? 0, hasSound: a.hasSound ?? false)
                    leftover.removeAll { $0 == a.file || $0 == picture }
                    if let m = media[a.file] { arrived.append(m) }
                }
            }
            s.refused = Array(refused.prefix(20))
            if let flow, !arrived.isEmpty {
                let old = s.fromFlow?.attempt == flow.attempt.id ? s.fromFlow : nil
                s.fromFlow = .init(attempt: flow.attempt.id, media: (old?.media ?? []) + arrived, sure: (old?.sure ?? true) && order?.sure == true)
            }
            s.taken = Array(((s.taken ?? []) + files.prefix(20).compactMap(StudioPickup.mark)).suffix(200))
        }
        saved = true
        return made
    }

    /// Downloads handed in already, for any Short that changed since then.
    public func takenFiles(since: Date) -> Set<Short.Taken> {
        Set(table.values.filter { $0.updated >= since && !$0.missing }.flatMap { (try? load($0.id).short.taken) ?? [] })
    }

    /// "Yes, make the video". `picture` is the one that was on screen.
    public func usePicture(_ id: String, _ picture: String) throws -> Short {
        try change(id) { s in
            try mustBe(s, .picture); try notMaking(s)
            guard s.picture == picture else { throw StudioError(Self.changedText) }
            s.state = .clips; s.openedSite = nil; s.refused = []
        }
    }

    public func anotherPicture(_ id: String) throws -> Short {
        let (s, folder) = try load(id)
        try mustBe(s, .picture, .clips); try notMaking(s); try notReplacing(s); try notOwn(s)
        let made = try change(id) { $0.state = .picture; $0.picture = nil; $0.openedSite = nil; $0.redo = nil }
        drop([s.picture], folder)
        return made
    }

    public func removeClip(_ id: String, _ n: Int) throws -> Short {
        let (s, folder) = try load(id)
        try mustBe(s, .clips); try notMaking(s); try notReplacing(s); try notOwn(s)
        guard s.clips.indices.contains(n), let old = s.clips[n] else { throw StudioError("There is no clip \(n + 1).") }
        let made = try change(id) { $0.clips[n] = nil }
        drop([old.file, old.picture], folder)
        return made
    }

    /// Websites give files any name, so two clips can arrive the wrong way round.
    public func swapClips(_ id: String, _ a: Int, _ b: Int) throws -> Short {
        try change(id) { s in
            try mustBe(s, .clips); try notMaking(s); try notReplacing(s)
            guard s.clips.indices.contains(a), s.clips.indices.contains(b) else { throw StudioError("There is no such clip.") }
            s.clips.swapAt(a, b)
        }
    }

    /// "Use these clips". `pictures` are the ones that were on screen.
    public func useClips(_ id: String, _ pictures: [String]) throws -> Short {
        let s = try change(id) { s in
            try mustBe(s, .clips); try notMaking(s)
            guard s.clipsMissing.isEmpty, !s.clips.isEmpty else { throw StudioError("Not all clips are there yet.") }
            guard s.clips.map({ $0?.picture }) == pictures else { throw StudioError(Self.changedText) }
            s.state = .finishing; s.redo = nil; s.refused = []; s.openedSite = nil
        }
        finish(id)
        return s
    }

    private func notOwn(_ s: Short) throws { if s.own == true { throw StudioError("This is your own video. Start another Short to use a different one.") } }

    /// The owner's own video as a Short: it is checked and copied first; "Use these clips" then finishes it.
    public func own(app: String, title: String, file: URL, aiMade: Bool) async throws -> Short {
        guard StudioRules.clipEndings.contains(file.pathExtension.lowercased()) else { throw StudioError("Choose a video (MP4 or MOV).") }
        let id = try new(app: app, topic: title, look: "", script: nil).id, folder = try load(id).folder
        _ = try change(id) { $0.own = true; $0.aiMade = aiMade }   // from here on it can't be taken for an idea
        do {
            let raw = try bring(file, into: folder, most: StudioRules.maxOwnBytes)
            guard let a = try await checked(.init(items: [.init(file: raw, kind: .clip, name: "clip-" + UUID().uuidString.prefix(8).lowercased())]), folder).first else { throw StudioError("The video can't be checked.") }
            guard let picture = a.picture, let seconds = a.seconds else { throw StudioError("“\(StudioScript.clean(file.lastPathComponent, 80))” can't be used. It has to be a normal video (MP4 or MOV) of at most 3 minutes.") }
            guard seconds <= StudioRules.ownSeconds else { throw StudioError("The video is too long. With the end card it can be at most 2 minutes 57 seconds.") }
            return try change(id) { s in
                try mustBe(s, .idea)
                s.title = StudioScript.clean(title, StudioRules.titleMax)
                s.about = (aiMade ? Self.madeWithAI : "") + (s.app.isEmpty ? "" : "\(s.app) is linked on my channel.")
                s.lines = [.init(text: "")]; s.clips = [.init(file: raw, picture: picture, seconds: seconds, hasSound: a.hasSound ?? false)]
                s.state = .clips
            }
        } catch {
            dropUnfinishedOwn(id, folder)
            throw error
        }
    }

    static let madeWithAI = "Made with AI. "

    /// An import that didn't get through holds only a copy of the owner's file, so nothing of it stays.
    private func dropUnfinishedOwn(_ id: String, _ folder: URL) {
        guard let s = try? ShortFile.read(folder), s.id == id, s.own == true, s.clips.isEmpty, s.lines.isEmpty, s.upload == nil else { return }
        if var row = table[id] { row.removed = true; row.state = .stopped; row.updated = max(tools.now(), row.updated); keep(row) }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The owner corrects their answer about AI in their own video.
    public func setAIMade(_ id: String, _ on: Bool) throws -> Short {
        try change(id) { s in
            try mustBe(s, .ready)
            guard s.own == true else { throw StudioError("Videos with a presenter are always marked as made with AI.") }
            guard (s.aiMade ?? true) != on else { return }
            s.aiMade = on
            if on, !s.about.hasPrefix(Self.madeWithAI) { s.about = Self.madeWithAI + s.about }
            if !on, s.about.hasPrefix(Self.madeWithAI) { s.about = String(s.about.dropFirst(Self.madeWithAI.count)) }
        }
    }

    /// The words of an own video, corrected by the owner: the captions follow them, timed by what was heard.
    public func setWords(_ id: String, _ text: String) throws -> Short {
        let words = StudioScript.clean(text, Short.ownWords)
        if let p = tools.wordProblem(words) { throw StudioError("Words you never use: \(p)") }
        let s = try change(id) { s in
            try mustBe(s, .ready)
            guard s.own == true, s.lines.count == 1 else { throw StudioError("Only the captions of your own video can be changed like this.") }
            guard s.lines[0].text != words else { return }
            s.lines[0].text = words; s.noCaptions = words.isEmpty ? true : nil; s.warnings = warnings(s); s.state = .finishing; s.checks = nil
        }
        if s.state == .finishing { finish(id) }
        return s
    }

    /// The app screen (or the end card's icon) is a file from outside too: checked by the helper. Of a picture only the
    /// helper's copy is kept; a recording of the app stays in the folder as it came and is opened only by the helper.
    /// `until`: the last clip a recording goes on through. An app demo shows it through the two middle clips at once.
    public func setPicture(_ id: String, _ file: URL, icon: Bool = false, clip: Int? = nil, word: String? = nil, until: Int? = nil, start from: Double? = nil) async throws -> Short {
        let (start, folder) = try load(id)
        try mustBe(start, .idea, .picture, .clips, .ready)
        if let clip, !(0..<max(1, start.lines.count)).contains(clip) { throw StudioError("There is no clip \(clip + 1).") }
        let moving = !icon && StudioRules.clipEndings.contains(file.pathExtension.lowercased())
        let raw = try bring(file, into: folder)
        var keep = false
        defer { if !keep { drop([raw], folder) } }
        guard let a = try await checked(.init(items: [.init(file: raw, kind: moving ? .clip : .picture, name: (icon ? "icon-" : "screen-") + UUID().uuidString.prefix(8).lowercased())]), folder).first,
              let picture = a.picture else { throw StudioError("“\(StudioScript.clean(file.lastPathComponent, 80))” \(moving ? "isn't a normal video (MP4 or MOV) of at most 3 minutes." : "isn't a normal picture (PNG, JPEG or HEIC).")") }
        var old: [String?] = []
        do {
            let s = try change(id) { s in
                try mustBe(s, .idea, .picture, .clips, .ready)
                if icon { old = [s.icon]; s.icon = picture } else if moving {
                    old = [s.screen?.picture, s.screen?.video]
                    let demo = s.kind == ShortKind.demo.rawValue, last = max(0, s.lines.count - 1), at = clip ?? (demo ? min(1, last) : max(0, last - 1))
                    s.screen = .init(picture: picture, clip: at, word: demo && word == nil ? nil : Self.cue(word, s, at), video: raw, seconds: a.seconds)
                    try Self.place(&s, until: until ?? (demo && clip == nil ? max(at, last - 1) : nil), start: from)
                    if let mark = StudioPickup.mark(file) { s.taken = Array(((s.taken ?? []) + [mark]).suffix(200)) }   // never taken for a clip
                } else {
                    old = [s.screen?.picture, s.screen?.video]
                    let at = clip ?? max(0, s.lines.count - 2)
                    s.screen = .init(picture: picture, clip: at, word: word.map { StudioScript.clean($0, 60) } ?? (s.lines.indices.contains(at) ? Self.middleWord(s.lines[at].text) : nil))
                }
                if s.state == .ready { s.state = .finishing; s.checks = nil }
            }
            keep = moving
            drop(old, folder)
            if s.state == .finishing { finish(id) }
            return s
        } catch { drop([picture], folder); throw error }
    }

    /// From which word on: nil takes one from the middle, empty means from the start of the clip.
    private static func cue(_ word: String?, _ s: Short, _ at: Int) -> String? {
        guard let word else { return s.lines.indices.contains(at) ? middleWord(s.lines[at].text) : nil }
        let w = StudioScript.clean(word, 60)
        return w.isEmpty ? nil : w
    }

    private static func place(_ s: inout Short, until: Int?, start: Double?) throws {
        guard var screen = s.screen else { return }
        if let until {
            guard (screen.clip..<max(1, s.lines.count)).contains(until) else { throw StudioError("The app screen can end at clip \(screen.clip + 1) to \(max(1, s.lines.count)).") }
            screen.until = until == screen.clip ? nil : until
        }
        if let start {
            guard start >= 0, start < (screen.seconds ?? 0) - 0.5 else { throw StudioError("The recording has \(Int(screen.seconds ?? 0)) seconds. Start earlier.") }
            screen.start = start == 0 ? nil : start
        }
        s.screen = screen
    }

    /// Shows the app screen that is there at another moment.
    public func moveScreen(_ id: String, clip: Int, word: String?, until: Int? = nil, start: Double? = nil) throws -> Short {
        let s = try change(id) { s in
            try mustBe(s, .idea, .picture, .clips, .ready)
            guard let old = s.screen else { throw StudioError("There is no app screen yet.") }
            guard (0..<max(1, s.lines.count)).contains(clip) else { throw StudioError("There is no clip \(clip + 1).") }
            let cue = old.video != nil ? Self.cue(word, s, clip) : word.map { StudioScript.clean($0, 60) } ?? (s.lines.indices.contains(clip) ? Self.middleWord(s.lines[clip].text) : nil)
            s.screen?.clip = clip; s.screen?.until = nil; s.screen?.word = cue
            if old.video != nil { try Self.place(&s, until: until, start: start) }
            if s.screen != old, s.state == .ready { s.state = .finishing; s.checks = nil }
        }
        if s.state == .finishing { finish(id) }
        return s
    }

    public func removeScreen(_ id: String) throws -> Short {
        let (before, folder) = try load(id)
        let s = try change(id) { s in
            try mustBe(s, .idea, .picture, .clips, .ready)
            guard s.screen != nil else { return }
            s.screen = nil
            if s.state == .ready { s.state = .finishing; s.checks = nil }
        }
        drop([before.screen?.video], folder)
        if s.state == .finishing { finish(id) }
        return s
    }

    /// The word at which the app screen takes over: one from the middle of the line that is said only once.
    static func middleWord(_ line: String) -> String? {
        let words = line.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        guard words.count >= 4 else { return nil }
        let low = words.map { $0.lowercased() }
        return words.indices.dropFirst(words.count / 2).first { i in words[i].count >= 3 && low.count { $0 == low[i] } == 1 }.map { words[$0] }
    }

    /// A picture that belongs to no Short (the presenter): checked by the helper in a folder of its own, then the safe copy is kept.
    public func importPicture(_ file: URL, to target: URL) async throws {
        let fm = FileManager.default, work = tools.privateFolder.appending(path: "check-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let raw = try bring(file, into: work)
        guard let a = try await checked(.init(items: [.init(file: raw, kind: .picture, name: "picture")]), work).first, let safe = a.picture else {
            throw StudioError("“\(StudioScript.clean(file.lastPathComponent, 80))” isn't a normal picture (PNG, JPEG or HEIC).")
        }
        try StudioFolder(work).swapIn(work.appending(path: safe), as: target)
    }

    // MARK: Finishing

    /// The two lines of the end card, in the language that is spoken. Anything unknown: English.
    static func endWords(_ language: String) -> (line: String, note: String) {
        switch Locale(identifier: language).language.languageCode?.identifier {
        case "de": ("Im App Store", "Link auf meinem Kanal")
        case "es": ("En el App Store", "Enlace en mi canal")
        case "fr": ("Sur l’App Store", "Lien sur ma chaîne")
        case "it": ("Su App Store", "Link sul mio canale")
        case "ja": ("App Storeで配信中", "リンクはチャンネルに")
        case "ko": ("App Store에서 다운로드", "링크는 제 채널에")
        case "pt": ("Na App Store", "Link no meu canal")
        case "zh": ("已在 App Store 上架", "链接在我的频道")
        default: ("On the App Store", "Link on my channel")
        }
    }

    static func project(_ s: Short) throws -> StudioProject {
        let clips = try s.lines.enumerated().map { n, line -> StudioProject.Clip in
            guard s.clips.indices.contains(n), let c = s.clips[n] else { throw StudioError("Clip \(n + 1) is missing.") }
            let screen = s.screen.flatMap { c in
                (c.clip...max(c.clip, c.video == nil ? c.clip : c.until ?? c.clip)).contains(n)
                    ? StudioProject.Screen(image: c.picture, x: 690, y: 130, width: 330, fullFromWord: n == c.clip ? c.word : nil, video: c.video, start: c.start, goesOn: n > c.clip ? true : nil) : nil
            }
            return .init(file: c.file, line: line.text, label: line.label, screen: screen, own: s.own, silent: s.noCaptions)
        }
        let words = endWords(s.language), end = s.icon.map { StudioProject.EndCard(icon: $0, name: s.app, line: words.line, note: words.note) }
        return StudioProject(clips: clips, end: end, language: s.language)
    }

    func finish(_ id: String) {
        // Also while it is still being worked on: that round may have ended for this Short already.
        if !queue.contains(id) { queue.append(id) }
        next()
    }

    /// Called when the Mac is no longer hot or in Low Power Mode.
    public func wake() { next() }

    public func finishNow(_ id: String) throws { _ = try load(id); hurry.insert(id); next() }

    /// Why the Short is only waiting, or nil while it is really being finished.
    public func waiting(_ id: String) -> String? {
        if working == id { return nil }
        if let i = queue.firstIndex(of: id) { return working != nil || i > 0 ? "Another Short is being finished first." : tools.waitReason() }
        return nil
    }

    private func next() {
        guard opened, working == nil, let i = queue.firstIndex(where: { hurry.contains($0) || tools.waitReason() == nil }) else { return }
        let id = queue.remove(at: i)
        hurry.remove(id); working = id
        workTask = Task { await self.work(id); self.worked() }
    }

    private func worked() { working = nil; workTask = nil; next() }

    private func work(_ id: String) async {
        do {
            let (s, folder) = try load(id)
            guard s.state == .finishing else { return }
            try enoughSpace(folder)
            let data = try JSONEncoder().encode(Self.project(s)), partial = folder.appending(path: ".partial-project")
            try data.write(to: partial)
            try StudioFolder(folder).swapIn(partial, as: folder.appending(path: StudioFolder.projectName))
            let tell = tell
            let result = try await myTurn { [tools] in
                try await tools.helper.finish(folder) { step in
                    // Listening is the first fifth, sound a little, the video the rest.
                    let whole = switch step.step { case "listen": step.done * 0.2; case "sound": 0.2 + step.done * 0.1; case "video": 0.3 + step.done * 0.68; case "done": 1.0; default: 0.98 }
                    tell.yield(.progress(id, whole))
                }
            }
            let made = try change(id) { now in
                guard now.state == .finishing, now.clips == s.clips, now.screen == s.screen, now.lines == s.lines else { return }
                if now.own == true, now.noCaptions != true, now.lines.count == 1, now.lines[0].text.isEmpty, let heard = result.wordChecks.first?.heard {
                    now.lines[0].text = StudioScript.clean(heard, Short.ownWords); now.warnings = warnings(now)
                }
                now.state = .ready; now.problem = nil; now.resume = nil
                now.checks = .init(seconds: result.seconds, words: result.wordChecks.map(\.state), heard: result.wordChecks.map { StudioScript.clean($0.heard, 400) }, loudness: result.loudness)
                if let at = now.publicAt, at < tools.now().addingTimeInterval(StudioRules.leadTime) { now.publicAt = nil }
                if now.publicAt == nil { now.publicAt = tools.settings().plan?.next(after: tools.now(), taken: taken(except: id)) }
            }
            if made.state == .ready { tell.yield(.ready(id)) } else if made.state == .finishing { queue.append(id) }
        } catch is CancellationError {
            // Stopped, or Studio is off. A Short still in `finishing` is taken up at the next start.
        } catch {
            fail(id, (error as? StudioError)?.message ?? "Finishing the video stopped unexpectedly.", .finishAgain, back: .finishing)
        }
    }

    func fail(_ id: String, _ text: String, _ way: Short.Problem.Way, back: ShortState, _ edit: (inout Short) -> Void = { _ in }) {
        guard let s = try? change(id, { s in
            guard !s.state.isOver else { return }
            s.state = .problem; s.resume = back; s.problem = .init(text: text, way: way); edit(&s)
        }), s.state == .problem else { return }
        tell.yield(.stuck(id))
    }

    private func taken(except id: String) -> [Date] {
        table.values.filter { $0.id != id && ($0.state.isOnYouTube || [.ready, .approved, .uploading].contains($0.state)) }.compactMap(\.publicAt)
    }

    // MARK: 3. Watch

    public func edit(_ id: String, title: String? = nil, about: String? = nil, publicAt: Date? = nil) throws -> Short {
        try change(id) { s in
            try mustBe(s, .idea, .picture, .clips, .finishing, .ready, .saved)
            if let title { s.title = StudioScript.clean(title, 300) }
            if let about { s.about = String(about.prefix(10_000)).trimmingCharacters(in: .whitespacesAndNewlines) }
            if let p = StudioRules.textProblem(title: s.title, about: s.about) { throw StudioError(p) }
            if let p = tools.wordProblem(s.title + "\n" + s.about) { throw StudioError("Words you never use: \(p)") }
            if let publicAt {
                guard publicAt >= tools.now().addingTimeInterval(StudioRules.leadTime) else { throw StudioError("The public time must be at least 15 minutes away.") }
                s.publicAt = publicAt
            }
            s.warnings = warnings(s)
        }
    }

    private func notReplacing(_ s: Short) throws {
        if let n = s.redo, s.kept != nil { throw StudioError("Clip \(n + 1) is being made again. Make it first, or keep the old one.") }
    }

    /// "Keep the old one": the clip that was to be replaced is used again, and the video is finished anew on this Mac.
    public func keepOld(_ id: String) throws -> Short {
        let s = try change(id) { s in
            if s.problem?.way != .payAgain { try mustBe(s, .clips) }
            try notMaking(s)
            guard let n = s.redo, let old = s.kept, s.clips.indices.contains(n), s.clips[n] == nil else { throw StudioError("There is no old clip any more.") }
            s.clips[n] = old; s.kept = nil; s.redo = nil
            s.state = .finishing; s.problem = nil; s.resume = nil; s.lost = nil; s.refused = []; s.note = nil; s.openedSite = nil
        }
        finish(id)
        return s
    }

    /// "One clip" under "Change something". The old clip stays until the new one is here.
    public func redoClip(_ id: String, _ n: Int) throws -> Short {
        try change(id) { s in
            guard s.state == .ready || s.problem?.way == .redoClip else { return try mustBe(s, .ready) }
            guard s.clips.indices.contains(n) else { throw StudioError("There is no clip \(n + 1).") }
            try notOwn(s)
            s.state = .clips; s.redo = n; s.kept = s.clips[n]; s.clips[n] = nil; s.openedSite = nil; s.checks = nil; s.problem = nil; s.resume = nil; s.refused = []
        }
    }

    public func backToIdea(_ id: String) throws -> Short { try change(id) { s in try mustBe(s, .picture, .clips, .ready); try notMaking(s); try notOwn(s); s.state = .idea } }

    /// `byOwner`: the button on the page, which also ends the app's own work on this Short.
    public func save(_ id: String, byOwner: Bool = false) async throws -> Short {
        let s = try change(id) { s in if s.state == .saved { return }; try mustBe(s, .ready); s.state = .saved }
        shown = shown.filter { $0.value.approval.shortID != id }
        if byOwner { await tools.paying?.ledger.closeAuto(id) }
        return s
    }

    /// What stands in the way of the Yes, in plain words, or nil.
    public func publishProblem(_ id: String) async -> String? {
        do { _ = try await values(id, fresh: false); return nil } catch { return Self.plain(error) }
    }

    static func plain(_ error: any Error) -> String {
        (error as? StudioError)?.message ?? (error as? YouTubeProblem)?.text ?? (error is URLError ? "YouTube can't be reached right now." : "Something went wrong. Try again.")
    }

    /// For the page: the hash of a file, read in full again only when the file on disk is another one or was written to.
    private func shownHash(_ file: URL) throws -> String {
        let stamp = FileStamp(file)
        if let stamp, let known = hashes[file.path], known.stamp == stamp { return known.hash }
        readsForDisplay += 1
        let hash = try StudioRules.hash(file)
        hashes[file.path] = stamp.flatMap { $0 == FileStamp(file) ? ($0, hash) : nil }
        return hash
    }

    /// Which files the page shows right now, with or without YouTube.
    public func shownFiles(_ id: String) throws -> ShownFiles {
        let f = StudioFolder(try load(id).folder)
        return ShownFiles(video: try shownHash(f.file(StudioFolder.videoName, maxBytes: 2_000_000_000)), cover: try shownHash(f.file(StudioFolder.coverName, maxBytes: 2_000_000)))
    }

    /// The values as they are this moment, with the live channel. `fresh`: both files are read in full, as the Yes needs it.
    private func values(_ id: String, fresh: Bool) async throws -> Approval {
        let (s, folder) = try load(id)
        try mustBe(s, .ready)
        if let p = StudioRules.textProblem(title: s.title, about: s.about) { throw StudioError(p) }
        if let p = tools.wordProblem(s.title + "\n" + s.about) { throw StudioError("Words you never use: \(p)") }
        guard let kids = tools.settings().madeForKids else { throw StudioError("Say in Studio settings whether your videos are made for kids.") }
        if let p = try await tools.youTube.missingRights() { throw StudioError(p) }
        let channel = try await tools.youTube.channel()
        if s.publicAt.map({ $0 < tools.now().addingTimeInterval(StudioRules.leadTime) }) ?? true {
            let busy = taken(except: id) + ((try? await tools.youTube.scheduledTimes(channel)) ?? [])
            guard let at = tools.settings().plan?.next(after: tools.now(), taken: busy) else { throw StudioError("Pick the time when it should go public.") }
            _ = try change(id) { if $0.state == .ready { $0.publicAt = at } }
        }
        let now = try load(id).short
        try mustBe(now, .ready)
        let f = StudioFolder(folder)
        let video = try f.file(StudioFolder.videoName, maxBytes: 2_000_000_000), cover = try f.file(StudioFolder.coverName, maxBytes: 2_000_000)
        let bytes = (try? video.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return Approval(shortID: id, file: try fresh ? StudioRules.hash(video) : shownHash(video), fileBytes: Int64(bytes), cover: try fresh ? StudioRules.hash(cover) : shownHash(cover), title: now.title, about: now.about,
                        publicAt: now.publicAt ?? .distantPast, channelID: channel.id, channelTitle: channel.title, madeForKids: kids, aiMark: now.own == true ? now.aiMade ?? true : true)
    }

    /// For the page only: fixes what is on screen. The Yes for it lives in memory, works once and is never written down.
    public func show(_ id: String) async throws -> ShownShort {
        let approval = try await values(id, fresh: false)
        if let same = shown.values.first(where: { $0.approval == approval }) { return same }
        shown = shown.filter { $0.value.approval.shortID != id }
        guard let folder = folder(id) else { throw StudioError(Self.missingText) }
        let s = ShownShort(id: UUID(), approval: approval, video: folder.appending(path: StudioFolder.videoName), cover: folder.appending(path: StudioFolder.coverName),
                           changed: seen[id].map { $0 != approval } ?? false)
        if !s.changed { seen[id] = approval }
        shown[s.id] = s
        return s
    }

    /// The owner looked at the changed version on screen. Only the page calls it.
    public func lookedAgain(_ click: UUID) throws -> ShownShort {
        guard var s = shown[click] else { throw StudioError(Self.changedText) }
        s.changed = false; shown[click] = s; seen[s.approval.shortID] = s.approval
        return s
    }

    /// The owner's click on "Yes, schedule it". Only the page calls it; no command, card or file can.
    public func yes(_ click: UUID) async throws -> Short {
        guard let s = shown.removeValue(forKey: click), !s.changed else { throw StudioError(Self.changedText) }
        let id = s.approval.shortID
        guard upload == nil else { throw StudioError("Another Short is being uploaded. Wait until it is done.") }
        guard try await values(id, fresh: true) == s.approval else { throw StudioError(Self.changedText) }
        let home = tools.privateFolder.appending(path: id, directoryHint: .isDirectory), fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for (from, name, hash) in [(s.video, StudioFolder.videoName, s.approval.file), (s.cover, StudioFolder.coverName, s.approval.cover)] {
            let to = home.appending(path: name)
            try? fm.removeItem(at: to)
            do { try fm.copyItem(at: from, to: to) } catch { throw StudioError("The approved video can't be copied. Is the disk full?") }
            guard try StudioRules.hash(to) == hash else { throw StudioError(Self.changedText) }
        }
        guard upload == nil else { throw StudioError("Another Short is being uploaded. Wait until it is done.") }
        let now = try change(id) { now in
            try mustBe(now, .ready)
            now.state = .approved; now.problem = nil; now.resume = nil; now.note = nil
        }
        startUpload(s.approval)
        await tools.paying?.ledger.closeAuto(id)
        return now
    }

    // MARK: Upload

    private func startUpload(_ a: Approval) {
        tell.yield(.uploading(true))
        upload = (a.shortID, Task { await self.send(a); self.uploadEnded() })
    }
    private func uploadEnded() { upload = nil; tell.yield(.uploading(false)) }

    private func approvedCopy(_ id: String, _ name: String) -> URL { tools.privateFolder.appending(path: id, directoryHint: .isDirectory).appending(path: name) }

    private enum Halt: Error { case changed, late, channel(String) }

    /// Right before sending and before every resume: same file, same channel, enough time.
    private func recheck(_ a: Approval) async throws {
        guard a.publicAt >= tools.now().addingTimeInterval(StudioRules.leadTime) else { throw Halt.late }
        guard (try? StudioRules.hash(approvedCopy(a.shortID, StudioFolder.videoName))) == a.file else { throw Halt.changed }
        let live = try await tools.youTube.channel()
        guard live.id == a.channelID else { throw Halt.channel(live.title) }
    }

    private func send(_ a: Approval) async {
        let id = a.shortID, client = tools.youTube
        var session: URL?
        do {
            var from: Int64 = 0
            session = tools.vault.get(id).flatMap { URL(string: $0) }
            let old = try load(id).short.upload
            if let open = session {
                // Cut off before: YouTube is asked first, nothing is sent blindly a second time.
                switch try await client.ask(open, total: old?.approval.fileBytes ?? a.fileBytes) {
                case .made(let made): return await done(id, made, a)
                case .gone: return await lost(a, old)
                case .refused(let why): tools.vault.remove(id); return fail(id, "YouTube ended the upload: \(why)", .lookOnYouTube, back: .ready)
                case .later: return unsure(id)
                case .more(let n):
                    if old?.approval == a { from = n } else { tools.vault.remove(id); session = nil }   // other values: a new upload
                }
            } else if let old, old.videoID == nil { return await lost(a, old) }
            try await recheck(a)
            try Task.checkCancellation()
            _ = try change(id) { s in
                guard s.state == .approved else { throw CancellationError() }
                s.state = .uploading
                s.upload = .init(started: tools.now(), approval: a, sent: from)
            }
            if session == nil {
                let fresh: URL
                do { fresh = try await client.open(a); try tools.vault.set(id, fresh.absoluteString) } catch {
                    // No byte of the video went out, so nothing can be on YouTube.
                    tools.vault.remove(id)
                    if Task.isCancelled { _ = try? change(id) { $0.upload = nil }; return }
                    return fail(id, Self.plain(error) + " Nothing was uploaded.", .continueUpload, back: .ready) { $0.upload = nil }
                }
                session = fresh
            }
            guard let open = session else { return }
            try await pieces(a, open, from)
        } catch is CancellationError {
        } catch Halt.changed { fail(id, "The approved video changed, so nothing was sent.", .continueUpload, back: .ready)
        } catch Halt.late { await tooLate(a, session)
        } catch Halt.channel(let now) { fail(id, "YouTube is now signed in to “\(now)”, not “\(a.channelTitle)”. Nothing was sent.", .openSettings, back: .ready)
        } catch { if !Task.isCancelled { unsure(id, Self.plain(error)) } }
    }

    private func pieces(_ a: Approval, _ session: URL, _ start: Int64) async throws {
        let id = a.shortID, client = tools.youTube, file = approvedCopy(id, StudioFolder.videoName)
        var from = start, failures = 0
        while !Task.isCancelled {
            guard a.publicAt >= tools.now().addingTimeInterval(StudioRules.leadTime) else { return await tooLate(a, session) }
            var answer = (try? await client.send(session, file: file, from: from, total: a.fileBytes)) ?? .later
            if Task.isCancelled { return }
            while answer == .later {
                failures += 1
                guard failures <= 8 else { return unsure(id) }
                try await tools.pause(.seconds(min(60, 1 << failures)))
                try await recheck(a)
                answer = (try? await client.ask(session, total: a.fileBytes)) ?? .later
                if Task.isCancelled { return }
            }
            switch answer {
            case .made(let made): return await done(id, made)
            case .gone: return await lost(a, (try? load(id).short.upload) ?? nil)
            case .refused(let why): tools.vault.remove(id); return fail(id, "YouTube refused the video: \(why)", .lookOnYouTube, back: .ready)
            case .more(let n):
                if n > from { failures = 0 } else { failures += 1 }
                guard failures <= 8, n <= a.fileBytes else { return unsure(id) }
                from = n
                tell.yield(.progress(id, Double(n) / Double(max(1, a.fileBytes))))
            case .later: return unsure(id)
            }
        }
    }

    /// The public time is too close. Asked once more: only when YouTube says for sure that parts are missing, the address and
    /// the record are dropped. Without a clear answer both stay, so a new Yes asks that address first and never sends twice.
    private func tooLate(_ a: Approval, _ session: URL?) async {
        let id = a.shortID
        if let session {
            switch try? await tools.youTube.ask(session, total: a.fileBytes) {
            case .made(let made)?: return await done(id, made)
            case .more?: tools.vault.remove(id)
            case .gone?: return await lost(a, (try? load(id).short.upload) ?? nil)
            case .refused?, .later?, nil:
                fail(id, Self.maybeText + " The public time is too close and YouTube gave no clear answer. Continue asks YouTube first and never sends it twice.",
                     .continueUpload, back: .ready) { $0.upload?.unknown = true }
                return askAgain()
            }
        }
        fail(id, "The public time is less than 15 minutes away, so the upload was ended. Pick a new time.", .newTime, back: .ready) { $0.upload = nil; $0.publicAt = nil }
    }

    /// The upload's address is gone: the channel is looked through, else the owner is asked. Never a blind second upload.
    private func lost(_ a: Approval, _ old: Short.Upload?) async {
        let id = a.shortID
        tools.vault.remove(id)
        let title = old?.approval.title ?? a.title, since = old?.started ?? tools.now()
        if let channel = try? await tools.youTube.channel(), let found = try? await tools.youTube.find(title: title, since: since, on: channel) {
            return await done(id, .init(id: found, aiMark: false), a)
        }
        fail(id, "The upload was cut off and YouTube doesn't know it any more. Please look in YouTube Studio whether the video is there.", .lookOnYouTube, back: .ready)
    }

    private func unsure(_ id: String, _ why: String = "YouTube can't be reached.") {
        fail(id, why + " Your Short is safe. Continue when the connection is back.", .continueUpload, back: .ready) { $0.upload?.unknown = true }
    }

    /// YouTube had the video from an earlier Yes: the Short shows that version again. Says which later changes weren't used.
    private static func back(_ s: inout Short, to first: Approval, from latest: Approval?) -> String? {
        var other: [String] = []
        if s.title != first.title { other.append("title") }
        if !same(first.about, s.about) { other.append("description") }
        if let at = s.publicAt, abs(at.timeIntervalSince(first.publicAt)) > 1 { other.append("public time") }
        if let latest {
            if latest.file != first.file { other.append("video") }
            if latest.madeForKids != first.madeForKids { other.append("made-for-kids answer") }
            if latest.aiMark != first.aiMark { other.append("AI mark") }
        }
        s.title = first.title; s.about = first.about; s.publicAt = first.publicAt
        return other.isEmpty ? nil : "YouTube already had this video from your earlier Yes, so these later changes weren't used: \(other.joined(separator: ", ")). Shown here is the version that was uploaded."
    }

    /// `latest`: the Yes that was just given, when YouTube may have the video from an earlier one.
    private func done(_ id: String, _ made: YouTubeClient.Made, _ latest: Approval? = nil) async {
        tools.vault.remove(id)
        let seen = try? await tools.youTube.look(made.id)
        guard let s = try? change(id, { s in
            guard var u = s.upload else { return }
            var notes = [Self.back(&s, to: u.approval, from: latest)].compactMap { $0 }
            u.videoID = made.id; u.aiMarkConfirmed = made.aiMark; u.unknown = nil; u.sent = u.approval.fileBytes
            if u.approval.aiMark, !made.aiMark { notes.append("YouTube didn't confirm the AI mark. Please check it in YouTube Studio.") }
            if let seen {
                if !seen.isPrivate { notes.append("YouTube doesn't show it as private.") }
                if let at = seen.publishAt { if abs(at.timeIntervalSince(u.approval.publicAt)) > 60 { notes.append("YouTube shows another public time.") } } else { notes.append("YouTube didn't confirm the public time. Please check it in YouTube Studio.") }
                if seen.kids != nil, seen.kids != u.approval.madeForKids { notes.append("YouTube shows another made-for-kids answer.") }
                // What is shown from here on is what YouTube really has.
                if let t = seen.title, !t.isEmpty { s.title = t; u.approval.title = t }
                if let t = seen.about, !t.isEmpty, !Self.same(t, s.about) { s.about = t; u.approval.about = t }
                if let at = seen.publishAt { u.approval.publicAt = at }
            } else { notes.append("The settings couldn't be read back from YouTube. Please check them in YouTube Studio.") }
            s.upload = u; s.publicAt = u.approval.publicAt; s.state = .scheduled; s.problem = nil; s.resume = nil
            s.note = notes.isEmpty ? nil : notes.joined(separator: " ")
        }), s.state == .scheduled else { return }
        tell.yield(.scheduled(id))
        startCover(id)
    }

    private func startCover(_ id: String) {
        guard covers[id] == nil else { return }
        covers[id] = Task { await self.cover(id); self.covers[id] = nil }
    }

    private static let ownCover = "YouTube keeps its own cover:"

    /// Set once YouTube has finished processing, only from the approved copy. After quitting it waits for a click.
    private func cover(_ id: String) async {
        guard let u = (try? load(id).short.upload) ?? nil, let video = u.videoID, u.coverDone != true else { return }
        var wait = 10
        while !Task.isCancelled {
            let state = (try? await tools.youTube.look(video))??.processing
            if state == "succeeded" { break }
            guard state != "failed", state != "terminated", wait <= 640 else { return }
            guard (try? await tools.pause(.seconds(wait))) != nil else { return }
            wait *= 2
        }
        guard !Task.isCancelled else { return }
        var why: String?
        if let data = try? Data(contentsOf: approvedCopy(id, StudioFolder.coverName)), data.count <= 2_000_000,
           (try? StudioRules.hash(approvedCopy(id, StudioFolder.coverName))) == u.approval.cover {
            do { try await tools.youTube.setCover(video, jpeg: data) } catch { why = Self.plain(error) }
        } else { why = "The approved cover changed." }
        _ = try? change(id) { s in
            s.upload?.coverDone = why == nil
            // What an earlier try said (always the last part) is over.
            let old = s.note ?? "", before = old.range(of: Self.ownCover).map { String(old[..<$0.lowerBound]) } ?? old
            s.note = [before.trimmingCharacters(in: .whitespaces), why.map { "\(Self.ownCover) \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            if s.note?.isEmpty == true { s.note = nil }
        }
    }

    /// The owner's click on "Set the cover" after the app was closed in between, or after YouTube didn't take it.
    public func setCover(_ id: String) async throws -> Short {
        guard try load(id).short.upload?.videoID != nil else { throw StudioError("That isn't possible at this step.") }
        startCover(id)
        await covers[id]?.value
        return try load(id).short
    }

    /// The owner looked in YouTube Studio.
    public func settle(_ id: String, isThere: Bool) throws -> Short {
        try change(id) { s in
            guard s.problem?.way == .lookOnYouTube else { throw StudioError("That isn't possible at this step.") }
            s.problem = nil; s.resume = nil
            if isThere { s.state = .scheduled; if let first = s.upload?.approval { s.note = Self.back(&s, to: first, from: nil) ?? s.note } } else { s.state = .ready; s.upload = nil }
        }
    }

    // MARK: Off the list

    /// Only the owner's click. Takes a Short off the page's lists; its folder and files are left alone.
    public func removeFromList(_ id: String) async throws {
        guard var row = table[id] else { throw StudioError("There is no Short with this id.") }
        guard row.state != .scheduled || row.publicAt == nil else { throw StudioError("It is scheduled on YouTube, so it stays listed until it is public.") }
        if !row.state.isOver {
            // Without its folder there is nothing to open, so it is stopped on the way.
            guard row.missing else { throw StudioError("Stop it first.") }
            _ = try await stop(id, byOwner: true)
            row = table[id] ?? row
        }
        if let ledger = tools.paying?.ledger { await ledger.endFree(id); await ledger.closeAuto(id) }
        row.removed = true; row.updated = max(tools.now(), row.updated); keep(row)
        tell.yield(.changed(id))
    }

    // MARK: Stop and continue

    public func stop(_ id: String, byOwner: Bool = false) async throws -> Short? {
        // Anyone's Stop ends the click-free runs for good; only the owner's makes room for the next automatic Short.
        if let ledger = tools.paying?.ledger, table[id]?.state.isOnYouTube != true {
            await ledger.endFree(id)
            if byOwner { await ledger.closeAuto(id); if table[id] == nil { return nil } }
        }
        offers = offers.filter { $0.value.short != id }
        guard let row = table[id] else { throw StudioError("There is no Short with this id.") }
        shown = shown.filter { $0.value.approval.shortID != id }
        queue.removeAll { $0 == id }; hurry.remove(id)
        if working == id { workTask?.cancel() }
        if let u = upload, u.id == id, !row.state.isOnYouTube { u.task.cancel(); await u.task.value }
        guard let before = try? load(id).short else {
            // Works without the folder; counts when the folder comes back.
            if row.state.isOnYouTube { throw StudioError(Self.onYouTubeText) }
            var r = row; r.state = .stopped; r.updated = tools.now(); r.missing = true; keep(r); tell.yield(.changed(id))
            return nil
        }
        if before.state.isOnYouTube { throw StudioError(Self.onYouTubeText) }
        if before.state == .stopped { return before }
        var note: String?, unknown: Bool?
        if let u = before.upload, u.videoID == nil, let session = tools.vault.get(id).flatMap({ URL(string: $0) }) {
            switch try? await tools.youTube.ask(session, total: u.approval.fileBytes) {
            case .made(let made)?: await done(id, made); return try load(id).short
            case .more?: break
            case .gone?, .refused?: tools.vault.remove(id); note = Self.maybeText; unknown = true
            case .later?, nil: note = Self.maybeText; unknown = true
            }
        }
        let s = try change(id) { s in
            guard !s.state.isOnYouTube else { return }
            s.resume = [.approved, .uploading].contains(s.state) ? .ready : s.state == .problem ? s.resume : s.state
            s.state = .stopped; s.problem = nil; s.openedSite = nil; s.note = note
            s.upload?.unknown = unknown
        }
        if unknown == true { askAgain() }
        return s
    }
    static let maybeText = "This video may already be on YouTube."

    public func carryOn(_ id: String) throws -> Short {
        let s = try change(id) { s in
            guard s.state == .stopped || s.state == .problem || s.state == .saved else { return try mustBe(s, .stopped) }
            if s.problem?.way == .lookOnYouTube { throw StudioError("Look in YouTube Studio first whether the video is there.") }
            s.state = s.state == .saved ? .ready : s.resume ?? .idea
            if [.approved, .uploading, .problem, .stopped].contains(s.state) { s.state = .ready }
            s.resume = nil; s.problem = nil; s.note = nil
            if let lost = s.lost, !s.isMaking { s.refused = [lost]; s.lost = nil }
            if s.state == .clips, s.paid == true, !s.isMaking, s.clipsMissing.isEmpty, !s.clips.isEmpty { s.state = .finishing; s.redo = nil }
        }
        if s.state == .finishing { finish(id) }
        if s.isMaking { Task { await self.recover(only: id) } }
        return s
    }

    /// Shorts whose upload was stopped while YouTube couldn't be reached: asked again with growing pauses, a few times only.
    private func askAgain() {
        guard opened, asking == nil else { return }
        asking = Task {
            var wait = 60
            for _ in 0..<8 {
                let open = self.table.values.filter { $0.state == .stopped || $0.state == .problem }.map(\.id).filter { (try? self.load($0).short.upload)??.unknown == true }
                if open.isEmpty { break }
                for id in open where self.upload?.id != id { await self.askOnce(id) }
                guard (try? await self.tools.pause(.seconds(wait))) != nil else { break }
                wait = min(wait * 2, 3_600)
            }
            self.asking = nil
        }
    }

    private func askOnce(_ id: String) async {
        guard let u = (try? load(id).short.upload) ?? nil, let session = tools.vault.get(id).flatMap({ URL(string: $0) }),
              let answer = try? await tools.youTube.ask(session, total: u.approval.fileBytes), !Task.isCancelled else { return }
        switch answer {
        case .made(let made): await done(id, made)
        case .more: _ = try? change(id) { $0.upload?.unknown = nil; if $0.state == .stopped { $0.note = nil } }
        default: break
        }
    }

    // MARK: Folders

    /// A Short whose folder was moved, or one missing after a restore.
    public func found(_ folder: URL) throws -> Short {
        let url = StudioFolder(folder).url, s = try ShortFile.read(url)
        if let row = table[s.id], row.folder != url.path, ShortFile.exists(URL(fileURLWithPath: row.folder)) {
            throw StudioError("This Short is already listed from another folder.")
        }
        var row = table[s.id] ?? ShortRow(id: s.id, folder: url.path, state: s.state, title: s.title, app: s.app, publicAt: Self.publicTime(s), updated: s.updated, videoID: s.upload?.videoID)
        row.folder = url.path; row.missing = false; row.removed = nil
        keep(row)
        let now = try change(s.id) { s in   // also applies a Stop that was made while the folder was away
            if [.approved, .uploading].contains(s.state) { s.state = .problem; s.resume = .ready; s.problem = .init(text: "The upload was cut off. Look at the Short once more to continue it.", way: .continueUpload) }
        }
        if now.state == .finishing { finish(now.id) }
        if now.isMaking || uncollectedOrWaiting(now.id) { Task { await self.recover(only: now.id) } }
        tell.yield(.changed(now.id))
        return now
    }

    public static let keepDays = 30.0
    /// Over for 30 days: their raw clips and approved copies are offered for the Trash, never removed unasked.
    public func oldOnes() -> [ShortRow] {
        table.values.filter { $0.removed != true && !$0.cleaned && $0.state.isOver && $0.state != .scheduled && tools.now().timeIntervalSince(max($0.updated, $0.publicAt ?? .distantPast)) > Self.keepDays * 86_400 }
    }

    public func clean(_ ids: [String]) -> Int {
        var count = 0
        for id in ids where oldOnes().contains(where: { $0.id == id }) {
            guard let (s, folder) = try? load(id) else { continue }
            for name in (s.clips + [s.kept]).map({ $0?.file }) + [s.screen?.video] { guard let name else { continue }; try? FileManager.default.trashItem(at: folder.appending(path: name), resultingItemURL: nil) }
            let copy = tools.privateFolder.appending(path: id, directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: copy.path) { try? FileManager.default.trashItem(at: copy, resultingItemURL: nil) }
            if var row = table[id] { row.cleaned = true; keep(row) }
            count += 1
        }
        return count
    }

    /// Views of the newest videos, asked at most once an hour and only when the page is looked at.
    public func refreshViews() async {
        let mine = table.values.filter { $0.state == .public && $0.videoID != nil }.sorted { ($0.publicAt ?? .distantPast) > ($1.publicAt ?? .distantPast) }.prefix(50)
        guard !mine.isEmpty, mine.contains(where: { tools.now().timeIntervalSince($0.viewsAt ?? .distantPast) > 3_600 }), tools.youTube.hasSignIn,
              let views = try? await tools.youTube.views(mine.compactMap(\.videoID)) else { return }
        for row in mine { if var r = table[row.id], let v = r.videoID.flatMap({ views[$0] }) { r.views = v; r.viewsAt = tools.now(); keep(r) } }
    }
}
