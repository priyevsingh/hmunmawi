import AppKit
import HmunmawiCore
import HmunmawiStudio

/// The `hm studio-*` commands: the same steps as the page, through the same engine. What only the owner can do (the Yes for
/// an upload, the settings, finding a folder, deciding whether a video is on YouTube) has no command.
@MainActor
enum StudioCommands {
    static let off = "Studio is off. The owner can switch it on in Settings → Studio."
    static let noKey = "The owner makes videos on a website, so nothing was started or paid. Use studio-prompt and the video website instead."
    /// Engine steps the page has and agents don't, on purpose.
    static let ownerOnly: Set<String> = ["show", "lookedAgain", "yes", "setCover", "settle", "found", "removeFromList", "clean", "importPicture", "pay", "looked", "byOwner", "keepOld", "relatedDone", "reschedule", "unschedule", "setAIMade", "settleChanges", "mayStartByItself", "pickByItself", "flowStarts", "addFromFlow", "stillFits", "useFromFlow"]

    /// Why an agent may not let Studio open Flow. The first check is the owner's, on the page, where the notice is.
    static var flowRefusal: String? {
        if StudioPrefs.site != "flow" || StudioPrefs.withKey { return "The owner doesn't use Google Flow." }
        if !StudioPrefs.flowItself { return "The owner works on Google Flow by hand (Settings → Studio → Google Flow)." }
        return StudioPrefs.flowAgreed ? nil : "The owner hasn't read the notice and chosen the Flow account yet. They do it on the Studio page, in the step that makes the picture."
    }

