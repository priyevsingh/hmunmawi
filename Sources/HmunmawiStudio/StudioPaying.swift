import Foundation

/// What the engine needs for paid runs. Tests use stand-ins; the app gives its Keychain record, the two built-in services
/// and the owner's choices.
public struct StudioPaying: Sendable {
    public var ledger: StudioLedger
    public var service: @Sendable (StudioServiceID) -> any StudioService
    public var key: @Sendable (StudioServiceID) async -> String?
    /// The service the owner picked, or nil while the website is used.
    public var chosen: @Sendable () -> StudioServiceID?
    /// The text for the picture (-1) or a clip.
    public var text: @Sendable (Short, Int) -> String?
    public var presenter: @Sendable () -> URL

    public init(ledger: StudioLedger, service: @escaping @Sendable (StudioServiceID) -> any StudioService, key: @escaping @Sendable (StudioServiceID) async -> String?,
                chosen: @escaping @Sendable () -> StudioServiceID?, text: @escaping @Sendable (Short, Int) -> String?, presenter: @escaping @Sendable () -> URL) {
        self.ledger = ledger; self.service = service; self.key = key; self.chosen = chosen; self.text = text; self.presenter = presenter
    }
}

/// One paid button as it is on screen. Its click counts once, only in this run of the app, and only for exactly this.
public struct PaidOffer: Sendable, Equatable, Identifiable {
    struct Agreed: Sendable, Equatable {
        struct Part: Sendable, Equatable { var part: Int, text: String, model: String, price: MicroUSD }
        var short: String, service: StudioServiceID, lines: [Short.Line], parts: [Part]
        /// The picture it starts from, by its bytes.
        var picture: String

        /// The same kind of step, but not what was looked at: other words, another picture, or more clips to pay for.
        func differs(from seen: Agreed) -> Bool {
            let known = Dictionary(seen.parts.map { ($0.part, $0.text) }, uniquingKeysWith: { a, _ in a })
            if lines != seen.lines || parts.contains(where: { p in known[p.part].map { $0 != p.text } ?? false }) { return true }
            let clips = parts.first?.part != PaidRun.picture
            guard clips == (seen.parts.first?.part != PaidRun.picture) else { return false }
            return parts.contains { known[$0.part] == nil } || (clips && picture != seen.picture)
        }
    }
    public let id: UUID
    let agreed: Agreed
    public var short: String { agreed.short }
    public var service: StudioServiceID { agreed.service }
    public var count: Int { agreed.parts.count }
    /// What the presenter says in the parts this pays for, by clip number; for a picture the words of the whole Short.
    public var words: [String] {
        let clips = agreed.parts.map(\.part).filter { $0 != PaidRun.picture }
        return agreed.lines.indices.filter { clips.isEmpty || clips.contains($0) }.map { "\($0 + 1). \(agreed.lines[$0].text)" }
    }
    /// The most this can cost.
    public var price: MicroUSD { agreed.parts.reduce(0) { $0 + $1.price } }
    var parts: [Int] { agreed.parts.map(\.part) }
}

extension Short {
    /// The step it is at, also while it shows a problem with a paid run.
    var paidStep: ShortState { state == .problem && problem?.way == .payAgain ? resume ?? .idea : state }

    /// What the main paid button would make right now: the picture, or the clips that are missing.
    var paidParts: [Int] {
        switch paidStep {
        case .picture: picture == nil ? [PaidRun.picture] : Array(lines.indices)
        case .clips: clipsMissing
        default: []
        }
    }
}

/// The paid buttons of one Short right now.
public struct PaidOffers: Sendable, Equatable {
    /// The picture, or the clips that are missing.
    public var main: PaidOffer?
    /// Another picture instead of the one on screen.
    public var another: PaidOffer?
    /// Why nothing can be paid, in plain words.
    public var problem: String?
    /// Something differs from what the owner last saw here: a new look (`looked`) comes before any paid click.
    public var changed = false
    public init() {}

