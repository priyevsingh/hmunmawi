import CryptoKit
import Foundation
import Testing
@testable import HmunmawiStudio

/// A video service in memory. Nothing is ever sent.
final class FakeService: StudioService, @unchecked Sendable {
    struct State: Sendable {
        var made: [StudioOrder] = [], asked: [String] = [], answers: [StudioStarted] = [], results: [Int: [StudioCollected]] = [:]
        /// Calls wait here; results too.
        var holdMake = false, holdResults = false, bytes: [Int: String] = [:], cost: MicroUSD?
        var during: (@Sendable () -> Void)?
    }
    let s = Box(State()), key = Box<String?>("key")
    var count: Int { s.now.made.count }
    var parts: [Int] { s.now.made.map(\.part) }
    func check(key: String) async -> String? { nil }
    func make(_ order: StudioOrder, key: String) async -> StudioStarted {
        let n = s.change { $0.made.append(order); return $0.made.count }
        s.now.during?()
        while s.now.holdMake { try? await Task.sleep(for: .milliseconds(1)) }
        return s.change { $0.answers.isEmpty ? .open("job\(n)p\(order.part + 1)") : $0.answers.removeFirst() }
    }
    func collect(_ id: String, part: Int, key: String, to file: URL) async -> StudioCollected {
        s.change { $0.asked.append(id) }
        while s.now.holdResults { try? await Task.sleep(for: .milliseconds(1)) }
        let r = s.change { st -> StudioCollected in
            guard var all = st.results[part], !all.isEmpty else { return .done(st.cost) }
            let f = all.removeFirst(); st.results[part] = all; return f
        }
        if case .done = r { try? Data((s.now.bytes[part] ?? (part < 0 ? "pic" : "clip \(part)")).utf8).write(to: file) }
        return r
    }
}

