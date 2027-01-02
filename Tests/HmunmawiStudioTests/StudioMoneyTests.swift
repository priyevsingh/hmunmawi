import CryptoKit
import Foundation
import Testing
@testable import HmunmawiStudio

// MARK: Stand-ins: no Keychain, no network, no key

struct FakeRecord: StudioRecordStore {
    let data = Box<Data?>(nil), unreadable = Box(false), full = Box(false)
    func read() throws -> Data? { if unreadable.now { throw StudioError("locked") }; return data.now }
    func write(_ d: Data) throws { if full.now { throw StudioError("refused") }; data.change { $0 = d } }
}

struct Purse {
    let record = FakeRecord(), seal = Box<SymmetricKey?>(SymmetricKey(size: .bits256)), place = Box<StudioLedger.Place?>(.init(mac: "mac-1", volume: "disk-1"))
    let clock: Box<Date>, told = Box<[String]>([])
    init(_ clock: Box<Date> = Box(Date(timeIntervalSince1970: 1_800_000_000))) { self.clock = clock }   // 15 January 2027
    func open() -> StudioLedger {
        StudioLedger(store: record, seal: { seal.now }, place: { place.now }, now: { clock.now }, changed: { t in told.change { $0.append(t) } })
    }
    func ready(limit: MicroUSD = 10_000_000) async throws -> StudioLedger { let l = open(); try await l.confirm(limit: limit, spent: 0); return l }
}

private func run(_ short: String, _ part: Int, _ price: MicroUSD = 600_000) -> PaidRun { PaidRun(short: short, part: part, service: .gemini, price: price) }