    /// Only what belongs to the step this Short is at now. A price of the step before never stands on the button of the next.
    public func fitting(_ s: Short) -> PaidOffers {
        guard let main else { return self }
        guard main.short == s.id, main.parts == s.paidParts else { return PaidOffers() }
        return self
    }
}

extension StudioEngine {
    // MARK: The owner's click

    private func agreed(_ s: Short, _ folder: URL, _ parts: [Int], _ p: StudioPaying) throws -> PaidOffer.Agreed {
        guard let service = p.chosen() else { throw StudioError("Videos are made on a website right now.") }
        guard s.lines.count == Short.clipCount else { throw StudioError("A Short made with your key needs exactly \(Short.clipCount) lines.") }
        let prices = StudioPrices.of(service), start = try startPicture(s, folder, parts, p)
        let all = try parts.map { part -> PaidOffer.Agreed.Part in
            guard let text = p.text(s, part), !text.isEmpty else { throw StudioError("The text for this step is missing.") }
            return .init(part: part, text: text, model: prices.model(part), price: prices.price(part))
        }
        return .init(short: s.id, service: service, lines: s.lines, parts: all, picture: try StudioRules.hash(start))
    }

    private func startPicture(_ s: Short, _ folder: URL, _ parts: [Int], _ p: StudioPaying) throws -> URL {
        if parts == [PaidRun.picture] {
            guard FileManager.default.fileExists(atPath: p.presenter().path) else { throw StudioError("Choose the picture of your presenter in Studio settings first.") }
            return p.presenter()
        }
        guard let name = s.picture else { throw StudioError("The picture comes first.") }
        return try StudioFolder(folder).file(name, maxBytes: 50_000_000)
    }

    /// What the main paid button would stand for right now, or nil.
    private func current(_ id: String) -> PaidOffer.Agreed? {
        guard let p = tools.paying, let (s, folder) = try? load(id), !s.isMaking, case let parts = s.paidParts, !parts.isEmpty else { return nil }
        return try? agreed(s, folder, parts, p)
    }

    /// A change by the owner's own button on the page: what they chose themselves needs no second look. A change by
    /// someone else that wasn't looked at yet stays one.
    public func byOwner(_ id: String, _ step: @Sendable (isolated StudioEngine) throws -> Short) throws -> Short {
        let clean = current(id).map { now in !(paidSeen[id].map { now.differs(from: $0) } ?? false) } ?? true
        let s = try step(self)
        if clean { paidSeen[id] = current(id) ?? paidSeen[id] }
        return s
    }

    /// "I looked at it again": counts for exactly the button that was on screen.
    public func looked(_ click: UUID) throws {
        guard let o = offers[click], current(o.short) == o.agreed else { throw StudioError(Self.changedText) }
        paidSeen[o.short] = o.agreed; paidChanged.remove(o.short)
    }

    /// Fixes what the paid buttons stand for. `onScreen`: the page shows them, so they count as looked at.
    public func paidOffers(_ id: String, onScreen: Bool = true) async -> PaidOffers {
        guard let p = tools.paying, p.chosen() != nil else { return PaidOffers() }
        var made = PaidOffers()
        do {
            let state = await p.ledger.state()
            let (s, folder) = try load(id)
            let parts = s.paidParts
            guard !s.isMaking, making[id] == nil, !parts.isEmpty else { offers = offers.filter { $0.value.short != id }; return made }
            if let why = state.stopped { made.problem = why }
            func fix(_ parts: [Int]) throws -> PaidOffer {
                let a = try agreed(s, folder, parts, p)
                if let same = offers.values.first(where: { $0.agreed == a }) { return same }
                return PaidOffer(id: UUID(), agreed: a)
            }
            let main = try fix(parts), another = s.paidStep == .picture && s.picture != nil ? try fix([PaidRun.picture]) : nil
            if made.problem == nil, main.price > state.left {
                made.problem = "Your monthly limit of \(state.limit.dollars) doesn't allow this: \(state.left.droppedDollars) is left and it can cost up to \(main.price.dollars)."
            }
            offers = offers.filter { $0.value.short != id }
            for o in [main, another].compactMap({ $0 }) where state.stopped == nil && o.price <= state.left { offers[o.id] = o }
            made.main = main; made.another = another.flatMap { offers[$0.id] }
            offers[main.id] = main   // also over the limit it can be looked at; the record refuses to pay it
            made.changed = paidSeen[id].map { main.agreed.differs(from: $0) } ?? false
            if made.changed { paidChanged.insert(id) } else { paidChanged.remove(id); if onScreen { paidSeen[id] = main.agreed } }
        } catch { made.problem = Self.plain(error) }
        return made
    }

