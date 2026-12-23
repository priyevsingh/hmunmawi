import CryptoKit
import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

@MainActor
@Suite(.serialized) struct ReleaseSubscribersAppTests {
    private func makeContext() async throws -> (dir: URL, subscribers: ReleaseSubscribers, store: Store, model: AppModel) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-rel-sub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let subURL = dir.appending(path: ReleaseSubscribersStore.fileName)
        let subscribers = ReleaseSubscribers(url: subURL)
        let store = try Store(path: ":memory:")
        let model = AppModel(supportDirectory: dir, runsEngine: false)
        await model.attachTestStore(store)
        return (dir, subscribers, store, model)
    }

    private func ingestRelease(
        store: Store,
        app: String,
        version: String,
        whatsNew: String = "Performance improvements and bug fixes.",
        occurredAt: Millis,
        tag: String
    ) async throws {
        _ = try await store.ingest(
            Event(
                source: "appstoreconnect",
                kind: "app.snapshot",
                app: app,
                payload: .object(["version": .string(version)]),
                occurredAt: occurredAt,
                dedupeKey: "app-\(app)-\(version)-\(tag)"
            ),
            rules: []
        )
        _ = try await store.ingest(
            Event(
                source: "appstoreconnect",
                kind: "release.snapshot",
                app: app,
                payload: .object([
                    "live": .bool(true),
                    "live_version": .string(version),
                    "whats_new": .string(whatsNew),
                ]),
                occurredAt: occurredAt,
                dedupeKey: "rel-\(app)-\(version)-\(tag)"
            ),
            rules: []
        )
    }

    @Test func releaseDetectionPatchGateAutoDraftDedupeAndAgentApprovalRefusal() async throws {
        let prevProject = ProjectStore.shared.selectedID
        let prevAllowed = UserDefaults.standard.stringArray(forKey: "HMAgentPolicy")
        let prevSmart = UserDefaults.standard.bool(forKey: "HMAgentSmartAutopilot")
        let prevTrustUntil = UserDefaults.standard.object(forKey: "HMAgentFullTrustUntil")
        let prevPerAgent = UserDefaults.standard.data(forKey: "HMAgentPolicyPerAgent")
        let prevSig = UserDefaults.standard.string(forKey: "HMAgentPolicySig")
        defer {
            ProjectStore.shared.selectedID = prevProject
            if let prevAllowed { UserDefaults.standard.set(prevAllowed, forKey: "HMAgentPolicy") } else { UserDefaults.standard.removeObject(forKey: "HMAgentPolicy") }
            UserDefaults.standard.set(prevSmart, forKey: "HMAgentSmartAutopilot")
            if let prevTrustUntil { UserDefaults.standard.set(prevTrustUntil, forKey: "HMAgentFullTrustUntil") } else { UserDefaults.standard.removeObject(forKey: "HMAgentFullTrustUntil") }
            if let prevPerAgent { UserDefaults.standard.set(prevPerAgent, forKey: "HMAgentPolicyPerAgent") } else { UserDefaults.standard.removeObject(forKey: "HMAgentPolicyPerAgent") }
            if let prevSig { UserDefaults.standard.set(prevSig, forKey: "HMAgentPolicySig") } else { UserDefaults.standard.removeObject(forKey: "HMAgentPolicySig") }
            AgentPolicy.shared.set(.decisions, false)
            AgentPolicy.shared.setFullTrust(for: 0)
        }
        ProjectStore.shared.selectedID = nil
        // No update note is drafted before the owner's sign-off is filled in.
        let prevSignOff = UserDefaults.standard.string(forKey: MailSender.signOffKey)
        UserDefaults.standard.set("Sam, example.com", forKey: MailSender.signOffKey)
        defer { UserDefaults.standard.set(prevSignOff, forKey: MailSender.signOffKey) }

        let ctx = try await makeContext()
        defer { try? FileManager.default.removeItem(at: ctx.dir) }

        ctx.subscribers.importCSV("Alex <alex@example.com>", defaultApps: ["Pulse Diary"])
        let t0 = Millis(Date.now.timeIntervalSince1970 * 1000) - 60_000

        // 1. First run baselines existing version with 0 drafts queued.
        try await ingestRelease(store: ctx.store, app: "Pulse Diary", version: "4.1.9", occurredAt: t0, tag: "t0")
        await ctx.model.refresh()

        let baseline = await ctx.subscribers.checkNewReleases(model: ctx.model)
        #expect(baseline.isEmpty)
        #expect(ctx.subscribers.book.notifiedVersions["Pulse Diary"] == "4.1.9")
        #expect(ctx.model.waiting.isEmpty)

        // 2. Patch transition 4.1.9 -> 4.1.10 does NOT draft when allowPatchUpdates == false.
        try await ingestRelease(store: ctx.store, app: "Pulse Diary", version: "4.1.10", occurredAt: t0 + 10_000, tag: "t1")
        await ctx.model.refresh()

        let patchBlocked = await ctx.subscribers.checkNewReleases(model: ctx.model)
        #expect(patchBlocked.isEmpty)
        #expect(ctx.subscribers.book.notifiedVersions["Pulse Diary"] == "4.1.10")
        #expect(ctx.model.waiting.isEmpty)

        // 3. Minor transition 4.1.10 -> 4.2.0 auto-drafts ONE release.notify waiting job, no duplicates on repeat.
        try await ingestRelease(store: ctx.store, app: "Pulse Diary", version: "4.2.0", occurredAt: t0 + 20_000, tag: "t2")
        await ctx.model.refresh()

        let minorDrafts = await ctx.subscribers.checkNewReleases(model: ctx.model)
        #expect(minorDrafts.count == 1)
        #expect(minorDrafts[0].app == "Pulse Diary")
        #expect(minorDrafts[0].version == "4.2.0")
        #expect(minorDrafts[0].recipients == 1)

        #expect(ctx.model.waiting.count == 1)
        let waiting = try #require(ctx.model.waiting.first)
        #expect(waiting.job.id == minorDrafts[0].jobID)
        #expect(waiting.job.kind == "release.notify")
        #expect(waiting.job.state == .waitingApproval)
        #expect(waiting.job.payload[path: "app"]?.string == "Pulse Diary")
        #expect(waiting.job.payload[path: "version"]?.string == "4.2.0")

        let repeatCheck = await ctx.subscribers.checkNewReleases(model: ctx.model)
        #expect(repeatCheck.isEmpty)
        let repeatDraft = await ctx.subscribers.draftNotification(app: "Pulse Diary", version: "4.2.0", model: ctx.model)
        #expect(!repeatDraft.ok)
        #expect(repeatDraft.jobID == waiting.job.id)
        #expect(ctx.model.waiting.count == 1)

        // 4. AgentBridge.shared.handle("approve", ...) refuses release.notify even with .decisions + Full Autopilot.
        AgentBridge.shared.start(model: ctx.model)
        let key = SymmetricKey(size: .bits256)
        AgentPolicy.shared.signCurrent(key)
        AgentPolicy.shared.set(.decisions, true)
        AgentPolicy.shared.setFullTrust(for: 3600)

        let approveReply = await AgentBridge.shared.handle(
            "approve",
            ["id": "\(waiting.job.id)"],
            agent: "Test Bot",
            reason: "Auto-approve release notify"
        )
        #expect(approveReply["ok"] as? Bool == false)
        #expect((approveReply["error"] as? String)?.contains("Only the owner can approve") == true)
        #expect(ctx.model.waiting.count == 1)
    }

    @Test func patchTransitionDraftsWhenAllowPatchUpdatesIsEnabled() async throws {
        let prevProject = ProjectStore.shared.selectedID
        let prevSignOff = UserDefaults.standard.string(forKey: MailSender.signOffKey)
        UserDefaults.standard.removeObject(forKey: MailSender.signOffKey)
        defer { ProjectStore.shared.selectedID = prevProject; UserDefaults.standard.set(prevSignOff, forKey: MailSender.signOffKey) }
        ProjectStore.shared.selectedID = nil

        let ctx = try await makeContext()
        defer { try? FileManager.default.removeItem(at: ctx.dir) }

        ctx.subscribers.importCSV("Alex <alex@example.com>", defaultApps: ["Pulse Diary"])
        ctx.subscribers.setConfig(ReleaseNotifyAppConfig(allowPatchUpdates: true, autoDraftOnRelease: true), forApp: "Pulse Diary")

        let t0 = Millis(Date.now.timeIntervalSince1970 * 1000) - 60_000
        try await ingestRelease(store: ctx.store, app: "Pulse Diary", version: "4.1.9", occurredAt: t0, tag: "p0")
        await ctx.model.refresh()

        let baseline = await ctx.subscribers.checkNewReleases(model: ctx.model)
        #expect(baseline.isEmpty)

        try await ingestRelease(store: ctx.store, app: "Pulse Diary", version: "4.1.10", occurredAt: t0 + 10_000, tag: "p1")
        await ctx.model.refresh()

        // No sign-off yet: nothing is drafted, and the release isn't written off, so its note comes once there is one.
        #expect(await ctx.subscribers.checkNewReleases(model: ctx.model).isEmpty)
        #expect(ctx.subscribers.book.notifiedVersions["Pulse Diary"] == "4.1.9")
        UserDefaults.standard.set("Sam, example.com", forKey: MailSender.signOffKey)

        let patchDrafts = await ctx.subscribers.checkNewReleases(model: ctx.model)
        #expect(patchDrafts.count == 1)
        #expect(patchDrafts[0].app == "Pulse Diary")
        #expect(patchDrafts[0].version == "4.1.10")
        #expect(ctx.model.waiting.count == 1)
        #expect(ctx.model.waiting.first?.job.kind == "release.notify")
        #expect(ctx.model.waiting.first?.job.state == .waitingApproval)
    }

    @Test func processMailEventsAndUndoMailAction() async throws {
        let ctx = try await makeContext()
        defer { try? FileManager.default.removeItem(at: ctx.dir) }

        ctx.subscribers.importCSV("Reader <reader@example.com>", defaultApps: ["Pulse Diary"])
        #expect(ctx.subscribers.activeCount(forApp: "Pulse Diary") == 1)

        let nowMs = Millis(Date.now.timeIntervalSince1970 * 1000)
        _ = try await ctx.store.ingest(
            Event(
                source: "mail",
                kind: "mail.seen",
                app: nil,
                payload: .object([
                    "id": .string("mail-unsub-100"),
                    "from": .string("Reader <reader@example.com>"),
                    "subject": .string("Re: Pulse Diary 4.2.0 is now available"),
                    "folder": .string("INBOX"),
                    "text": .string("Please unsubscribe me from future emails."),
                ]),
                occurredAt: nowMs,
                dedupeKey: "mail-unsub-100"
            ),
            rules: []
        )

        let applied = await ctx.subscribers.processMailEvents(model: ctx.model)
        #expect(applied.count == 1)
        let record = try #require(applied.first)
        #expect(record.kind == .unsubscribe)
        #expect(record.email == "reader@example.com")
        #expect(ctx.subscribers.activeCount(forApp: "Pulse Diary") == 0)

        // Repeat processing is a no-op.
        let secondPass = await ctx.subscribers.processMailEvents(model: ctx.model)
        #expect(secondPass.isEmpty)

        // Owner can undo cleanly.
        #expect(ctx.subscribers.undoMailAction(record))
        #expect(ctx.subscribers.activeCount(forApp: "Pulse Diary") == 1)
        #expect(ctx.subscribers.book.mailActions?.first?.undone == true)
        #expect(!ctx.subscribers.undoMailAction(record))
    }

    @Test func fetchWhatsNewReadsLiveWhatsNewFromReleaseSnapshot() async throws {
        let ctx = try await makeContext()
        defer { try? FileManager.default.removeItem(at: ctx.dir) }

        let nowMs = Millis(Date.now.timeIntervalSince1970 * 1000)
        _ = try await ctx.store.ingest(
            Event(
                source: "appstoreconnect",
                kind: "release.snapshot",
                app: "ExampleApp",
                payload: .object([
                    "live": .bool(true),
                    "live_version": .string("2.0.0"),
                    "live_whats_new": .string("Added live_whats_new correlation summary."),
                ]),
                occurredAt: nowMs,
                dedupeKey: "rel-live-wn"
            ),
            rules: []
        )
        await ctx.model.refresh()

        let notes = await ctx.subscribers.fetchWhatsNew(app: "ExampleApp", appID: nil, model: ctx.model)
        #expect(notes == "Added live_whats_new correlation summary.")
    }

    @Test func approveUsesSavedDraftEvenWhenPassedStaleJobValue() async throws {
        let prevSignOff = UserDefaults.standard.string(forKey: MailSender.signOffKey)
        UserDefaults.standard.set("Sam, example.com", forKey: MailSender.signOffKey)
        defer { UserDefaults.standard.set(prevSignOff, forKey: MailSender.signOffKey) }
        let ctx = try await makeContext()
        defer { try? FileManager.default.removeItem(at: ctx.dir) }

        _ = ctx.subscribers.importCSV("alex@example.com", defaultApps: ["ExampleApp"])
        let draft = await ctx.subscribers.draftNotification(
            app: "ExampleApp",
            version: "2.1.0",
            whatsNew: "- Clean release notes.",
            model: ctx.model
        )
        #expect(draft.ok)
        let staleJob = try #require(ctx.model.waiting.first?.job)
        #expect(staleJob.payload[path: "body"]?.string?.contains("20% off") == false)

        // User edits and saves the draft with a forbidden spam phrase (not present in staleJob).
        await ctx.model.updateReleaseNotifyDraft(
            staleJob,
            subject: "ACT NOW!",
            body: "Hi,\n\n20% off Lifetime — BUY NOW!\n"
        )
        let latest = try #require(ctx.model.waiting.first?.job)
        #expect(latest.payload[path: "body"]?.string?.contains("20% off Lifetime") == true)

        // Calling approve with the stale pre-edit Job value must resolve the latest saved payload.
        await ctx.model.approve(staleJob)
        #expect(ctx.model.jobErrors[staleJob.id]?.contains("Blocked:") == true)
    }

    @Test func individualSubsetDraftsAndOverrideLintPreflight() async throws {
        let prevSignOff = UserDefaults.standard.string(forKey: MailSender.signOffKey)
        UserDefaults.standard.set("Sam, example.com", forKey: MailSender.signOffKey)
        defer { UserDefaults.standard.set(prevSignOff, forKey: MailSender.signOffKey) }

        let ctx = try await makeContext()
        defer { try? FileManager.default.removeItem(at: ctx.dir) }

        _ = ctx.subscribers.importCSV("Alex <alex@example.com>, Bob <bob@example.org>, Carol <carol@example.net>", defaultApps: ["ExampleApp"])

        // 1. Non-overlapping individual drafts for the same app+version can coexist.
        let dAlex = await ctx.subscribers.draftNotification(app: "ExampleApp", version: "2.1.0", whatsNew: "- Bug fixes.", model: ctx.model, targetEmails: ["alex@example.com"])
        #expect(dAlex.ok)
        let dBob = await ctx.subscribers.draftNotification(app: "ExampleApp", version: "2.1.0", whatsNew: "- Bug fixes.", model: ctx.model, targetEmails: ["bob@example.org"])
        #expect(dBob.ok)
        #expect(ctx.model.waiting.count == 2)

        // Overlapping target draft is blocked.
        let overlap = await ctx.subscribers.draftNotification(app: "ExampleApp", version: "2.1.0", whatsNew: "- Bug fixes.", model: ctx.model, targetEmails: ["alex@example.com", "carol@example.net"])
        #expect(!overlap.ok)

        // Title shows recipient name for single-user draft.
        let alexAction = try #require(ctx.model.waiting.first { $0.job.id == dAlex.jobID })
        #expect(alexAction.title.contains("Alex"))

        // 2. Per-recipient override failing anti-spam lint blocks the job before sending and names the recipient.
        await ctx.model.updateReleaseNotifyDraft(
            alexAction.job,
            subject: alexAction.job.payload[path: "subject"]?.string ?? "ExampleApp 2.1.0 is now available",
            body: alexAction.job.payload[path: "body"]?.string ?? "",
            targetEmails: ["alex@example.com"],
            targetLabel: "Alex",
            overrides: ["alex@example.com": .init(subject: "ACT NOW!", body: "Hi Alex,\n\n20% off Lifetime — BUY NOW!\n")],
            recipientCount: 1
        )
        let res = await ctx.subscribers.sendBatchJob(alexAction.job, model: ctx.model)
        #expect(!res.ok)
        #expect(res.note.contains("Blocked for Alex"))

        // 3. Explicit single-user resend works after already sent (whereas default refuses).
        var updatedBook = ctx.subscribers.book
        ReleaseSubscribersStore.recordSent(book: &updatedBook, app: "ExampleApp", version: "2.2.0", email: "carol@example.net", today: "2026-12-23")
        ReleaseSubscribersStore.save(updatedBook, to: ctx.subscribers.url)
        ctx.subscribers.reload()
        let blockedResend = await ctx.subscribers.draftNotification(app: "ExampleApp", version: "2.2.0", whatsNew: "- Update.", model: ctx.model, targetEmails: ["carol@example.net"], allowResend: false)
        #expect(!blockedResend.ok)
        #expect(blockedResend.note.contains("already sent"))
        let allowedResend = await ctx.subscribers.draftNotification(app: "ExampleApp", version: "2.2.0", whatsNew: "- Update.", model: ctx.model, targetEmails: ["carol@example.net"], allowResend: true)
        #expect(allowedResend.ok)
    }

    @Test func zohoBodyReadsTheCurrentAndOlderResponseShapes() {
        let current = #"[1, {"mdata":{"FROM":"a@b.c","CONTENT":"<div>unsubscribe</div>"}}]"#
        #expect(ZohoSafariReader.extractZohoBody(current) == "<div>unsubscribe</div>")
        #expect(ZohoSafariReader.extractZohoBody(#"{"CONTENT":"old"}"#) == "old")
        #expect(ZohoSafariReader.extractZohoBody(#"{"DATA":{"CONTENT":"older"}}"#) == "older")
        #expect(ZohoSafariReader.extractZohoBody("plain text") == "plain text")
    }

    @Test func autoFillOnlyTakesKeysNamedForTheService() {
        func ref(_ f: String) -> SecretSourceRef { SecretSourceRef(path: "/tmp/x.env", kind: .envLine, field: f) }
        // 29 Nov 2026: ANTHROPIC_API_KEY was taken for a Vercel token and sent to api.vercel.com.
        #expect(!KeyFinder.autoSafe(addOn: "vercel", field: "apiToken", ref: ref("ANTHROPIC_API_KEY")))
        #expect(!KeyFinder.autoSafe(addOn: "vercel", field: "apiToken", ref: ref("SENTRY_AUTH_TOKEN")))
        #expect(KeyFinder.autoSafe(addOn: "vercel", field: "apiToken", ref: ref("VERCEL_TOKEN")))
        #expect(KeyFinder.autoSafe(addOn: "vercel", field: "githubToken", ref: ref("GITHUB_TOKEN")))
        #expect(KeyFinder.autoSafe(addOn: "vercel", field: "githubToken", ref: ref("GH_TOKEN")))
        #expect(!KeyFinder.autoSafe(addOn: "vercel", field: "githubToken", ref: ref("VERCEL_TOKEN")))
        #expect(KeyFinder.autoSafe(addOn: "vercel", field: "apiToken", ref: nil))
        #expect(KeyFinder.autoSafe(addOn: "cloudflare", field: "githubToken", ref: ref("GITHUB_TOKEN")))
        #expect(!KeyFinder.autoSafe(addOn: "cloudflare", field: "githubToken", ref: ref("CF_ANALYTICS_TOKEN")))
    }
}