@Suite struct StudioLedgerTests {
    @Test func amounts() {
        #expect(MicroUSD(600_000).dollars == "$0.60" && MicroUSD(655_201).dollars == "$0.66" && MicroUSD(0).dollars == "$0.00" && MicroUSD(12_340_000).dollars == "$12.34")
        #expect(MicroUSD(typed: "7.50") == 7_500_000 && MicroUSD(typed: "$10") == 10_000_000 && MicroUSD(typed: "0") == 0)
        for bad in ["", "-1", "1e3", "99999", "1.234", "ten", "1001"] { #expect(MicroUSD(typed: bad) == nil) }
    }

    @Test func nothingIsPaidBeforeTheOwnerConfirmed() async throws {
        let p = Purse(), l = p.open()
        let s = await l.state()
        #expect(s.needsConfirming && s.stopped == StudioLedger.confirmText && s.limit == 10_000_000 && !s.byItself)
        await #expect(throws: StudioError(StudioLedger.confirmText)) { _ = try await l.reserve([run("a", 0)], free: false) }
        await #expect(throws: (any Error).self) { try await l.setByItself(true) }
        try await l.confirm(limit: 2_000_000, spent: 500_000)
        let t = await l.state()
        #expect(t.stopped == nil && t.spent == 500_000 && t.left == 1_500_000 && p.told.now.count == 1)
    }

    @Test func reservedAtOnceOrNotAtAllAndNeverOverTheLimit() async throws {
        let p = Purse(), l = try await p.ready(limit: 2_500_000)
        let four = try await l.reserve((0..<4).map { run("a", $0) }, free: false)
        #expect(await l.state().spent == 2_400_000)
        await #expect(throws: StudioError.self) { _ = try await l.reserve([run("b", 0)], free: false) }
        await #expect(throws: StudioError("This is being made already.")) { _ = try await l.reserve([run("a", 0, 1)], free: false) }
        // Released only when nothing was bought; a run with an id can't be released.
        try await l.start(four[0].key, free: false); await l.got(four[0].key, id: "x"); await l.release(four[0].key)
        await l.release(four[1].key)
        #expect(await l.state().spent == 1_800_000)
        // The service's report raises, never lowers.
        await l.close(four[0].key, reported: 100_000); #expect(await l.state().spent == 1_800_000)
        await l.close(four[2].key, reported: 900_000); #expect(await l.state().spent == 2_100_000)
        await l.close(four[2].key, reported: 900_000); #expect(await l.state().spent == 2_100_000)
        await #expect(throws: StudioError("There is no price for this service, so it can't be used.")) { _ = try await l.reserve([run("c", 0, 0)], free: false) }
    }

    @Test func twoAtOnceNeverPassTheLimitTogether() async throws {
        let l = try await Purse().ready(limit: 1_000_000)
        let won = await withTaskGroup(of: Bool.self) { g in
            for i in 0..<20 { g.addTask { (try? await l.reserve([run("s\(i)", 0)], free: false)) != nil } }
            return await g.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(won == 1)
        #expect(await l.state().spent == 600_000)
    }

    @Test func aDamagedRecordStopsPayingButKeepsOpenRuns() async throws {
        for harm in 0..<7 {
            let p = Purse(), l = try await p.ready()
            let early = p.record.data.now
            try await l.setByItself(true)
            try await l.pick("a", title: "A")
            let r = try await l.reserve([run("a", -1)], free: true)[0]
            try await l.start(r.key, free: true); await l.got(r.key, id: "id-1")
            var open = l
            switch harm {
            case 0: p.record.data.change { $0 = nil }                                                  // removed
            case 1: p.record.data.change { $0 = Data("{}".utf8) }                                       // overwritten
            case 2: p.record.data.change { $0 = early }                                                 // an older, rightly signed one
            case 3: p.seal.change { $0 = SymmetricKey(size: .bits256) }                                 // trust key changed while running
            case 4: p.place.change { $0 = .init(mac: "mac-2", volume: "disk-1") }; open = p.open()       // another Mac
            case 5: p.place.change { $0 = .init(mac: "mac-1", volume: "disk-2") }; open = p.open()       // another disk
            default: p.record.data.change { $0 = Data(String(decoding: $0!, as: UTF8.self).replacingOccurrences(of: "\"seal\":\"", with: "\"seal\":\"AA").utf8) }
            }
            await #expect(throws: StudioError.self, "\(harm)") { _ = try await open.reserve([run("b", 0)], free: false) }
            let s = await open.state()
            #expect(s.stopped != nil && s.needsConfirming && !s.byItself, "\(harm)")
            #expect(await open.freeParts("a", of: [0, 1]).isEmpty, "\(harm)")
            if harm == 4 || harm == 5 { #expect(await open.openRuns().first?.id == "id-1") }
            try await open.confirm(limit: 5_000_000, spent: 1_000_000)
            let t = await open.state()
            #expect(t.stopped == nil && !t.byItself && t.auto?.ended != false && t.spent >= 1_000_000, "\(harm)")
        }
    }

    @Test func aLockedKeychainOnlyPauses() async throws {
        let p = Purse(), l = try await p.ready()
        p.record.unreadable.change { $0 = true }
        await #expect(throws: StudioError.self) { _ = try await l.reserve([run("a", 0)], free: false) }
        p.record.unreadable.change { $0 = false }; p.record.full.change { $0 = true }
        await #expect(throws: StudioError.self) { _ = try await l.reserve([run("a", 0)], free: false) }   // can't be noted: not paid
        p.record.full.change { $0 = false }
        #expect(await l.state().spent == 0)
        p.seal.change { $0 = nil }
        #expect(await l.state().stopped == StudioLedger.noKeyText)
    }

    @Test func theClockNeverGivesANewLimit() async throws {
        let p = Purse(), l = try await p.ready(limit: 1_000_000), day = 86_400.0
        let r = try await l.reserve([run("a", 0)], free: false)[0]; await l.close(r.key)
        p.clock.change { $0 += 31 * day }                                   // February: a new month
        #expect(await l.state().spent == 0)
        let f = try await l.reserve([run("a", 1)], free: false)[0]; await l.close(f.key)
        p.clock.change { $0 -= 31 * day }                                   // back to January
        let s = await l.state()
        #expect(s.needsDate && s.stopped == StudioLedger.dateText && s.spent == 600_000)
        await #expect(throws: StudioError(StudioLedger.dateText)) { _ = try await l.reserve([run("a", 2, 1)], free: false) }
        try await l.confirmDate()
        #expect(await l.state().spent == 1_200_000)                         // both counted now
        await #expect(throws: StudioError.self) { _ = try await l.reserve([run("a", 2, 1)], free: false) }
    }

    @Test func clickFreeOnlyOncePerPictureAndClipOfTheOneShort() async throws {
        let p = Purse(), l = try await p.ready(limit: 100_000_000)
        #expect(await !l.mayPick())
        try await l.setByItself(true)
        #expect(await l.mayPick())
        try await l.pick("a", title: "A")
        #expect(await !l.mayPick())
        await #expect(throws: StudioError("This needs your click.")) { _ = try await l.reserve([run("b", 0)], free: true) }
        let first = try await l.reserve([run("a", 0)], free: true)[0]
        await l.release(first.key)
        #expect(await l.freeParts("a", of: [0, 1]) == [1])
        await #expect(throws: StudioError("This needs your click.")) { _ = try await l.reserve([run("a", 0), run("a", 1)], free: true) }
        // A clicked run counts as the first one too.
        let second = try await l.reserve([run("a", 1)], free: false)[0]; await l.close(second.key)
        #expect(await l.freeParts("a", of: [0, 1, 2]) == [2])
        await l.endFree("a")
        #expect(await l.freeParts("a", of: [2]).isEmpty)
        await #expect(throws: StudioError("This needs your click.")) { _ = try await l.reserve([run("a", 2)], free: true) }
        // Closed: the next one only tomorrow, also with the clock set back.
        await l.closeAuto("a")
        #expect(await !l.mayPick())
        p.clock.change { $0 -= 86_400 }; #expect(await !l.mayPick())
        p.clock.change { $0 += 2 * 86_400 }; #expect(await l.mayPick())
        // Off and on again doesn't bring click-free runs back.
        try await l.pick("c", title: "C"); try await l.setByItself(false); try await l.setByItself(true)
        #expect(await l.freeParts("c", of: [0]).isEmpty)
    }

    @Test func onlyThePictureAndTheFixedClipsCanBePaid() async throws {
        let l = try await Purse().ready(limit: 100_000_000)
        try await l.setByItself(true); try await l.pick("a", title: "A")
        for free in [true, false] {
            for bad in [[run("a", 4)], [run("a", -2)], [run("a", 0), run("a", 4)], [run("a", 1), run("a", 1)]] {
                await #expect(throws: StudioError.self) { _ = try await l.reserve(bad, free: free) }
            }
        }
        #expect(await l.state().spent == 0)
        _ = try await l.reserve([run("a", -1, 80_000)] + (0..<Short.clipCount).map { run("a", $0) }, free: true)
        #expect(await l.state().spent == 2_480_000)
    }

    @Test func aStartLooksAtSwitchAndLimitAgain() async throws {
        let l = try await Purse().ready()
        try await l.setByItself(true); try await l.pick("a", title: "A")
        let free = try await l.reserve([run("a", 0), run("a", 1)], free: true)
        try await l.start(free[0].key, free: true)
        try await l.setByItself(false); try await l.setByItself(true)
        await #expect(throws: StudioError.self) { try await l.start(free[1].key, free: true) }
        let clicked = try await l.reserve([run("b", 0), run("b", 1)], free: false)
        try await l.start(clicked[0].key, free: false)
        try await l.setLimit(2_000_000)
        await #expect(throws: StudioError.self) { try await l.start(clicked[1].key, free: false) }
        try await l.setLimit(2_400_000); try await l.start(clicked[1].key, free: false)
    }

    @Test func everyChangeOfSwitchAndLimitIsTold() async throws {
        let p = Purse(), l = try await p.ready()
        try await l.setLimit(5_000_000); try await l.setLimit(5_000_000); try await l.setByItself(true); try await l.setByItself(true); try await l.setByItself(false)
        #expect(p.told.now.count == 4)
        #expect(p.told.now[1].contains("$5.00"))
    }

    @Test func itSurvivesARestart() async throws {
        let p = Purse(), l = try await p.ready()
        let r = try await l.reserve([run("a", 0)], free: false)[0]; try await l.start(r.key, free: false); await l.got(r.key, id: "id-9")
        let again = p.open()
        #expect(await again.openRuns().first?.id == "id-9")
        #expect(await again.state().spent == 600_000)
    }
}

// MARK: The services, against their documented answers

final class FakeWire: StudioWire, @unchecked Sendable {
    enum Reply: Sendable { case ok(Int, String), file(Int, Data), to(Int, String), fail(StudioWireProblem.Kind) }
    let replies: Box<[(match: String, reply: Reply)]>, seen = Box<[URLRequest]>([])
    init(_ replies: [(String, Reply)]) { self.replies = Box(replies.map { ($0.0, $0.1) }) }
    func fetch(_ r: URLRequest, to file: URL, most: Int64) async throws -> StudioAnswer {
        seen.change { $0.append(r) }
        let call = "\(r.httpMethod ?? "GET") \(r.url!.absoluteString) ."   // " ." marks the end of the address
        // The first fitting answer is used up, unless it is the last one that fits.
        let reply: Reply? = replies.change { all in
            let fits = all.indices.filter { call.contains(all[$0].match) }
            guard let i = fits.first else { return nil }
            let v = all[i].reply; if fits.count > 1 { all.remove(at: i) }; return v
        }
        switch reply {
        case .ok(let code, let text)?: try Data(text.utf8).write(to: file); return .init(status: code)
        case .file(let code, let d)?:
            guard d.count <= most else { throw StudioWireProblem(.tooLarge) }
            try d.write(to: file); return .init(status: code)
        case .to(let code, let place)?: try Data().write(to: file); return .init(status: code, headers: ["location": place])
        case .fail(let k)?: throw StudioWireProblem(k)
        case nil: Issue.record("unexpected call \(call)"); throw StudioWireProblem(.lost)
        }
    }
}

@Suite struct StudioServiceTests {
    let folder: URL, picture: URL, out: URL
    init() throws {
        folder = try SyntheticMedia.folder(); picture = folder.appending(path: "p.jpg"); out = folder.appending(path: "out")
        try Data("picture".utf8).write(to: picture)
    }
    private func order(_ part: Int = 0, _ price: MicroUSD = 670_000) -> StudioOrder { .init(part: part, text: "Say hello", picture: picture, price: price) }
    private func json(_ r: URLRequest) -> [String: Any] { StudioWork.object(r.httpBody ?? Data()) }
    private let big = Data((0..<50_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })

    @Test func geminiAsksForAnUprightClipInTheBackground() async throws {
        let w = FakeWire([("POST https://generativelanguage.googleapis.com/v1beta/interactions", .ok(200, #"{"id":"v1_abc","status":"in_progress"}"#))])
        #expect(await GeminiService(wire: w).make(order(), key: "secret") == .open("v1_abc"))
        let r = try #require(w.seen.now.first), b = json(r), f = b["response_format"] as? [String: Any]
        #expect(r.value(forHTTPHeaderField: "x-goog-api-key") == "secret" && !r.url!.absoluteString.contains("secret"))
        #expect(b["model"] as? String == "gemini-omni-1.2-flash" && b["background"] as? Bool == true && f?["duration"] as? String == "8s" && f?["aspect_ratio"] as? String == "9:16")
        let input = b["input"] as? [[String: Any]]
        #expect(input?.first?["data"] as? String == Data("picture".utf8).base64EncodedString() && input?.last?["text"] as? String == "Say hello")
    }

    @Test func whatCountsAsRefusedAndWhatMayHaveHappened() async throws {
        let refused: [FakeWire.Reply] = [.ok(400, #"{"error":{"message":"bad"}}"#), .ok(401, "{}"), .ok(402, "{}"), .ok(403, "{}"), .ok(429, "{}"), .fail(.neverSent), .fail(.noFile)]
        let maybe: [FakeWire.Reply] = [.ok(500, "{}"), .ok(503, "{}"), .ok(504, "{}"), .ok(408, "{}"), .ok(499, "{}"), .ok(200, "{}"), .ok(200, #"{"id":"../x"}"#), .ok(200, "not json"), .to(302, "https://example.com"), .fail(.lost), .fail(.disk), .fail(.tooLarge)]
        for (list, isRefused) in [(refused, true), (maybe, false)] {
            for reply in list {
                let g = await GeminiService(wire: FakeWire([("interactions", reply)])).make(order(), key: "k")
                let f = await FalService(wire: FakeWire(falUpload + [("estimate", .ok(200, "{}")), ("queue.fal.run", reply)])).make(order(), key: "k")
                for answer in [g, f] {
                    switch answer { case .refused: #expect(isRefused, "\(reply)"); case .maybe: #expect(!isRefused, "\(reply)"); case .open: Issue.record("\(reply)") }
                }
            }
        }
    }

    @Test func geminiAnswersDirectlyWhenItCantWorkInTheBackground() async throws {
        let w = FakeWire([("interactions", .ok(400, #"{"error":{"message":"background is not supported for this model"}}"#)), ("interactions", .ok(200, #"{"id":"v2","status":"completed"}"#))])
        let g = GeminiService(wire: w)
        guard case .refused = await g.make(order(), key: "k") else { Issue.record("not refused"); return }
        #expect(w.seen.now.count == 1)                                       // never tried again by itself
        #expect(await g.make(order(), key: "k") == .open("v2"))
        #expect(json(w.seen.now[1])["background"] == nil)
    }

    @Test func geminiVideoInsideTheAnswerIsStreamedToDisk() async throws {
        let text = big.base64EncodedString()
        for data in [text, text.replacingOccurrences(of: "/", with: "\\/"), text.replacingOccurrences(of: "=", with: "\\u003d")] {
            let w = FakeWire([("interactions/v1", .ok(200, #"{"id":"v1","status":"completed","usage":{"total_input_tokens":1000,"total_output_tokens":46336,"output_tokens_by_modality":[{"modality":"video","tokens":46336}]},"steps":[{"type":"thought"},{"type":"model_output","content":[{"type":"video","mime_type":"video/mp4","data":""# + data + #""}]}]}"#))])
            #expect(await GeminiService(wire: w).collect("v1", part: 0, key: "k", to: out) == .done(557_532))
            #expect(try Data(contentsOf: out) == big)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("part-") }.isEmpty)
    }

    @Test func geminiDownloadsWithTheKeyOnlyAtItsOwnHost() async throws {
        let done = #"{"status":"completed","steps":[{"type":"model_output","content":[{"type":"video","uri":"https://generativelanguage.googleapis.com/v1beta/files/f1:download?alt=media"}]}]}"#
        let w = FakeWire([("interactions/v1", .ok(200, done)), ("files/f1:download", .to(302, "https://storage.googleapis.com/x?sig=1")), ("storage.googleapis.com", .file(200, big)), ("files/f1 .", .ok(200, #"{"state":"PROCESSING"}"#)), ("files/f1 .", .ok(200, #"{"state":"ACTIVE"}"#))])
        let g = GeminiService(wire: w)
        #expect(await g.collect("v1", part: 0, key: "secret", to: out) == .working)
        #expect(await g.collect("v1", part: 0, key: "secret", to: out) == .done(nil))
        #expect(try Data(contentsOf: out) == big)
        for r in w.seen.now { #expect((r.value(forHTTPHeaderField: "x-goog-api-key") != nil) == (r.url!.host() == "generativelanguage.googleapis.com")) }
    }

    @Test func foreignAddressesAreRefused() async throws {
        for bad in ["https://evil.example/v1beta/files/f1:download", "http://generativelanguage.googleapis.com/v1beta/files/f1:download", "https://generativelanguage.googleapis.com/v1beta/other"] {
            let w = FakeWire([("interactions/v1", .ok(200, #"{"status":"completed","steps":[{"type":"model_output","content":[{"type":"video","uri":""# + bad + #""}]}]}"#))])
            guard case .failed = await GeminiService(wire: w).collect("v1", part: 0, key: "k", to: out) else { Issue.record("\(bad)"); continue }
            #expect(w.seen.now.count == 1)
        }
        var withUser = URLComponents(string: "https://v3.fal.media/a")!; withUser.user = "x"
        let named = withUser.string!
        for bad in ["https://evil.example/a.mp4", "http://v3b.fal.media/a.mp4", "https://fal.media.evil.example/a", named, "https://notfal.media/a"] {
            let w = FakeWire([("/status", .ok(200, #"{"status":"COMPLETED"}"#)), ("requests/r1 .", .ok(200, #"{"video":{"url":""# + bad + #""}}"#))])
            guard case .failed = await FalService(wire: w).collect("r1", part: 0, key: "k", to: out) else { Issue.record("\(bad)"); continue }
            #expect(w.seen.now.allSatisfy { $0.url!.host() == "queue.fal.run" })
        }
        // A picture is never handed to a foreign address either, and nothing counts as bought.
        let w = FakeWire([("initiate", .ok(200, #"{"upload_url":"https://evil.example/u","file_url":"https://v3.fal.media/p.jpg"}"#))])
        guard case .refused = await FalService(wire: w).make(order(), key: "k") else { Issue.record("accepted"); return }
        #expect(w.seen.now.count == 1)
    }

    private var falUpload: [(String, FakeWire.Reply)] {
        [("initiate", .ok(200, #"{"upload_url":"https://v3.fal.media/up?sig=1","file_url":"https://v3.fal.media/files/p.jpg"}"#)), ("PUT https://v3.fal.media/up", .ok(200, ""))]
    }

    @Test func falNeverSendsTheKeyToAFileAddress() async throws {
        let w = FakeWire(falUpload + [("pricing/estimate", .ok(200, #"{"currency":"USD","cost_subtotal":"0.655200000"}"#)), ("POST https://queue.fal.run/google/gemini-omni-flash/v1.2/image-to-video", .ok(200, #"{"request_id":"r1","status_url":"https://evil.example"}"#)),
                                      ("requests/r1/status", .ok(200, #"{"status":"IN_QUEUE"}"#)), ("requests/r1/status", .ok(200, #"{"status":"COMPLETED"}"#)), ("image-to-video/requests", .fail(.lost)), ("gemini-omni-flash/requests/r1", .ok(200, #"{"video":{"url":"https://v3b.fal.media/files/b/v.mp4"}}"#)), ("v3b.fal.media", .file(200, big))])
        let f = FalService(wire: w)
        #expect(await f.make(order(), key: "secret") == .open("r1"))
        let sent = try #require(w.seen.now.last.map(json)), keep = w.seen.now.map { $0.value(forHTTPHeaderField: "X-Fal-Object-Lifecycle-Preference") }
        // Who has the link can open the sent picture, so fal is asked to delete it after a day.
        #expect(keep.first == #"{"expiration_duration_seconds":86400}"# && keep.dropFirst().allSatisfy { $0 == nil })
        #expect(sent["image_url"] as? String == "https://v3.fal.media/files/p.jpg" && sent["duration"] as? Int == 8 && sent["resolution"] as? String == "720p")
        #expect(await f.collect("r1", part: 0, key: "secret", to: out) == .working)
        #expect(await f.collect("r1", part: 0, key: "secret", to: out) == .done(nil))
        #expect(try Data(contentsOf: out) == big)
        for r in w.seen.now { #expect((r.value(forHTTPHeaderField: "Authorization") == nil) == r.url!.host()!.hasSuffix("fal.media") && !r.url!.absoluteString.contains("secret")) }
    }

    @Test func aHigherPriceThanAgreedBuysNothing() async throws {
        let w = FakeWire(falUpload + [("pricing/estimate", .ok(200, #"{"currency":"USD","cost_subtotal":"0.900000000"}"#))])
        guard case .refused(let why) = await FalService(wire: w).make(order(), key: "k") else { Issue.record("bought"); return }
        #expect(why.contains("$0.90"))
        #expect(!w.seen.now.contains { $0.url!.host() == "queue.fal.run" })
    }

    @Test func failedGoneAndUnclearResults() async throws {
        func gemini(_ r: FakeWire.Reply) async -> StudioCollected { await GeminiService(wire: FakeWire([("interactions/", r)])).collect("v1", part: 0, key: "k", to: out) }
        #expect(await gemini(.ok(200, #"{"status":"failed","errors":[{"message":"quota"}]}"#)) == .failed("The service couldn't make it: quota"))
        for gone: FakeWire.Reply in [.ok(404, "{}"), .ok(200, #"{"status":"completed","steps":[]}"#), .fail(.tooLarge)] { guard case .failed = await gemini(gone) else { Issue.record("\(gone)"); continue } }
        for wait: FakeWire.Reply in [.ok(401, "{}"), .ok(503, "{}"), .ok(429, "{}"), .fail(.lost), .fail(.disk), .fail(.neverSent)] { guard case .later = await gemini(wait) else { Issue.record("\(wait)"); continue } }
        let f = FakeWire([("/status", .ok(200, #"{"status":"COMPLETED","error":"no","error_type":"x"}"#))])
        #expect(await FalService(wire: f).collect("r1", part: 0, key: "k", to: out) == .failed("The service couldn't make it: no"))
        #expect(await GeminiService(wire: FakeWire([])).collect("a/../b", part: 0, key: "k", to: out) == .failed("The service's number for this can't be used."))
    }

    @Test func keysAreCheckedForFree() async throws {
        #expect(await GeminiService(wire: FakeWire([("GET https://generativelanguage.googleapis.com/v1beta/models/gemini-omni-1.2-flash", .ok(200, "{}"))])).check(key: "k") == nil)
        #expect(await GeminiService(wire: FakeWire([("models", .ok(400, "{}"))])).check(key: "k") == "Google didn't accept this key.")
        #expect(await FalService(wire: FakeWire([("GET https://api.fal.ai/v1/models/pricing?endpoint_id=google/gemini-omni-flash/v1.2/image-to-video", .ok(200, "{}"))])).check(key: "k") == nil)
        #expect(await FalService(wire: FakeWire([("pricing", .ok(401, "{}"))])).check(key: "k") == "fal didn't accept this key.")
    }

    @Test func brokenAndHugeAnswersAreRefused() throws {
        let f = folder.appending(path: "a")
        for bad in [#"{"a":"never closed"#, "{\"a\":\"" + String(repeating: "x y", count: 2_000_000) + "\"}", "{\"a\":\"" + String(repeating: "A", count: 9_000) + "===A\"}",
                    "{\"a\":\"" + String(repeating: "A", count: 12_000) + "\",\"b\":\"" + String(repeating: "A", count: 12_000)] {
            try Data(bad.utf8).write(to: f)
            #expect(throws: (any Error).self) { _ = try StudioUnpack.split(f, into: folder) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasPrefix("part-") })
        }
        try Data(#"{"a":"say \"hi\"","b":[1]}"#.utf8).write(to: f)
        #expect(StudioWork.object(try StudioUnpack.split(f, into: folder).json)["a"] as? String == "say \"hi\"")
    }
}

/// The real network layer against a stand-in server inside the test.
private final class Served: URLProtocol {
    static let answer = Box<(Int, [String: String], [Data], URLError.Code?)>((200, [:], [], nil))
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (code, headers, parts, fail) = Self.answer.now
        if let fail { client?.urlProtocol(self, didFailWithError: URLError(fail)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        for p in parts { client?.urlProtocol(self, didLoad: p) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct StudioWebTests {
    private let web = StudioWeb(protocols: [Served.self])
    private let file = FileManager.default.temporaryDirectory.appending(path: "studio-web-\(UUID().uuidString)")
    private func fetch(_ most: Int64 = 1_000, _ url: String = "https://example.com/a") async -> Result<StudioAnswer, StudioWireProblem> {
        do { return .success(try await web.fetch(URLRequest(url: URL(string: url)!), to: file, most: most)) } catch { return .failure(error as? StudioWireProblem ?? .init(.disk)) }
    }
    private func kind(_ r: Result<StudioAnswer, StudioWireProblem>) -> StudioWireProblem.Kind? { if case .failure(let p) = r { p.kind } else { nil } }

    @Test func streamsCapsAndClassifies() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        Served.answer.change { $0 = (200, ["X-A": "b"], [Data("one".utf8), Data("two".utf8)], nil) }
        #expect(try await fetch().get().header("x-a") == "b")
        #expect(try String(contentsOf: file, encoding: .utf8) == "onetwo")
        #expect(await kind(fetch(4)) == .tooLarge)
        Served.answer.change { $0 = (302, ["Location": "https://elsewhere.example"], [], nil) }
        #expect(try await fetch().get().status == 302)
        for (code, want) in [(URLError.Code.cannotConnectToHost, StudioWireProblem.Kind.neverSent), (.notConnectedToInternet, .neverSent), (.timedOut, .lost), (.networkConnectionLost, .lost), (.secureConnectionFailed, .lost)] {
            Served.answer.change { $0 = (200, [:], [], code) }
            #expect(await kind(fetch()) == want)
        }
        #expect(await kind(fetch(1_000, "http://example.com")) == .neverSent)
        #expect(await kind(StudioWebTests.nowhere(web)) == .noFile)
    }
    private static func nowhere(_ web: StudioWeb) async -> Result<StudioAnswer, StudioWireProblem> {
        do { return .success(try await web.fetch(URLRequest(url: URL(string: "https://example.com")!), to: URL(fileURLWithPath: "/nowhere/x"), most: 1)) } catch { return .failure(error as? StudioWireProblem ?? .init(.disk)) }
    }
}