    /// The owner's click on a paid button. Only the page calls it; no command, card or file can.
    public func pay(_ click: UUID) async throws -> Short {
        guard let o = offers[click], let p = tools.paying, !paidChanged.contains(o.short) else { throw StudioError(Self.changedText) }
        offers = offers.filter { $0.value.short != o.short }   // the button beside it was for the same moment
        let (s, folder) = try load(o.short)
        let another = o.parts == [PaidRun.picture] && s.paidStep == .picture
        guard !s.isMaking, another || o.parts == s.paidParts, try agreed(s, folder, o.parts, p) == o.agreed else { throw StudioError(Self.changedText) }
        paidSeen[o.short] = o.agreed
        return try await begin(o.agreed, free: false)
    }

    /// Reserves everything at once, notes it, and starts the calls one after another.
    private func begin(_ a: PaidOffer.Agreed, free: Bool) async throws -> Short {
        guard let p = tools.paying, opened else { throw StudioError("Studio is off.") }
        let id = a.short
        guard making[id] == nil else { throw StudioError("This is being made already.") }
        try enoughSpace(load(id).folder)
        guard let key = await p.key(a.service), !key.isEmpty else { throw StudioError("There is no key for \(a.service.name) yet. Add it in Studio settings.") }
        let runs = try await p.ledger.reserve(a.parts.map { PaidRun(short: id, part: $0.part, service: a.service, price: $0.price) }, free: free)
        let start = paidFolder.appending(path: "start-\(runs[0].key).jpg")
        do {
            guard opened, making[id] == nil else { throw StudioError(Self.changedText) }
            let (before, folder) = try load(id), from = try startPicture(before, folder, a.parts.map(\.part), p)
            try makePaidFolder()
            do { try FileManager.default.copyItem(at: from, to: start) } catch { throw StudioError("The picture can't be copied. Is the disk full?") }
            guard try StudioRules.hash(start) == a.picture else { throw StudioError(Self.changedText) }
            let s = try change(id) { s in
                guard !s.isMaking, try agreed(s, folder, a.parts.map(\.part), p) == a else { throw StudioError(Self.changedText) }
                s.state = a.parts.map(\.part) == [PaidRun.picture] ? .picture : .clips
                s.runs = runs; s.paid = true; s.lost = nil; s.problem = nil; s.resume = nil; s.refused = []; s.openedSite = nil; s.note = nil
            }
            uncollected.formUnion(runs.map(\.key)); tellCollecting()
            if making.isEmpty { tell.yield(.paying(true)) }
            making[id] = Task {
                await self.makeAll(a, runs, start, key, p, free: free)
                try? FileManager.default.removeItem(at: start)
                self.making[id] = nil
                if self.making.isEmpty { self.tell.yield(.paying(false)) }
                await self.settleRuns(id)
            }
            return s
        } catch {
            try? FileManager.default.removeItem(at: start)
            for r in runs { await p.ledger.release(r.key) }
            throw error
        }
    }

