import Foundation
import Testing
@testable import HmunmawiCore

/// An approved email goes out once: a crash, a quit or a lost answer in the middle never leads to a second one.
@Suite struct SendOnceTests {
    private func waitingMail(_ store: Store, kind: String = "outreach.send") async throws -> Int64 {
        try await store.enqueue(kind: kind, resource: "mail", payload: .object(["to": .string("jane@press.example")]), needsApproval: true)
    }

    @Test func aStartedSendIsRememberedAndNeverStartsAgainByItself() async throws {
        let store = try Store(path: ":memory:")
        let id = try await waitingMail(store)
        #expect(try await store.job(id)?.maySent == false)
        try await store.startSend(id)
        #expect(try await store.job(id)?.maySent == true)
        #expect(try await store.jobs(in: .waitingApproval).map(\.id) == [id])      // the card stays in sight
        await #expect(throws: StoreError.self) { try await store.startSend(id) }
        // A restart puts nothing back in the queue.
        _ = try await store.recoverInterrupted()
        #expect(try await store.job(id)?.maySent == true)
        try await store.startSend(id, again: true)                                 // only when you choose it
        try await store.clearSend(id)                                              // surely not sent: Send is back
        #expect(try await store.job(id)?.maySent == false)
        try await store.startSend(id)
        try await store.resolveApproved(id, ok: true, by: "you", detail: .object([:]))
        await #expect(throws: StoreError.self) { try await store.startSend(id, again: true) }
    }

    /// Takes everything up to the message, then hangs up without an answer.
    private final class HangUp: SMTPTransport, @unchecked Sendable {
        let inner = ScriptedSMTP(offerStartTLS: false)
        let answer: String?
        private var gone = false
        init(answer: String?) { self.answer = answer }
        func send(_ data: Data) async throws {
            if String(decoding: data, as: UTF8.self).hasSuffix("\r\n.\r\n") { gone = true } else { try await inner.send(data) }
        }
        func receive() async throws -> Data {
            guard gone else { return try await inner.receive() }
            guard let answer else { throw SMTPError("timed out") }
            return Data(answer.utf8)
        }
        func upgradeToTLS() async throws {}
        func close() {}
    }

    @Test func aLostAnswerAfterTheMessageIsNotSureNeverNotSent() async throws {
        let cfg = SMTPConfig(host: "smtp.example.com", port: 465, username: "me@example.com", password: "pw")
        let msg = SMTPMessage(to: "jane@press.example", subject: "Hello", body: "Text")
        for answer in [nil, ""] {
            let e = await #expect(throws: SMTPError.self) { try await SMTPClient.send(msg, config: cfg, transport: HangUp(answer: answer)) }
            #expect(e?.maySent == true)
            #expect(e?.message.contains("Sent folder") == true)
        }
        // A clear "no" from the server is a plain failure.
        let no = await #expect(throws: SMTPError.self) { try await SMTPClient.send(msg, config: cfg, transport: HangUp(answer: "554 rejected\r\n")) }
        #expect(no?.maySent == false)
    }

    @Test func anUnconfirmedReleaseNoteIsNotSentToThatPersonAgain() {
        var book = ReleaseSubscribersBook(subscribers: [ReleaseSubscriber(email: "ann@example.com"), ReleaseSubscriber(email: "bob@example.com")])
        ReleaseSubscribersStore.recordFailure(book: &book, app: "AppA", version: "1.2", email: "Ann@example.com", error: Job.maySentNote)
        ReleaseSubscribersStore.recordFailure(book: &book, app: "AppA", version: "1.2", email: "bob@example.com", error: "Mailbox full")
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "AppA", version: "1.2").map(\.email) == ["bob@example.com"])
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: book, app: "AppA", version: "1.2", onlyEmails: ["ann@example.com"], allowResend: true).count == 1)
        #expect(ReleaseSubscribersStore.maySent(in: book, app: "AppA", version: "1.2", email: "ann@example.com"))
    }
}

/// Your own lists are never lost to a damaged file, and a restore never undoes someone's "stop".
@Suite struct OwnFileTests {
    private func folder() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: "hm-own-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func aDamagedListIsNeverReplaced() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let subs = dir.appending(path: "release-subscribers.json"), deals = dir.appending(path: "deal-listings.json")
        let broken = "{\"subscribers\": [{\"email\": \"ann@exa"
        for u in [subs, deals] { try broken.write(to: u, atomically: true, encoding: .utf8) }
        #expect(ReleaseSubscribersStore.load(subs).subscribers.isEmpty)
        #expect(!ReleaseSubscribersStore.save(ReleaseSubscribersBook(), to: subs))
        DealListingsStore.save(DealListingsBook(), to: deals)
        for u in [subs, deals] { #expect(try String(contentsOf: u, encoding: .utf8) == broken) }
        // No file yet, or an empty one, is a normal start.
        try FileManager.default.removeItem(at: subs)
        #expect(ReleaseSubscribersStore.save(ReleaseSubscribersBook(), to: subs))
        #expect(try FileManager.default.attributesOfItem(atPath: subs.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func backupsHoldEveryListYouMade() {
        for f in ["release-subscribers.json", "outreach-extra.json", "wording-rules.json", "deal-listings.json", "outreach.json"] {
            #expect(Resilience.ownFiles.contains(f), "\(f)")
        }
    }