    /// Runs one command. `agent` may be told to write the words itself, or use the owner's paid AI key only when allowed.
    static func run(_ command: String, _ args: [String: String], agent: String) async -> [String: Any] {
        let studio = StudioModel.shared
        do {
            let e = try await studio.ready()
            switch command {
            case "studio-status":
                if args["id"] != nil { return try await answer(try await pick(args, e), e) }
                if let ask = StudioFlow.shared.ask { return ["ok": true, "result": ["needs_the_owner": ask.text, "short": ask.short, "next_step": "Tell the owner: a note on their screen says what to do on Google Flow; they press Continue there."]] }
                let rows = studio.rows.isEmpty ? await e.rows() : studio.rows
                return ["ok": true, "result": ["shorts": rows.filter { !$0.state.isOver || $0.state == .scheduled }.prefix(50).map(row), "over": rows.count { $0.state.isOver }, "posting_days_without_a_short": (await e.emptyDays(ask: false) ?? []).map(\.localDay),
                                               "next_step": rows.contains { !$0.state.isOver } ? "studio-status id=<id> says what is next for one Short." : "studio-topics for ideas, then studio-new."] as [String: Any]]
            case "studio-topics":
                guard let model = AppDelegate.model ?? testModel else { return bad("The app isn't ready yet.") }
                return ["ok": true, "result": ["topics": studio.ideas(model).prefix(100).map { ["app": $0.app, "topic": $0.text] }, "apps": StudioModel.apps(model), "next_step": "studio-new with an app and a topic."] as [String: Any]]
            case "studio-topic-add":
                try studio.addTopic(app: args["app"] ?? "", text: args["topic"] ?? "")
                return ["ok": true, "result": "Topic saved. Next: studio-new."]
            case "studio-account":
                let all = StudioPrefs.accounts, wanted = StudioScript.clean(args["name"] ?? "", 60)
                guard let found = all.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) else {
                    return bad("Give name=<one of: \(all.map(\.name).joined(separator: ", "))>.")
                }
                StudioPrefs.use(found.id); studio.settingsChanged()
                return ["ok": true, "result": "Now using \(found.name). The owner signs in to it on the website."]
            case "studio-new":
                let app = args["app"] ?? "", topic = args["topic"] ?? ""
                guard !InputRule.name.clean(app).isEmpty, !topic.isEmpty else { return bad("Give app=<name> and topic=<what the Short is about>.") }
                if args["prompt"] != nil, args["lines"] == nil { return bad("With prompt=<your video prompt> also give lines=<the words said in each clip>.") }
                if (args["prompt"]?.count ?? 0) > StudioScript.promptMax { return bad("The prompt can be \(StudioScript.promptMax) characters at most.") }
                guard let kind = kind(args) else { return bad("Give kind=<\(ShortKind.allCases.map(\.rawValue).joined(separator: ", "))>.") }
                let look = studio.look(args["look"] ?? "", app: app), chosen = kind ?? (args["lines"] == nil ? studio.kind(app: app, topic: topic) : nil)
                let script = try await words(args, app: app, topic: topic, look: look, kind: chosen ?? .talk, agent: agent)
                var s = try await e.new(app: app, topic: topic, look: look.isEmpty && args["lines"] != nil ? StudioPrefs.usualLook : look, kind: chosen, script: script)
                if let prompt = args["prompt"] { s = try await e.setOwnPrompt(s.id, prompt) }
                await studio.addIcon(s.id, e)
                studio.dropTopic(app: app, text: topic)
                return try await answer(try await start(s, e), e)
            case "studio-look":
                let s = try await pick(args, e)
                // An own prompt keeps its own words: an AI never writes them for it.
                if let prompt = args["prompt"], !prompt.isEmpty, args["lines"] == nil, s.lines.isEmpty || (args["topic"].map { $0 != s.topic } ?? false) || (args["app"].map { $0 != s.app } ?? false) {
                    return bad("With prompt=<your video prompt> also give lines=<the words said in each clip>.")
                }
                if (args["prompt"]?.count ?? 0) > StudioScript.promptMax { return bad("The prompt can be \(StudioScript.promptMax) characters at most.") }
                if s.ownPrompt != nil, args["lines"] != nil, args["prompt"] == nil, (args["topic"] ?? s.topic) == s.topic, (args["app"] ?? s.app) == s.app {
                    return bad("This Short uses your own prompt. Give prompt=<the prompt with the new words> too, or prompt= (empty) for the standard one.")
                }
                guard let kind = kind(args) else { return bad("Give kind=<\(ShortKind.allCases.map(\.rawValue).joined(separator: ", "))>.") }
                if args["app"] != nil || args["topic"] != nil || args["look"] != nil || kind != nil || s.state == .ready || s.state == .clips {
                    if s.state == .ready || s.state == .clips { _ = try await e.backToIdea(s.id) }
                    _ = try await e.setIdea(s.id, app: args["app"], topic: args["topic"], look: args["look"] ?? (s.look.isEmpty ? studio.scene(args["app"] ?? s.app) : nil), kind: kind)
                }
                let now = try await e.short(s.id)
                if args["lines"] != nil || now.lines.isEmpty || (kind != nil && now.ownPrompt == nil) {
                    guard let script = try await words(args, app: now.app, topic: now.topic, look: now.look, kind: now.kind.flatMap(ShortKind.init) ?? studio.kind(app: now.app, topic: now.topic), agent: agent) else { return bad("Give lines=<line 1|line 2|line 3|line 4>.") }
                    _ = try await e.setScript(s.id, script)
                }
                if let prompt = args["prompt"] { _ = try await e.setOwnPrompt(s.id, prompt) }
                return try await answer(try await start(try await e.short(s.id), e), e)
            case "studio-prompt":
                let s = try await pick(args, e)
                guard s.state == .picture || s.state == .clips, let sites = studio.sites else { return bad("There is no text for this step. \(next(s).text)") }
                var r: [String: Any] = ["id": s.id, "website": studio.site?.name ?? "", "add_this_picture": addPicture(s, await e.folder(s.id))?.path ?? NSNull()]
                if s.state == .picture { r["picture"] = sites.picture(s) } else {
                    r["clips"] = s.clipsMissing.compactMap { n in sites.websiteClip(s, n).map { ["clip": n + 1, "text": $0] as [String: Any] } }
                    if studio.site?.allClipsFirst == true, s.clipsArrived == 0, s.redo == nil { r["all_clips_in_one_message"] = sites.websiteAllClips(s) }
                    if s.ownPrompt != nil { r["own_prompt"] = true }
                    if let help = studio.site?.agentHelp { r["help"] = help }
                }
                r["next_step"] = "Add the picture on the website, paste the text, make it, then studio-clips-add with the files."
                return ["ok": true, "result": r]
            case "studio-open-site":
                let s = try await pick(args, e)
                if !studio.pageShown || studio.short == nil { await studio.open_(s.id) }
                _ = try await e.siteOpened(s.id)
                guard let url = studio.siteAddress, StudioModel.browse(url) else { return bad("No website is set in Settings → Studio.") }
                await studio.refresh()
                return ["ok": true, "result": "The video website is open in the owner's browser. Next: studio-prompt for the text, studio-clips-add for the files."]
            case "studio-flow-check":
                let flow = StudioFlow.shared
                if let no = flowRefusal { return bad(no) }
                if flow.checking { return ["ok": true, "result": ["state": "checking", "now": flow.paused ? "waiting until nobody uses the Mac" : flow.line, "next_step": "studio-flow-check result=yes in a few seconds."]] }
                if args["result"] == "yes" {
                    if let p = flow.checkProblem { return bad(p) }
                    guard let r = flow.report else { return bad("There is no result yet. studio-flow-check starts a check.") }
                    return ["ok": true, "result": r]
                }
                guard !flow.busy else { return bad(StudioFlow.busyText) }
                var project: String?
                if let raw = args["project"] { guard let p = FlowAddress.project(raw) else { return bad("Give project=<address of a Flow project>.") }; project = p }
                let n = args["download"].map { Int($0) ?? -1 } ?? 0
                guard (0...4).contains(n) else { return bad("download= takes a number from 1 to 4.") }
                // Into the Short's own folder, beside its files: it isn't used for the Short by that.
                var folder: URL?
                if args["id"] != nil { folder = await e.folder(try await pick(args, e).id)?.appending(path: "from-flow", directoryHint: .isDirectory) }
                var picture: URL?
                if args["upload"] == "yes" {
                    let s = try await pick(args, e)
                    guard let p = Self.addPicture(s, await e.folder(s.id)) else { return bad("There is no presenter picture to try the upload with.") }
                    picture = p
                }
                flow.check(project: project, downloads: n, folder: folder, upload: picture)
                return ["ok": true, "result": ["state": "started", "note": "Safari comes to the front and the mouse may move; leave the Mac alone. Nothing is made and no credits are used.", "next_step": "studio-flow-check result=yes in about a minute."]]
            case "studio-clips-add":
                let s = try await pick(args, e)
                let files = try (args["files"] ?? "").split(separator: "|").map { try allowed(String($0)) }
                guard !files.isEmpty else { return bad("Give files=</full/path|/full/path>.") }
                return try await answer(try await e.add(files, to: s.id, clip: try clip(args["clip"], s)), e)
            case "studio-check":
                var s = try await pick(args, e)
                if let n = try clip(args["remove"], s) { s = try await e.removeClip(s.id, n) }
                if let swap = args["swap"]?.split(separator: ",").map(String.init), swap.count == 2, let a = try clip(swap[0], s), let b = try clip(swap[1], s) { s = try await e.swapClips(s.id, a, b) }
                if args["again"] == "yes" { s = try await e.anotherPicture(s.id) }
                if let seen = args["ok"] {
                    // Only what was really looked at counts: the names have to match what is there now.
                    let names = seen.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    s = s.state == .picture ? try await e.usePicture(s.id, names.first ?? "") : try await e.useClips(s.id, names)
                }
                return try await answer(s, e)
            case "studio-screen":
                let s = try await pick(args, e)
                if args["remove"] == "yes" { return try await answer(try await e.removeScreen(s.id), e) }
                let start = args["start"].map { Double($0) ?? -1 }, at = try clip(args["clip"], s), until = try clip(args["until"], s)
                guard let file = args["file"] else {
                    guard let now = s.screen, args["clip"] != nil || args["word"] != nil || args["until"] != nil || start != nil else { return bad("Give file=</full/path> of a screenshot or a recording, or remove=yes.") }
                    return try await answer(try await e.moveScreen(s.id, clip: at ?? now.clip, word: args["word"] ?? now.word ?? "", until: until ?? now.until, start: start), e)
                }
                return try await answer(try await e.setPicture(s.id, try allowed(file), clip: at, word: args["word"], until: until, start: start), e)
            case "studio-own":
                guard let file = args["file"], let app = args["app"], let title = args["title"], ["yes", "no"].contains(args["ai"] ?? "") else {
                    return bad("Give file=</full/path>, app=<name>, title=<title> and ai=<yes|no>: yes when it shows realistic people or scenes made or changed with AI.")
                }
                let s = try await e.own(app: app, title: title, file: try allowed(file), aiMade: args["ai"] == "yes")
                await studio.addIcon(s.id, e)
                return try await answer(try await e.useClips(s.id, s.clips.compactMap { $0?.picture }), e)
            case "studio-edit":
                var s = try await pick(args, e)
                if let w = args["words"] { return try await answer(try await e.setWords(s.id, w), e) }
                if let n = try clip(args["redo_clip"], s) { return try await answer(try await e.redoClip(s.id, n), e) }
                var at: Date?
                if let t = args["time"] {
                    guard let d = ISO8601DateFormatter().date(from: t) else { return bad("Give time as 2030-01-31T18:00:00Z.") }
                    at = d
                }
                guard args["title"] != nil || args["about"] != nil || at != nil else { return bad("Give title=, about=, time= or redo_clip=<number>.") }
                s = try await e.edit(s.id, title: args["title"], about: args["about"], publicAt: at)
                return try await answer(s, e)
            case "studio-finish":
                let s = try await pick(args, e)
                if s.state == .finishing { try await e.finishNow(s.id) } else { _ = try await e.carryOn(s.id) }
                return try await answer(try await e.short(s.id), e)
            case "studio-preview":
                let s = try await pick(args, e)
                guard s.checks != nil, let folder = await e.folder(s.id) else { return bad("There is no finished video yet. \(next(s).text)") }
                var r = try await card(s, e)
                r["video"] = folder.appending(path: StudioFolder.videoName).path
                r["cover"] = folder.appending(path: StudioFolder.coverName).path
                r["about"] = s.about
                r["ai_mark"] = s.own == true ? s.aiMade ?? true : true
                r["made_for_kids"] = StudioPrefs.kids.map { $0 as Any } ?? NSNull()
                return ["ok": true, "result": r]
            case "studio-save": return try await answer(try await e.save(try await pick(args, e).id), e)
            case "studio-stop":
                let id = try await pick(args, e).id
                guard let s = try await e.stop(id) else { return ["ok": true, "result": "Stopped. Its folder can't be found right now; the stop counts when it comes back."] }
                return try await answer(s, e)
            case "studio-verify":
                guard StudioPrefs.youTube else { return bad("Studio isn't connected to YouTube.") }
                let s = try await pick(args, e), there = try await e.onYouTube(s.id)
                var r: [String: Any] = ["id": s.id, "title": s.title, "video_id": there.videoID, "visibility": there.visibility,
                                        "matches_what_you_approved": there.differences.isEmpty, "differences": there.differences]
                if let at = there.publicTime { r["public_time"] = at.formatted(.iso8601) }
                return ["ok": true, "result": r]
            case "studio-results":
                if StudioPrefs.youTube { await e.refreshViews(); await e.refreshWatched(); await studio.readChannel() }
                if args["id"] != nil {
                    let s = try await pick(args, e)
                    guard let mine = await e.rows().first(where: { $0.id == s.id }), mine.state == .public else { return bad("This Short isn't public yet.") }
                    var r = row(mine)
                    guard StudioPrefs.youTube else { return ["ok": true, "result": r] }
                    do { r["where_viewers_stopped"] = try await e.whereTheyStopped(s.id)?.text ?? "YouTube has no numbers on this yet." } catch { r["where_viewers_stopped"] = StudioModel.plain(error) }
                    return ["ok": true, "result": r]
                }
                let rows = await e.rows(), made = rows.filter { $0.state == .public }
                let others: [[String: Any]] = (StudioPrefs.youTube ? await e.elsewhere() : []).prefix(100).map { s in
                    ["video_id": s.id, "title": s.title, "state": s.isPublic ? "public" : "scheduled", "public_time": s.publicAt?.formatted(.iso8601) ?? NSNull(), "views": s.views ?? NSNull()]
                }
                let found = StudioLearning.findings(rows).map(\.text)
                return ["ok": true, "result": ["made_here": made.prefix(50).map(row), "others_on_the_channel": others,
                                               "what_works": found.isEmpty ? ["\(StudioLearning.counted(rows).count) of \(StudioLearning.needed) Shorts with at least \(StudioLearning.leastViews) views so far, or nothing stands out yet."] : found] as [String: Any]]
            case "studio-cost":
                if StudioPrefs.withKey || studio.money.auto != nil {
                    await studio.readMoney()
                    let m = studio.money
                    func usd(_ v: MicroUSD) -> Double { Double(v) / 1_000_000 }
                    var r: [String: Any] = ["paid_with_key_usd": usd(m.spent), "monthly_limit_usd": usd(m.limit), "left_usd": usd(m.left), "make_shorts_by_itself": m.byItself,
                                            "note": "Counted at the highest price of each step. Only the owner can change the limit or the switch."]
                    if let s = StudioPrefs.service { let p = StudioPrices.of(s); r["service"] = s.name; r["price_picture_usd"] = usd(p.picture); r["price_clip_usd"] = usd(p.clip); r["price_short_usd"] = usd(StudioMoney.whole(s)); r["prices_from"] = StudioPrices.date }
                    if let why = m.stopped { r["nothing_can_be_paid_because"] = why }
                    if let a = m.auto { r["automatic_short"] = ["id": a.id, "title": a.title, "goes_on_without_a_click": !a.ended] as [String: Any] }
                    if let c = studio.creditLeft { r["free_credit_left_estimate_usd"] = usd(c) }
                    return ["ok": true, "result": r]
                }
                let site = StudioPrefs.site
                var r: [String: Any] = ["paid_with_key_usd": 0, "note": "Videos are made on a website with the owner's own account there; the app pays for nothing."]
                if let c = studio.sites?.credits(site: site) { r["credits_per_short"] = c; r["credits_per_clip"] = studio.site?.creditsPerClip ?? 0; r["prices_from"] = studio.site?.pricesFrom ?? "" }
                if let left = StudioPrefs.credits { r["credits_left_typed"] = left.left; r["credits_typed_on"] = left.day }
                if let reset = StudioPrefs.creditsReset { r["credits_reset_at"] = reset.ISO8601Format(); r["credits_reset_passed"] = reset <= .now }
                let accounts = StudioPrefs.accounts
                if accounts.count > 1 {
                    r["account"] = StudioPrefs.account.name
                    r["accounts"] = accounts.map { ["name": $0.name, "credits_left_typed": $0.left as Any? ?? NSNull(), "resets_at": $0.resets > 0 ? Date(timeIntervalSince1970: $0.resets).ISO8601Format() as Any : NSNull()] }
                }
                return ["ok": true, "result": r]
            case "studio-generate": return bad("Only the owner's click on the Studio page can start a paid step.")
            case "studio-publish": return bad("Only the owner's click on the Studio page can start an upload.")
            default: return bad("Unknown command. See `hm guide`.")
            }
        } catch { return bad(StudioModel.plain(error)) }
    }
    static var testModel: AppModel?

    /// Before a card waits for the owner: the Short must really be ready, and there is only ever one card for it.
    static func beforeWaiting(_ command: String, _ args: [String: String], waiting: [WaitingAction]) async -> (short: Short?, answer: [String: Any]?) {
        if command == "studio-generate", !StudioPrefs.withKey { return (nil, bad(noKey)) }
        do {
            let e = try await StudioModel.shared.ready(), s = try await pick(args, e)
            if let there = waiting.first(where: { AppModel.studioShort($0.job) == s.id }) {
                return (s, ["ok": true, "waiting": "Already waiting for the owner on the Studio page.", "waiting_id": there.id])
            }
            if command == "studio-generate" {
                if s.isMaking { return (s, bad("The service is making it already. studio-status shows when it is here.")) }
                let o = await e.paidOffers(s.id, onScreen: false)
                guard o.main != nil else { return (s, bad(o.problem ?? "Nothing has to be made at this step. \(next(s).text)")) }
                return (s, o.problem.map(bad))
            }
            guard s.state == .ready else { return (s, bad("This Short isn't ready to publish. \(next(s).text)")) }
            guard StudioPrefs.youTube else { return (s, bad("YouTube isn't connected in Settings → Studio. studio-save keeps the video.")) }
            if let p = await e.publishProblem(s.id) { return (s, bad(p)) }
            return (s, nil)
        } catch { return (nil, bad(StudioModel.plain(error))) }
    }

    /// The one case without a card: the app's own Short, where its next picture or clips may still be made without a click,
    /// and an agent the owner allowed to "Make paid videos". The protected record decides, not the command.
    static func carryOnByItself(_ args: [String: String], agent: String) async -> [String: Any]? {
        guard StudioPrefs.withKey, AgentPolicy.shared.allows(.paidVideos, agent: agent), let e = try? await StudioModel.shared.ready(), let s = try? await pick(args, e), await e.goOn(s.id) else { return nil }
        return ["ok": true, "result": "The app goes on with its own Short, inside the owner's monthly limit. studio-status shows how far it is."]
    }

    private static func bad(_ text: String) -> [String: Any] { ["ok": false, "error": text] }

    /// The Short with this id, or the only open one.
    private static func pick(_ args: [String: String], _ e: StudioEngine) async throws -> Short {
        if let id = args["id"] { return try await e.short(String(id.prefix(64))) }
        let open = await e.rows().filter { !$0.state.isOver }
        guard open.count == 1, let one = open.first else { throw StudioError("Give id=<Short id>; studio-status lists them.") }
        return try await e.short(one.id)
    }

    /// Clips are counted from 1, as on the page.
    private static func clip(_ raw: String?, _ s: Short) throws -> Int? {
        guard let raw else { return nil }
        guard let n = Int(raw), (1...max(1, s.lines.count)).contains(n) else { throw StudioError("Clip numbers go from 1 to \(s.lines.count).") }
        return n - 1
    }

    /// Nothing given: inner nil. Something unknown: outer nil.
    private static func kind(_ args: [String: String]) -> ShortKind?? {
        guard let raw = args["kind"] else { return .some(nil) }
        return ShortKind(rawValue: raw).map { .some($0) }
    }

    private static func words(_ args: [String: String], app: String, topic: String, look: String, kind: ShortKind, agent: String) async throws -> StudioScript? {
        if let raw = args["lines"] {
            guard let script = StudioScript(title: args["title"] ?? "", about: args["about"], look: look.isEmpty ? nil : look, lines: raw.split(separator: "|").map(String.init)) else {
                throw StudioError("Give exactly \(Short.clipCount) lines, one per clip: lines=<line 1|line 2|line 3|line 4>.")
            }
            return script
        }
        return try await StudioModel.write(app: app, topic: topic, look: look, kind: kind, mayPay: AgentPolicy.shared.allows(.paidVideos, agent: agent))
    }

    private static func start(_ s: Short, _ e: StudioEngine) async throws -> Short {
        s.state == .idea && !s.lines.isEmpty && !s.look.isEmpty ? try await e.make(s.id) : s
    }

    /// Agents hand in files only from Downloads, the Shorts folder or the owner's workspace; links are followed first.
    static func allowed(_ raw: String, workspace: URL? = Extras.current.workspace.url) throws -> URL {
        let url = URL(fileURLWithPath: (raw.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath).resolvingSymlinksInPath().standardizedFileURL
        let homes = [URL.downloadsDirectory, StudioPrefs.root, workspace].compactMap { $0?.resolvingSymlinksInPath().standardizedFileURL.path }
        guard homes.contains(where: { url.path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) else {
            throw StudioError("Files can only come from Downloads, the Shorts folder or the workspace folder.")
        }
        return url
    }

    static func addPicture(_ s: Short, _ folder: URL?) -> URL? {
        if s.state == .picture { return FileManager.default.fileExists(atPath: StudioPrefs.presenter.path) ? StudioPrefs.presenter : nil }
        return s.picture.flatMap { p in folder?.appending(path: p) }
    }

    private static func answer(_ s: Short, _ e: StudioEngine) async throws -> [String: Any] { ["ok": true, "result": try await card(s, e)] }

    private static func card(_ s: Short, _ e: StudioEngine) async throws -> [String: Any] {
        let turn = next(s), folder = await e.folder(s.id)
        var r: [String: Any] = ["id": s.id, "state": s.state.rawValue, "app": s.app, "topic": s.topic, "look": s.look, "title": s.title, "lines": s.lines.map(\.text), "turn": turn.who, "next_step": turn.text]
        if let p = s.picture { r["picture"] = ["name": p, "file": folder?.appending(path: p).path ?? ""] }
        if s.clipsArrived > 0 {
            r["clips"] = s.clips.enumerated().compactMap { n, c in
                c.map { ["clip": n + 1, "name": $0.picture, "picture": folder?.appending(path: $0.picture).path ?? "", "seconds": $0.seconds] as [String: Any] }
            }
        }
        if s.isMaking { r["being_made"] = (s.runs ?? []).map { $0.part < 0 ? "picture" : "clip \($0.part + 1)" } }
        if s.state == .clips { r["clips_missing"] = s.clipsMissing.map { $0 + 1 } }
        if !s.warnings.isEmpty { r["warnings"] = s.warnings }
        if let k = s.kind { r["kind"] = k }
        if let c = s.screen {
            var shown: [String: Any] = ["clip": c.clip + 1, "until": (c.until ?? c.clip) + 1, "recording": c.video != nil]
            shown["word"] = c.word; shown["start"] = c.start; shown["seconds"] = c.seconds
            r["app_screen"] = shown
        } else if s.kind == ShortKind.demo.rawValue { r["app_screen"] = "missing: give a recording with studio-screen" }
        if s.state == .idea || s.state == .picture {
            if let o = s.openings { r["first_lines_offered"] = o }
            let hints = StudioModel.shared.hints(s.lines.map(\.text), app: s.app, topic: s.topic, besides: s.id)
            if !hints.isEmpty { r["hints"] = hints }
        }
        if !s.refused.isEmpty { r["refused_files"] = s.refused }
        if let p = s.problem { r["problem"] = p.text }
        if let n = s.note { r["note"] = n }
        if let c = s.checks { r["word_check"] = c.words.map(\.rawValue); r["seconds"] = c.seconds }
        if let t = s.publicAt { r["public_time"] = ISO8601DateFormatter().string(from: t) }
        if s.state == .finishing {
            if let done = StudioModel.shared.progress[s.id] { r["progress_percent"] = Int(done * 100) }
            if let why = await e.waiting(s.id) { r["waiting_because"] = why }
        }
        return r
    }

    private static func row(_ r: ShortRow) -> [String: Any] {
        ["id": r.id, "title": r.title, "app": r.app, "state": r.missing ? "folder not found" : r.state.rawValue, "public_time": r.publicAt.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull(),
         "average_percent_watched": r.watched ?? NSNull(), "views": r.views ?? NSNull(), "views_read": r.viewsAt.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull()]
    }

    /// Whose turn it is, and what comes next.
    static func next(_ s: Short) -> (who: String, text: String) {
        if s.isMaking, s.state != .stopped { return ("app", "The service is making it; studio-status shows when it is here.") }
        if StudioPrefs.withKey, s.state == .picture || (s.state == .clips && !s.clipsMissing.isEmpty) || s.problem?.way == .payAgain {
            return ("owner", "studio-generate asks the owner to look and to start the next paid step on the Studio page.")
        }
        return switch s.state {
        case .idea: s.lines.isEmpty ? ("agent", "studio-look with lines=<line 1|line 2|line 3|line 4> and look=<place and outfit>.") : ("agent", "studio-look with look=<place and outfit>; then the picture is next.")
        case .picture: s.picture == nil ? ("agent or owner", "studio-prompt for the picture text, make it on the website, then studio-clips-add.")
            : ("agent or owner", "Look at the picture. Right: studio-check ok=<its name>. Wrong: studio-check again=yes.")
        case .clips: s.clipsMissing.isEmpty ? ("agent or owner", "Look at the clips. Right: studio-check ok=<their names in order, with commas>. Wrong: remove=<number> or swap=<a,b>.")
            : ("agent or owner", "studio-prompt for the missing clips, make them on the website, then studio-clips-add.")
        case .finishing: ("app", "The app is finishing the video; studio-status shows how far it is.")
        case .ready: ("owner", "studio-preview, then studio-publish (the owner decides on the Studio page) or studio-save.")
        case .approved, .uploading: ("app", "The app is uploading the video.")
        case .scheduled: ("nobody", "It is on YouTube and stays private until its time. The owner changes it on the Studio page or in YouTube Studio.")
        case .public: ("nobody", "It is public. studio-results shows the views and how much was watched.")
        case .saved: ("nobody", "The video is saved in its folder. studio-finish opens it again.")
        case .stopped: ("agent or owner", "Stopped. studio-finish carries on.")
        case .problem:
            switch s.problem?.way {
            case .lookOnYouTube: ("owner", "The owner has to look in YouTube Studio whether the video is there.")
            case .redoClip: ("agent or owner", "studio-edit redo_clip=\((s.problem?.clip ?? 0) + 1), or studio-finish to try again.")
            case .openSettings: ("owner", "The owner has to look at Settings → Studio.")
            default: ("agent or owner", "studio-finish to carry on.")
            }
        }
    }
}