    /// One call at a time. Whatever isn't clearly on its way ends the row: the rest is not started and not counted.
    private func makeAll(_ a: PaidOffer.Agreed, _ runs: [PaidRun], _ start: URL, _ key: String, _ p: StudioPaying, free: Bool) async {
        let id = a.short, service = p.service(a.service)
        /// Still wanted: not stopped, Studio on, folder there.
        func wantedStill() -> Bool { opened && (try? load(id).short).map { $0.state == .picture || $0.state == .clips } == true }
        for (n, run) in runs.enumerated() {
            var why: String?
            if wantedStill() {
                do {
                    try await p.ledger.start(run.key, free: free)   // the switch and the limit may have changed since the first call
                    guard wantedStill() else { throw CancellationError() }
                    _ = try change(id) { s in
                        guard let i = s.runs?.firstIndex(where: { $0.key == run.key }) else { throw StudioError(Self.changedText) }
                        s.runs?[i].started = tools.now()
                    }
                    switch await service.make(.init(part: run.part, text: a.parts[n].text, picture: start, price: run.price), key: key) {
                    case .open(let number):
                        var open = run; open.started = tools.now(); open.id = number
                        await p.ledger.got(run.key, id: number)
                        _ = try? change(id) { s in if let i = s.runs?.firstIndex(where: { $0.key == run.key }) { s.runs?[i].id = number } }
                        gather(open)
                        continue
                    case .refused(let text): why = text; await p.ledger.release(run.key)
                    case .maybe(let text):
                        why = text + " Its cost stays counted. Trying again is paid again."
                        await p.ledger.close(run.key)
                    }
                } catch { why = error is CancellationError ? nil : Self.plain(error); await p.ledger.release(run.key) }
            }
            await p.ledger.endFree(id)
            let rest = runs[n...].map(\.key)
            for k in rest { await p.ledger.release(k) }
            uncollected.subtract(rest); tellCollecting()
            _ = try? change(id) { s in s.runs?.removeAll { rest.contains($0.key) }; if let why { s.lost = why } }
            return
        }
    }

    // MARK: Results