private extension StudioEngine {
    /// No call and no fetching.
    var idle: Bool { making.isEmpty && gathering.isEmpty }
    var rests: Bool { idle && uncollected.isEmpty }
    func sent(_ id: String) -> Int { ((try? short(id).runs) ?? nil ?? []).count { $0.id != nil } }
}
private extension Studio {
    var ledger: StudioLedger { get async { await engine.tools.paying!.ledger } }
    func setUp(limit: MicroUSD = 10_000_000, byItself: Bool = false) async throws {
        let l = await ledger; try await l.confirm(limit: limit, spent: 0)
        if byItself { try await l.setByItself(true) }
        try await engine.open()
    }
    func until(_ what: String = "", line: Int = #line, _ done: () async throws -> Bool) async throws {
        for _ in 0..<2_000 { if try await done() { return }; try await Task.sleep(for: .milliseconds(2)) }
        Issue.record("never: \(what), line \(line)")
    }
    func still(_ id: String, _ e: StudioEngine? = nil, line: Int = #line) async throws { try await until("nothing on its way", line: line) { let e = e ?? engine; let busy = try await e.short(id).isMaking, idle = await e.idle; return !busy && idle } }
    func atPicture() async throws -> String { let id = try await idea(); _ = try await engine.make(id); return id }
    /// The picture was paid for and is on screen.
    func pictured() async throws -> String {
        let id = try await atPicture()
        _ = try await engine.pay(#require(await engine.paidOffers(id).main).id)
        try await still(id); #expect(try await engine.short(id).picture != nil); return id
    }
    func spent() async -> MicroUSD { await ledger.state().spent }
}

@Suite struct StudioPayingTests {
    @Test func twoClicksMakeAShort() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.atPicture()
        let first = await s.engine.paidOffers(id)
        #expect(first.main?.price == 80_000 && first.another == nil && first.problem == nil && s.service.count == 0)
        _ = try await s.engine.pay(#require(first.main).id); try await s.still(id)
        let second = await s.engine.paidOffers(id)
        #expect(second.main?.price == 2_400_000 && second.main?.count == 4 && second.another?.price == 80_000)
        _ = try await s.engine.pay(#require(second.main).id)
        try await s.reach(id, .ready)                                       // straight on, without "Use these clips"
        #expect(s.service.parts == [-1, 0, 1, 2, 3])
        #expect(s.service.s.now.made[0].text == "Say A park" && s.service.s.now.made[2].text == "Say b")
        #expect(await s.spent() == 2_480_000)
        #expect(await s.ledger.openRuns().isEmpty)
        let paid = await s.engine.paidFolder
        #expect(try FileManager.default.contentsOfDirectory(atPath: paid.path).isEmpty)
        // One clip again is one new click with its own price.
        _ = try await s.engine.redoClip(id, 2)
        let again = try #require(await s.engine.paidOffers(id).main)
        #expect(again.count == 1 && again.price == 600_000)
        _ = try await s.engine.pay(again.id); try await s.reach(id, .ready)
        #expect(s.service.parts.last == 2 && s.service.count == 6)
    }

    /// The page shows a Short as soon as it changes and asks for its prices after that: in between, no price of another step.
    @Test func aPriceStandsOnlyOnTheButtonOfItsOwnStep() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.atPicture()
        let picture = await s.engine.paidOffers(id)
        #expect(picture.fitting(try await s.engine.short(id)).main?.price == 80_000)
        _ = try await s.engine.pay(#require(picture.main).id); try await s.still(id)
        #expect(picture.fitting(try await s.engine.short(id)) == PaidOffers())
        let clips = await s.engine.paidOffers(id)
        _ = try await s.engine.pay(#require(clips.main).id); try await s.reach(id, .ready)
        _ = try await s.engine.redoClip(id, 2)
        let again = try await s.engine.short(id)
        for old in [picture, clips] { #expect(old.fitting(again) == PaidOffers()) }
        let now = await s.engine.paidOffers(id).fitting(again)
        #expect(now.main?.price == 600_000 && now.main?.words == ["3. c"])
    }

    @Test func aClickWorksOnceAndOnlyForWhatWasShown() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        func refused(_ what: String, _ edit: () async throws -> Void) async throws {
            let o = try #require(await s.engine.paidOffers(id).main, "\(what)")
            try await edit()
            await #expect(throws: StudioError(StudioEngine.changedText), "\(what)") { _ = try await s.engine.pay(o.id) }
            // The fresh button under the same words waits for a new look. Another service is the owner's own choice.
            let now = await s.engine.paidOffers(id), click = try #require(now.main).id
            #expect(now.changed == (what != "service"), "\(what)")
            if now.changed {
                for o in [now.main, now.another].compactMap({ $0 }) { await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.pay(o.id) } }
                #expect(await s.engine.paidOffers(id).changed)             // looking at the list again isn't a look
                try await s.engine.looked(click)
                #expect(await !s.engine.paidOffers(id).changed)
            }
        }
        try await refused("words") { _ = try await s.engine.setScript(id, StudioScript(title: "", lines: ["x", "b", "c", "d"])!) }
        try await refused("text") { s.prompt.change { $0 = "Shout" } }
        try await refused("service") { s.chosen.change { $0 = .fal } }
        try await refused("picture") {
            let f = try #require(await s.engine.folder(id)), p = try #require(try await s.engine.short(id).picture)
            try Data("another person".utf8).write(to: f.appending(path: p))
        }
        #expect(s.service.count == 1)
        await #expect(throws: StudioError(StudioEngine.changedText)) { _ = try await s.engine.pay(UUID()) }
        // Twice at once: one wins.
        let o = try #require(await s.engine.paidOffers(id).main), e = s.engine
        s.service.s.change { $0.holdMake = true }
        async let a = try? e.pay(o.id); async let b = try? e.pay(o.id)
        let won = await [a, b].compactMap { $0 }.count
        #expect(won == 1)
        #expect(await s.engine.paidOffers(id).main == nil)
        s.service.s.change { $0.holdMake = false }
        try await s.reach(id, .ready)
        #expect(s.service.count == 5)
    }

    @Test func theOwnersOwnChangesNeedNoSecondLook() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured(), other = StudioScript(title: "", lines: ["one", "two", "three", "four"])!
        #expect(await s.engine.paidOffers(id).main?.words.first == "1. One two three four five six")
        _ = try await s.engine.byOwner(id) { try $0.setScript(id, other) }
        let mine = await s.engine.paidOffers(id)
        #expect(!mine.changed && mine.main?.words == ["1. one", "2. two", "3. three", "4. four"])
        // Hidden behind an own change, someone else's still needs a look.
        _ = try await s.engine.setScript(id, Studio.script)
        _ = try await s.engine.byOwner(id) { try $0.setScript(id, StudioScript(title: "", lines: ["1", "2", "3", "4"])!) }
        let now = await s.engine.paidOffers(id)
        #expect(now.changed)
        // A look counts only for what was on screen.
        _ = try await s.engine.setScript(id, other)
        await #expect(throws: StudioError(StudioEngine.changedText)) { try await s.engine.looked(#require(now.main).id) }
        // A command asking for the price is no look.
        let hidden = try await s.atPicture()
        _ = await s.engine.paidOffers(hidden, onScreen: false)
        _ = try await s.engine.setScript(hidden, other)
        #expect(await !s.engine.paidOffers(hidden).changed)
    }

    @Test func anOlderShortWithMoreLinesCantBePaid() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.atPicture()
        _ = try await s.engine.change(id) { $0.lines.append(.init(text: "five")); $0.clips.append(nil) }
        let o = await s.engine.paidOffers(id)
        #expect(o.main == nil && o.problem?.contains("exactly 4") == true)
    }

    @Test func theOldPaidClipStaysUntilTheNewOneIsHere() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id); try await s.reach(id, .ready)
        let old = try #require(try await s.engine.short(id).clips[2]), folder = try #require(await s.engine.folder(id))
        func there() -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: old.file).path) }
        // The paid try fails: the old one can still be kept, for nothing.
        _ = try await s.engine.byOwner(id) { try $0.redoClip(id, 2) }
        s.service.s.change { $0.results = [2: [.failed("No.")]] }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id); try await s.reach(id, .problem)
        #expect(there())
        let n = s.service.count
        _ = try await s.engine.keepOld(id); try await s.reach(id, .ready)
        #expect(try await s.engine.short(id).clips[2] == old && there() && s.service.count == n)
        // It works: the old one goes.
        _ = try await s.engine.byOwner(id) { try $0.redoClip(id, 2) }
        #expect(there())
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id); try await s.reach(id, .ready)
        let now = try await s.engine.short(id)
        #expect(now.clips[2] != old && now.kept == nil && !there())
    }

    @Test func switchingOffOrALowerLimitStopsQueuedClips() async throws {
        for how in ["switch", "limit"] {
            let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
            let id = try await auto(s)
            let box = s.service.s
            box.change { $0.during = { box.change { if $0.made.count == 2 { $0.holdMake = true } } } }   // the first clip waits
            #expect(await s.engine.goOn(id))
            try await s.until("first clip") { box.now.made.count == 2 && box.now.holdMake }
            if how == "switch" { try await s.ledger.setByItself(false) } else { try await s.ledger.setLimit(100_000) }
            box.change { $0.during = nil; $0.holdMake = false }
            try await s.reach(id, .problem)
            #expect(s.service.count == 2, "\(how)")
            #expect(await s.spent() == 680_000)
        }
    }

    @Test func aChangeAfterTheClickDoesntReachTheService() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured(), o = try #require(await s.engine.paidOffers(id).main)
        s.service.s.change { $0.holdMake = true }
        _ = try await s.engine.pay(o.id)
        try await s.until("first call") { s.service.count == 2 }
        // While it is being made, nothing about it can be changed, and the picture that was agreed is a private copy.
        await #expect(throws: StudioError.self) { _ = try await s.engine.setScript(id, Studio.script) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.anotherPicture(id) }
        await #expect(throws: StudioError.self) { _ = try await s.engine.add([try s.file("x.mp4", "clip")], to: id) }
        let f = try #require(await s.engine.folder(id)), p = try #require(try await s.engine.short(id).picture), start = s.service.s.now.made[1].picture
        try Data("swapped".utf8).write(to: f.appending(path: p))
        #expect(try String(contentsOf: start, encoding: .utf8).contains("pic"))
        s.service.s.change { $0.holdMake = false }
        try await s.reach(id, .ready)
        #expect(!FileManager.default.fileExists(atPath: start.path))
    }

    @Test func refusedCallsCostNothingUnclearOnesStayCounted() async throws {
        for (answer, cost) in [(StudioStarted.refused("No."), MicroUSD(80_000)), (.maybe("Lost."), 680_000)] {
            let s = try Studio(); defer { s.clean() }; try await s.setUp()
            let id = try await s.pictured()
            s.service.s.change { $0.answers = [answer] }
            _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
            try await s.reach(id, .problem)
            let now = try await s.engine.short(id)
            #expect(now.problem?.way == .payAgain && s.service.count == 2)          // the other clips were not started
            #expect(await s.spent() == cost)
            // Another try is a new click with its price; nothing repeats by itself.
            let o = try #require(await s.engine.paidOffers(id).main)
            #expect(o.count == 4)
            _ = try await s.engine.pay(o.id); try await s.reach(id, .ready)
        }
    }

    @Test func oneLostClipIsPaidAgainOnlyByAClick() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        s.service.s.change { $0.results = [2: [.working, .failed("It failed.")], 1: [.working, .later("x"), .working]] }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.reach(id, .problem)
        let now = try await s.engine.short(id)
        #expect(now.clipsArrived == 3 && now.clipsMissing == [2] && now.problem?.text.hasPrefix("It failed.") == true)
        #expect(await s.spent() == 2_480_000)
        let o = try #require(await s.engine.paidOffers(id).main)
        #expect(o.count == 1)
        _ = try await s.engine.pay(o.id); try await s.reach(id, .ready)
        #expect(s.service.count == 6)
    }

    @Test func aFileThatIsNoVideoIsRefused() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        s.service.s.change { $0.bytes[1] = "bad bytes" }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.reach(id, .problem)
        #expect(try await s.engine.short(id).clipsMissing == [1])
    }

    @Test func theLimitStopsBeforeTheCall() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(limit: 1_000_000)
        let id = try await s.pictured(), o = await s.engine.paidOffers(id)
        #expect(o.main?.price == 2_400_000 && o.problem?.contains("limit") == true && o.another != nil)
        await #expect(throws: StudioError.self) { _ = try await s.engine.pay(#require(o.main).id) }
        #expect(s.service.count == 1)
        s.service.key.change { $0 = nil }
        await #expect(throws: StudioError.self) { _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).another).id) }
        #expect(await s.spent() == 80_000)
    }

    @Test func aReportedCostCanOnlyRaise() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        s.service.s.change { $0.cost = 200_000 }
        _ = try await s.pictured()
        #expect(await s.spent() == 200_000)
    }

    @Test func aRestartCollectsAndNeverPaysAgain() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        s.service.s.change { $0.holdResults = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("all sent") { await s.engine.sent(id) == 4 }
        await s.engine.close()
        s.service.s.change { $0.holdResults = false }
        try await s.until("old one done") { await s.engine.gathering.isEmpty }
        let e = try await s.reopened()
        try await s.reach(id, .ready, e)
        #expect(s.service.count == 5)
        #expect(await s.spent() == 2_480_000)
    }

    @Test func aQuitDuringTheFirstCallNeverRepeatsIt() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        s.service.s.change { $0.holdMake = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("first call") { s.service.count == 2 }
        // As if the app were gone now: the same disk and record, a new engine.
        let e = try await s.reopened()
        try await s.reach(id, .problem, e)
        let now = try await e.short(id)
        #expect(now.problem?.way == .payAgain && now.problem?.text.contains("may have been made") == true && !now.isMaking)
        #expect(await s.spent() == 680_000)                                 // only the started one is counted
        #expect(s.service.count == 2)
        #expect(await e.paidOffers(id).main?.count == 4)
    }

    @Test func aNumberInEitherPlaceIsEnoughToCollect() async throws {
        for lost in ["record", "file"] {
            let s = try Studio(); defer { s.clean() }; try await s.setUp()
            let id = try await s.atPicture()
            s.service.s.change { $0.holdResults = true }
            _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
            try await s.until("sent") { try await s.engine.short(id).runs?.first?.id != nil }
            try await s.settle()
            if lost == "record" { s.purse.record.data.change { $0 = nil } } else {
                let f = try #require(await s.engine.folder(id)).appending(path: Short.fileName)
                try String(contentsOf: f, encoding: .utf8).replacingOccurrences(of: "\"id\" : \"job1p0\",", with: "").write(to: f, atomically: false, encoding: .utf8)
            }
            let e = s.fresh(); s.service.s.change { $0.holdResults = false; $0.asked = [] }
            try await e.open()
            try await s.until(lost) { try await e.short(id).picture != nil }
            #expect(s.service.count == 1)
        }
    }

    /// Saved in the app's own folder, but the service's number was never written down: it is handed over, not paid again.
    @Test func aSavedResultIsHandedOverWithoutItsNumber() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.atPicture()
        s.service.s.change { $0.holdMake = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("call") { s.service.count == 1 }
        let run = try #require(try await s.engine.short(id).runs?.first), paid = await s.engine.paidFolder
        try await s.settle()
        #expect(run.started != nil && run.id == nil)
        try Data("pic".utf8).write(to: paid.appending(path: run.key + ".jpg"))
        let e = s.fresh(); try await e.open()
        try await s.until("handed over") { try await e.short(id).picture != nil }
        let now = try await e.short(id)
        #expect(now.state == .picture && now.problem == nil && !now.isMaking && s.service.count == 1 && s.service.s.now.asked.isEmpty)
        try await s.until("tidied") { await e.rests }
        #expect(!FileManager.default.fileExists(atPath: paid.appending(path: run.key + ".jpg").path))
    }

    @Test func aMissingFolderKeepsThePaidResult() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.atPicture(), f = try #require(await s.engine.folder(id)), away = s.root.appending(path: "away")
        s.service.s.change { $0.holdResults = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("sent") { try await s.engine.short(id).runs?.first?.id != nil }
        try FileManager.default.moveItem(at: f, to: away)
        s.service.s.change { $0.holdResults = false }
        let paid = await s.engine.paidFolder
        try await s.until("collected") { await s.engine.uncollected.isEmpty }
        #expect(try FileManager.default.contentsOfDirectory(atPath: paid.path).contains { $0.hasSuffix(".jpg") && !$0.hasPrefix("start") })
        #expect(await s.engine.paidOffers(id).problem == StudioEngine.missingText)   // nothing paid starts for it
        try await s.until("gave up waiting") { await s.engine.gathering.isEmpty }
        _ = try await s.engine.found(away)
        try await s.until("handed over") { try await s.engine.short(id).picture != nil }
        #expect(s.service.count == 1)
    }

    @Test func stopLeavesARunningCallAndStartsNothingNew() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        s.service.s.change { $0.holdMake = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("first call") { s.service.count == 2 }
        _ = try await s.engine.stop(id)
        s.service.s.change { $0.holdMake = false }
        try await s.still(id)
        let now = try await s.engine.short(id)
        #expect(s.service.count == 2 && now.state == .stopped && now.clipsArrived == 1)
        #expect(await s.spent() == 680_000)
        _ = try await s.engine.carryOn(id)
        #expect(await s.engine.paidOffers(id).main?.count == 3)
    }

    @Test func studioOffCollectsThenRests() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.pictured()
        s.service.s.change { $0.holdMake = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("first call") { s.service.count == 2 }
        await s.engine.close()
        s.service.s.change { $0.holdMake = false }
        try await s.until("rests") { await s.engine.rests }
        #expect(s.service.count == 2)
        // A start with Studio still off has nothing left to ask.
        try await s.settle()
        let off = s.fresh(); let before = s.service.s.now.asked.count
        try await off.collectOnly()
        #expect(s.service.s.now.asked.count == before && s.service.count == 2)
        let e = try await s.reopened()
        try await s.until("handed over") { try await e.short(id).clipsArrived == 1 }
    }

    @Test func aStartWithStudioOffStillFetchesWhatIsPaid() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp()
        let id = try await s.atPicture()
        s.service.s.change { $0.holdResults = true }
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id)
        try await s.until("sent") { try await s.engine.short(id).runs?.first?.id != nil }
        try await s.settle(); let off = s.fresh()
        s.service.s.change { $0.holdResults = false }
        try await off.collectOnly()
        #expect(await off.uncollected.isEmpty)
        #expect(s.service.count == 1)
        #expect(await off.rests)
    }

    // MARK: By itself

    private func auto(_ s: Studio) async throws -> String {
        let id = try await s.engine.pickByItself(app: "Example", topic: "A topic", look: "").id
        _ = try await s.engine.setScript(id, Studio.script); _ = try await s.engine.make(id); return id
    }

    @Test func byItselfMakesOneShortUpToWatch() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
        #expect(await s.engine.mayStartByItself())
        let id = try await auto(s)
        #expect(await s.engine.goOn(id))
        try await s.reach(id, .ready)
        #expect(s.service.parts == [-1, 0, 1, 2, 3])
        // It stops at Watch, and no second one starts while it is open.
        #expect(await !s.engine.mayStartByItself())
        s.clock.change { $0 += 86_400 }
        #expect(await !s.engine.mayStartByItself())
        // Another clip always needs a click.
        _ = try await s.engine.redoClip(id, 1)
        #expect(await !s.engine.goOn(id))
        _ = try await s.engine.pay(#require(await s.engine.paidOffers(id).main).id); try await s.reach(id, .ready)
        // Only the owner's own buttons close it; an agent's save doesn't.
        _ = try await s.engine.save(id); #expect(await s.ledger.state().auto?.id == id)
        _ = try await s.engine.carryOn(id); _ = try await s.engine.save(id, byOwner: true)
        #expect(await s.ledger.state().auto == nil)
        #expect(await s.engine.mayStartByItself())
    }

    @Test func noClickFreeRunForAnyOtherShort() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
        _ = try await auto(s)
        let other = try await s.atPicture()
        #expect(await !s.engine.goOn(other))
        #expect(s.service.count == 0)
    }

    @Test func aFailureOrAStopEndsClickFreeRunsForGood() async throws {
        for how in ["failed", "maybe", "refused", "limit", "stop", "words"] {
            let s = try Studio(); defer { s.clean() }; try await s.setUp(limit: how == "limit" ? 50_000 : 10_000_000, byItself: true)
            let id = try await auto(s)
            switch how {
            case "failed": s.service.s.change { $0.results = [-1: [.failed("No.")]] }
            case "maybe": s.service.s.change { $0.answers = [.maybe("No.")] }
            case "refused": s.service.s.change { $0.answers = [.refused("No.")] }
            case "stop": _ = try await s.engine.stop(id); _ = try await s.engine.carryOn(id)
            default: break
            }
            if how == "words" {   // another text doesn't bring a second first run
                #expect(await s.engine.goOn(id)); try await s.until("made") { s.service.count >= 2 }
                let n = s.service.parts.filter { $0 == -1 }.count; try await s.reach(id, .ready)
                _ = try await s.engine.backToIdea(id); _ = try await s.engine.setScript(id, StudioScript(title: "", look: "Else", lines: ["1", "2", "3", "4"])!); _ = try await s.engine.make(id)
                #expect(await !s.engine.goOn(id)); #expect(n == 1 && s.service.count == 5); continue
            }
            _ = await s.engine.goOn(id)
            try await s.until(how) { await s.ledger.state().auto?.ended == true }
            try await s.still(id)
            let before = s.service.count
            if try await s.engine.short(id).state == .problem { _ = try await s.engine.carryOn(id) }
            #expect(await !s.engine.goOn(id), "\(how)")
            #expect(s.service.count == before, "\(how)")
        }
    }

    @Test func aQuitInBetweenEndsClickFreeRuns() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
        let id = try await auto(s)
        s.service.s.change { $0.holdResults = true }
        #expect(await s.engine.goOn(id))
        try await s.until("sent") { try await s.engine.short(id).runs?.first?.id != nil }
        try await s.settle(); let e = s.fresh(); s.service.s.change { $0.holdResults = false }
        await s.engine.close()
        try await e.open()
        try await s.until("collected") { try await e.short(id).picture != nil }
        #expect(await s.ledger.state().auto?.ended == true)
        #expect(s.service.count == 1)
        #expect(await e.paidOffers(id).main?.count == 4)                     // the owner can go on
    }

    @Test func aWarningWaitsForTheOwner() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
        let id = try await s.engine.pickByItself(app: "Example", topic: "A topic", look: "").id
        _ = try await s.engine.setScript(id, StudioScript(title: "T", look: "A park", lines: ["This cures stress", "b", "c", "d"])!); _ = try await s.engine.make(id)
        #expect(await !s.engine.goOn(id))
        #expect(s.service.count == 0)
        #expect(await s.engine.paidOffers(id).main != nil)
    }

    @Test func itNeedsPostingTimesAndAFreeOne() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
        s.settings.change { $0.plan = nil }; #expect(await !s.engine.mayStartByItself())
        s.settings.change { $0.plan = .init(days: [1, 2, 3, 4, 5, 6, 7], minute: 600) }; #expect(await s.engine.mayStartByItself())
        s.chosen.change { $0 = nil }; #expect(await !s.engine.mayStartByItself())
        await #expect(throws: StudioError.self) { _ = try await s.engine.pickByItself(app: "a", topic: "b", look: "") }
    }

    @Test func theRecordNamesTheShortWithoutItsFolder() async throws {
        let s = try Studio(); defer { s.clean() }; try await s.setUp(byItself: true)
        let id = try await auto(s)
        try FileManager.default.removeItem(at: #require(await s.engine.folder(id)))
        let e = StudioEngine(.init(index: FakeIndex(), vault: s.vault, youTube: YouTubeClient(signIn: { nil }, transport: s.youTube), helper: s.helper, privateFolder: s.root.appending(path: "private"),
                                   settings: { s.settings.now }, paying: await s.engine.tools.paying, now: { s.clock.now }))
        try await e.open()
        #expect(await s.ledger.state().auto == .init(id: id, title: "A topic", ended: false))
        _ = try? await e.stop(id)
        #expect(await s.ledger.state().auto?.ended == true)
        #expect(try await e.stop(id, byOwner: true) == nil)
        #expect(await s.ledger.state().auto == nil)
    }

    @Test func withAWebsiteNothingIsOffered() async throws {
        let s = try Studio(); defer { s.clean() }; s.chosen.change { $0 = nil }; try await s.engine.open()
        let id = try await s.atPicture()
        #expect(await s.engine.paidOffers(id) == PaidOffers())
        #expect(s.purse.record.data.now == nil)
    }
}