    @Test func aRestoreKeepsEveryStop() throws {
        let live = try folder(), old = try folder()
        defer { for d in [live, old] { try? FileManager.default.removeItem(at: d) } }
        let name = "release-subscribers.json"
        var now = ReleaseSubscribersBook(subscribers: [
            ReleaseSubscriber(email: "ann@example.com", unsubscribedAt: "2026-12-20"), ReleaseSubscriber(email: "bob@example.com"),
            ReleaseSubscriber(email: "cat@example.com", unsubscribedAt: "2026-12-21"), ReleaseSubscriber(email: "new@example.com")])
        ReleaseSubscribersStore.recordSent(book: &now, app: "AppA", version: "2.0", email: "bob@example.com", today: "2026-12-21")
        let was = ReleaseSubscribersBook(subscribers: [ReleaseSubscriber(email: "Ann@example.com"), ReleaseSubscriber(email: "bob@example.com", name: "Bob")])
        ReleaseSubscribersStore.save(now, to: live.appending(path: name))
        ReleaseSubscribersStore.save(was, to: old.appending(path: name))
        Resilience.keepOptOuts(from: live.appending(path: name), into: old.appending(path: name))
        let back = ReleaseSubscribersStore.load(old.appending(path: name))
        #expect(back.subscribers.filter(\.isActive).map(\.email) == ["bob@example.com", "new@example.com"])
        #expect(back.subscribers.first { $0.email == "bob@example.com" }?.name == "Bob")
        #expect(ReleaseSubscribersStore.eligibleRecipients(in: back, app: "AppA", version: "2.0").map(\.email) == ["new@example.com"])

        let extra = "outreach-extra.json"
        try #"{"extras":{"a":{"dnc":true},"b":{"notes":"new"}},"suggestions":[],"versions":{}}"#.write(to: live.appending(path: extra), atomically: true, encoding: .utf8)
        try #"{"extras":{"a":{"notes":"old"}},"suggestions":[],"versions":{"x":"1"}}"#.write(to: old.appending(path: extra), atomically: true, encoding: .utf8)
        Resilience.keepOptOuts(from: live.appending(path: extra), into: old.appending(path: extra))
        let o = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: old.appending(path: extra))) as? [String: Any])
        let extras = try #require(o["extras"] as? [String: [String: Any]])
        #expect(extras["a"]?["dnc"] as? Bool == true && extras["a"]?["notes"] as? String == "old" && extras["b"]?["notes"] as? String == "new")
    }

    @Test func aDamagedBackupNeverReplacesAGoodList() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let good = dir.appending(path: "good.json"), bad = dir.appending(path: ".outreach.json.restoring")
        try "[1]".write(to: good, atomically: true, encoding: .utf8)
        try "[1".write(to: bad, atomically: true, encoding: .utf8)
        #expect(!Resilience.damaged(good) && Resilience.damaged(bad))
        #expect(!Resilience.damaged(dir.appending(path: "none.json")) && !Resilience.damaged(dir))
    }

    @Test func mailWaitingInARestoredBackupAsksFirst() async throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appending(path: "copy.sqlite").path, live = dir.appending(path: "hmunmawi.sqlite").path
        let mail: Int64, other: Int64, agent: Int64, reads: Int64
        do {
            let store = try Store(path: live)
            mail = try await store.enqueue(kind: "outreach.send", resource: "mail", needsApproval: true)
            other = try await store.enqueue(kind: "review.reply", resource: "asc", needsApproval: true)
            agent = try await store.enqueue(kind: "agent.request", resource: "agent", payload: .object(["command": .string("outreach-send")]), needsApproval: true)
            reads = try await store.enqueue(kind: "agent.request", resource: "agent2", payload: .object(["command": .string("routine-add")]), needsApproval: true)
            try await store.backUp(to: copy)
            try await store.resolveApproved(mail, ok: true, by: "you", detail: .object([:]))
        }
        _ = try Resilience.swapIn(copy, live: live, keepNewer: true)
        let back = try Store(path: live)
        #expect(try await back.job(mail)?.maySent == true)
        #expect(try await back.job(other)?.maySent == false)
        #expect(try await back.job(agent)?.maySent == true)
        #expect(try await back.job(reads)?.maySent == false)
    }

    @Test func aFixTabThatLostItsMarkIsLeftOpen() {
        let s = SafariFix.closeScript(window: 7, tab: 3, tag: "hm-sfix:1:2")
        #expect(!s.contains("tab 3 of window id 7"))
        #expect(s.contains("if t is missing value then return \"left\""))
    }
}