    var paidFolder: URL { tools.privateFolder.appending(path: "Paid", directoryHint: .isDirectory) }
    private func makePaidFolder() throws {
        do { try FileManager.default.createDirectory(at: paidFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw StudioError("The app's own folder can't be written to.") }
    }
    private func paidFile(_ r: PaidRun) -> URL { paidFolder.appending(path: r.key + (r.part == PaidRun.picture ? ".jpg" : ".mp4")) }
    private func tellCollecting() { tell.yield(.collecting(!uncollected.isEmpty)) }

    /// True when a result for this Short waits in the app's own folder or at the service.
    func uncollectedOrWaiting(_ id: String) -> Bool { tools.paying != nil && (table[id]?.runs ?? 0) > 0 }

    private func gather(_ r: PaidRun) {
        guard gathering[r.key] == nil, r.isSane else { return }
        gathering[r.key] = Task { await self.fetch(r); self.gathering[r.key] = nil; await self.settleRuns(r.short) }
    }

    /// Asks with growing pauses until the result is here. It is saved in the app's own folder first, whatever happened to
    /// the Short's folder, then handed over.
    private func fetch(_ r: PaidRun) async {
        guard let p = tools.paying else { return }
        let file = paidFile(r), partial = file.appendingPathExtension("partial"), service = p.service(r.service), fm = FileManager.default
        var wait = 5, turns = 0
        while !fm.fileExists(atPath: file.path) {
            turns += 1
            guard let number = r.id, turns <= 400 else { return }   // asked again at the next start, or after Stop and Carry on
            var answer = StudioCollected.later("There is no key for \(r.service.name) any more. Add it in Studio settings; the result is collected then.")
            if (try? makePaidFolder()) == nil { answer = .later("There isn't enough free space to save the result. It is collected once there is.") }
            else if let key = await p.key(r.service), !key.isEmpty { answer = await service.collect(number, part: r.part, key: key, to: partial) }
            switch answer {
            case .done(let cost):
                guard rename(partial.path, file.path) == 0 else { wait = 60; break }
                await p.ledger.close(r.key, reported: cost)
                say(r, nil)
            case .failed(let text):
                try? fm.removeItem(at: partial)
                await lose(r, text + " Its cost stays counted. Trying again is paid again.")
                return
            case .working: wait = min(wait + 2, 20); say(r, nil)
            case .later(let text): wait = min(wait * 2, 600); say(r, text)
            }
            if !fm.fileExists(atPath: file.path) { guard (try? await tools.pause(.seconds(wait))) != nil else { return } }
        }
        await p.ledger.close(r.key)   // also when the app quit right after saving the file
        uncollected.remove(r.key); tellCollecting()
        await deliver(r, file)
    }

    private func say(_ r: PaidRun, _ text: String?) { _ = try? change(r.short) { if $0.runs?.contains(where: { $0.key == r.key }) == true { $0.note = text } } }

    /// Into the Short's folder, checked by the helper like any other file. Waits while the folder is away or Studio is off.
    private func deliver(_ r: PaidRun, _ file: URL) async {
        var wait = 15
        for _ in 0..<60 {
            guard opened else { return }   // handed over at the next start
            if let (s, folder) = try? load(r.short) {
                guard s.runs?.contains(where: { $0.key == r.key }) == true else { try? FileManager.default.removeItem(at: file); return }
                if let raw = try? bring(file, into: folder) {
                    let name = (r.part == PaidRun.picture ? "picture-" : "clip-") + UUID().uuidString.prefix(8).lowercased()
                    let answer = try? await checked(.init(items: [.init(file: raw, kind: r.part == PaidRun.picture ? .picture : .clip, name: name)]), folder).first
                    if let answer {
                        guard answer.problem == nil, let picture = answer.picture else {
                            drop([raw, answer.picture], folder); try? FileManager.default.removeItem(at: file)
                            return await lose(r, "The service's file isn't a normal \(r.part == PaidRun.picture ? "picture" : "video"). Its cost stays counted. Trying again is paid again.")
                        }
                        var old: [String?] = []
                        let saved = try? change(r.short) { s in
                            guard let i = s.runs?.firstIndex(where: { $0.key == r.key }) else { throw StudioError(Self.changedText) }
                            s.runs?.remove(at: i); s.note = nil
                            if r.part == PaidRun.picture { old = [s.picture]; s.picture = picture } else {
                                while s.clips.count < s.lines.count { s.clips.append(nil) }
                                guard s.clips.indices.contains(r.part) else { throw StudioError(Self.changedText) }
                                old = [s.clips[r.part]?.file, s.clips[r.part]?.picture]
                                if s.redo == r.part { old += [s.kept?.file, s.kept?.picture]; s.kept = nil }
                                s.clips[r.part] = .init(file: raw, picture: picture, seconds: answer.seconds ?? 0, hasSound: answer.hasSound ?? false)
                            }
                        }
                        if saved != nil {
                            drop(old + (r.part == PaidRun.picture ? [raw] : []), folder)
                            try? FileManager.default.removeItem(at: file)
                            return
                        }
                        drop([picture], folder)
                    }
                    drop([raw], folder)
                }
            }
            guard (try? await tools.pause(.seconds(wait))) != nil else { return }
            wait = min(wait * 2, 600)
        }
    }

    /// A run that brought nothing. Its cost stays counted.
    private func lose(_ r: PaidRun, _ text: String) async {
        await tools.paying?.ledger.endFree(r.short)
        await tools.paying?.ledger.close(r.key)
        uncollected.remove(r.key); tellCollecting()
        _ = try? change(r.short) { s in s.runs?.removeAll { $0.key == r.key }; s.lost = text; s.note = nil }
    }

    /// Once nothing is on its way any more: finish, show the picture, or say what is missing.
    private func settleRuns(_ id: String) async {
        guard opened, making[id] == nil, let s = try? load(id).short, !s.isMaking else { return }
        if let lost = s.lost {
            if s.state == .clips || (s.state == .picture && s.picture == nil) { return fail(id, lost, .payAgain, back: s.state) { $0.lost = nil } }
            if s.state == .picture { _ = try? change(id) { $0.refused = [lost]; $0.lost = nil }; return }
            return
        }
        if s.state == .clips, s.paid == true, s.clipsMissing.isEmpty, !s.clips.isEmpty {
            let now = try? change(id) { $0.state = .finishing; $0.redo = nil; $0.refused = [] }
            if now?.state == .finishing { finish(id) }
        } else if s.state == .picture, s.picture != nil {
            if await !goOn(id) { tell.yield(.look(id)) }
        }
    }

    // MARK: After a start

    /// Runs that were open when the app quit: with the service's number they are collected, without one they may have
    /// happened, and those never started are let go and need a new click.
    func recover(only: String? = nil) async {
        guard let p = tools.paying else { return }
        var all = Dictionary((await p.ledger.openRuns()).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var ids = Set(all.values.map(\.short)).union(table.values.filter { ($0.runs ?? 0) > 0 }.map(\.id))
        if let only { ids = [only] }
        for id in ids {
            guard let s = try? load(id).short else { continue }
            for r in s.runs ?? [] {
                if all[r.key] == nil { all[r.key] = r } else if all[r.key]?.id == nil, let number = r.id { all[r.key]?.id = number; await p.ledger.got(r.key, id: number) }
            }
        }
        if only == nil, let auto = await p.ledger.state().auto, !auto.ended {
            // Quit between its first and last paid run: from now on every run of it needs a click.
            let started = await p.ledger.started(auto.id), lines = (try? load(auto.id).short.lines.count) ?? Short.clipCount
            if !started.isEmpty, !([PaidRun.picture] + Array(0..<lines)).allSatisfy(started.contains) { await p.ledger.endFree(auto.id) }
        }
        for r in all.values where (only == nil || r.short == only) && making[r.short] == nil && gathering[r.key] == nil && r.isSane {
            let here = FileManager.default.fileExists(atPath: paidFile(r).path)
            if r.id != nil || here {   // a saved result is handed over, also when the service's number was never written down
                if !here { uncollected.insert(r.key) }
                _ = try? change(r.short) { s in
                    if let i = s.runs?.firstIndex(where: { $0.key == r.key }) { s.runs?[i].id = r.id } else if !s.state.isOver || s.state == .stopped { s.runs = (s.runs ?? []) + [r] }
                }
                gather(r)
            } else if r.started != nil {
                await lose(r, StudioWork.maybeText + " Its cost stays counted. Trying again is paid again.")
                await settleRuns(r.short)
            } else {
                await p.ledger.endFree(r.short); await p.ledger.release(r.key)
                _ = try? change(r.short) { $0.runs?.removeAll { $0.key == r.key } }
            }
        }
        tellCollecting()
        if only == nil { for id in ids { await settleRuns(id) } }
    }

    // MARK: Make Shorts by itself

    /// Whether the app may start a Short today, and a posting time in the next 7 days still has none.
    public func mayStartByItself() async -> Bool {
        guard opened, let p = tools.paying, p.chosen() != nil, let plan = tools.settings().plan, await p.ledger.mayPick() else { return false }
        let taken = table.values.filter { [.ready, .approved, .uploading, .scheduled, .public].contains($0.state) }.compactMap(\.publicAt)
        guard let free = plan.next(after: tools.now(), taken: taken) else { return false }
        return free <= tools.now().addingTimeInterval(7 * 86_400)
    }

    /// The app's own pick for today. Only the app calls it, never an agent.
    public func pickByItself(app: String, topic: String, look: String, kind: ShortKind? = nil) async throws -> Short {
        guard let p = tools.paying, await mayStartByItself() else { throw StudioError("No Short can be started by itself now.") }
        let s = try new(app: app, topic: topic, look: look, kind: kind, script: nil)
        do { try await p.ledger.pick(s.id, title: s.topic) } catch { _ = try? await stop(s.id); throw error }
        return s
    }

    /// Carries the automatic Short on without a click, where that is allowed: the first run of each picture and clip, inside
    /// the limit. True when something was started.
    @discardableResult
    public func goOn(_ id: String) async -> Bool {
        guard let p = tools.paying, opened, making[id] == nil, let (s, folder) = try? load(id), !s.isMaking, s.warnings.isEmpty, s.redo == nil, s.state == .picture || s.state == .clips else { return false }
        let parts = s.paidParts
        guard !parts.isEmpty, await p.ledger.freeParts(id, of: parts) == parts else { return false }
        do { _ = try await begin(try agreed(s, folder, parts, p), free: true); return true } catch {
            await p.ledger.endFree(id)
            _ = try? change(id) { $0.refused = [Self.plain(error)] }
            tell.yield(.stuck(id))
            return false
        }
    }
}
