import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// Approving an email from the app: an old card, a half-finished send and a "Don't contact again" mark all stop it.
@MainActor
@Suite struct SendSafetyAppTests {
    private func context() async throws -> (dir: URL, store: Store, model: AppModel) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-send-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try Store(path: ":memory:")
        let model = AppModel(supportDirectory: dir, runsEngine: false)
        await model.attachTestStore(store)
        return (dir, store, model)
    }

    @Test func anOldCardNeverRunsAgain() async throws {
        let c = try await context(); defer { try? FileManager.default.removeItem(at: c.dir) }
        let id = try await c.store.enqueue(kind: "outreach.send", resource: "mail", payload: .object([:]), needsApproval: true)
        let old = try #require(try await c.store.job(id))
        try await c.store.resolveApproved(id, ok: true, by: "you", detail: .object([:]))
        await c.model.approve(old)
        #expect(c.model.jobErrors[id]?.contains("already handled") == true)
        #expect(try await c.store.job(id)?.state == .done)
    }

    @Test func aHalfFinishedSendAsksFirstAndCanBeConfirmed() async throws {
        let c = try await context(); defer { try? FileManager.default.removeItem(at: c.dir) }
        let id = try await c.store.enqueue(kind: "deal.email", resource: "mail", payload: .object(["to": .string("a@example.com")]), needsApproval: true)
        try await c.store.startSend(id)
        let job = try #require(try await c.store.job(id))
        await c.model.approve(job)
        #expect(c.model.jobErrors[id]?.contains("Sent folder") == true)
        #expect(try await c.store.job(id)?.maySent == true)
        await c.model.confirmSent(job)
        #expect(try await c.store.job(id)?.state == .done)
        #expect(c.model.jobErrors[id] == nil)
    }

    @Test func confirmingAnEmailThatWasNeverStartedDoesNothing() async throws {
        let c = try await context(); defer { try? FileManager.default.removeItem(at: c.dir) }
        let id = try await c.store.enqueue(kind: "deal.email", resource: "mail", payload: .object([:]), needsApproval: true)
        await c.model.confirmSent(try #require(try await c.store.job(id)))
        #expect(try await c.store.job(id)?.state == .waitingApproval)
    }

    @Test func doNotContactIsCheckedAgainRightBeforeTheSend() {
        let item = OItem(id: "Blog|AppA|press pitch", outlet: "Blog", app: "AppA", type: "press pitch", status: "submitted", date: "2026-11-01", contact: "editor@blog.example")
        var side = Outreach.Side()
        #expect(Outreach.sendBlock(for: item, side: side, unreadable: false, inReview: true) == nil)
        #expect(Outreach.sendBlock(for: item, side: side, unreadable: true, inReview: false)?.contains("Nothing was sent") == true)
        side.extras[item.id] = OutreachExtra(dnc: true)
        #expect(Outreach.sendBlock(for: item, side: side, unreadable: false, inReview: false)?.contains("Don't contact again") == true)
        side.extras[item.id] = OutreachExtra(embargo: true)
        #expect(Outreach.sendBlock(for: item, side: side, unreadable: false, inReview: true)?.contains("embargo") == true)
        #expect(Outreach.sendBlock(for: item, side: side, unreadable: false, inReview: false) == nil)
    }

    @Test func backupsAreLookedAtHourlyAndOnANewDay() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(AppModel.backupLookDue(nil, today: "2026-12-25", now: now))
        #expect(!AppModel.backupLookDue(("2026-12-25", now), today: "2026-12-25", now: now.addingTimeInterval(20)))
        #expect(AppModel.backupLookDue(("2026-12-25", now), today: "2026-12-25", now: now.addingTimeInterval(3600)))
        #expect(AppModel.backupLookDue(("2026-12-25", now), today: "2026-12-26", now: now.addingTimeInterval(20)))
    }
}
