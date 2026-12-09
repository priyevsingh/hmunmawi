import CryptoKit
import Foundation
import HmunmawiProtocol
import Synchronization
import Testing
@testable import HmunmawiCore

/// 1.7.19: App Store stage alerts skip quiet hours (Mac, iMessage, ntfy); other alerts still wait.
@Suite struct StageAlertQuietHoursTests {
    static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    static func at(_ hour: Int) -> Date { utc.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: hour))! }
    static func ctx(hour: Int) -> NotificationPlanner.Context {
        NotificationPlanner.Context(prefs: NotifyPrefs(), now: at(hour), quiet: .standard, sentLastHour: 0, cap: 6,
                                    calendar: utc, money: { "₹\(Int($0))" })
    }
    static func stage(_ id: Int64, state: String) -> NotifyCandidate {
        NotifyCandidate.from(id: id, kind: ReleaseStage.stageKind, app: "Pocket Garden",
                             payload: .object(["state": .string(state), "title": .string("Pocket Garden 2.0 is live on the App Store")]),
                             amount: nil, text: "", isSample: false)!
    }

    @Test func onlyStageKindsBypass() {
        #expect(ReleaseStage.bypassesQuietHours(kind: "release.stage"))
        #expect(ReleaseStage.bypassesQuietHours(kind: "release.rejected"))
        #expect(!ReleaseStage.bypassesQuietHours(kind: "revenue.purchase"))
        #expect(!ReleaseStage.bypassesQuietHours(kind: "review.new"))
        #expect(!ReleaseStage.bypassesQuietHours(kind: "ci.build"))
    }

    @Test func macStageBannerGoesOutDuringQuietHoursOthersWait() {
        let live = Self.stage(1, state: "READY_FOR_DISTRIBUTION")
        #expect(live.bypassQuiet == true && !live.urgent)
        let sale = NotifyCandidate(id: 2, kind: .purchase, app: "Pocket Garden", amount: 300, text: "Weekly")
        let r = NotificationPlanner.plan([live, sale], Self.ctx(hour: 2))   // 02:00, inside 22-07
        #expect(r.send.count == 1)
        #expect(r.send.first?.eventIDs == [1])
        #expect(r.send.first.map { ($0.title + $0.body).contains("live") } == true)
        #expect(r.later.map(\.id) == [2])
        // Daytime: both go.
        #expect(NotificationPlanner.plan([live, sale], Self.ctx(hour: 12)).send.count == 2)
    }

    @Test func stageBannerStillRespectsSwitchesAndPause() {
        var prefs = NotifyPrefs(); prefs.kinds.remove(.build)
        var c = Self.ctx(hour: 2); c.prefs = prefs
        #expect(NotificationPlanner.plan([Self.stage(1, state: "IN_REVIEW")], c).dropped == [1])
        var p = Self.ctx(hour: 2); p.pausedUntil = Self.at(5)
        #expect(NotificationPlanner.plan([Self.stage(1, state: "IN_REVIEW")], p).dropped == [1])
    }

    @Test func heldCandidateWithoutTheNewFieldStillDecodes() throws {
        let old = #"{"id":3,"kind":"purchase","text":"Weekly","urgent":false,"isSample":false,"page":"today"}"#
        let c = try JSONDecoder().decode(NotifyCandidate.self, from: Data(old.utf8))
        #expect(c.bypassQuiet == nil)
    }

    @Test func phoneStageAlertIsNotParkedButSaleIs() async throws {
        let clock = TestClock()
        let store = try Store(path: ":memory:", now: { clock.now })
        await store.setQuietHours(QuietHours(enabled: true, startHour: 0, endHour: 23))
        let rules = StageAlertPrefs.rules(imessage: true, ntfy: true, prefs: StageAlertPrefs())
        let sale = Rule(id: "sale", when: "revenue.*", actions: [RuleAction(action: "notify", resource: "imessage")],
                        priority: 2, cooldownSeconds: 0, approval: .auto, dryRun: false)
        let live = Event(source: "appstoreconnect", kind: ReleaseStage.stageKind, app: "Pocket Garden",
                         payload: .object(["state": .string("READY_FOR_DISTRIBUTION"), "version": .string("2.0")]),
                         occurredAt: clock.now, dedupeKey: "stage-live")
        let r1 = try await store.ingest(live, rules: rules + [sale])
        #expect(r1.jobIDs.count == 2)   // iMessage and ntfy
        let purchase = Event(source: "t", kind: "revenue.purchase", app: "Pocket Garden", payload: .object([:]),
                             occurredAt: clock.now, dedupeKey: "p1")
        #expect(try await store.ingest(purchase, rules: rules + [sale]).jobIDs.count == 1)
        var claimed: [String] = []
        while let j = try await store.claimNext(owner: "t") {
            claimed.append(j.ruleID ?? "")
            try await store.complete(j.id)
        }
        #expect(claimed.sorted() == ["tpl-release-live", "tpl-release-live"])   // the sale waits for quiet hours to end
    }
}

/// 1.7.19: the App Store Connect webhook secret follows the worker's secret; pings are verified; failures show.
@Suite struct AscWebhookSyncTests {
    static let address = "https://hooks.example.workers.dev/asc"
    static let creds = AscWebhookSync.Credentials(keyID: "KEY123", issuerID: "issuer-1",
                                                  privateKey: P256.Signing.PrivateKey().pemRepresentation)

    final class Fake: Sendable {
        let log = Mutex<[String]>([])
        let bodies = Mutex<[String]>([])
        let failPatch: Set<String>
        /// States of each webhook's successive pings ("w1": ["FAILED", "SUCCEEDED"]); default SUCCEEDED.
        let deliveryState: [String: [String]]
        /// Deliveries already there before any ping (an old failure must not count for a new ping).
        let old: [String: String]
        let pings = Mutex<[String: Int]>([:])
        init(failPatch: Set<String> = [], deliveryState: [String: [String]] = [:], old: [String: String] = [:]) {
            self.failPatch = failPatch; self.deliveryState = deliveryState; self.old = old
        }
        func handle(_ r: URLRequest) -> (Data, Int) {
            let path = r.url!.path, method = r.httpMethod ?? "GET"
            log.withLock { $0.append("\(method) \(path)") }
            if let b = r.httpBody { bodies.withLock { $0.append(String(decoding: b, as: UTF8.self)) } }
            #expect(r.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            func json(_ o: Any, _ s: Int = 200) -> (Data, Int) { (try! JSONSerialization.data(withJSONObject: o), s) }
            switch (method, path) {
            case ("GET", "/v1/apps"):
                return json(["data": [["id": "1", "attributes": ["name": "Pocket Garden"]],
                                      ["id": "2", "attributes": ["name": "Tide Log"]],
                                      ["id": "3", "attributes": ["name": "No Hooks"]]]])
            case ("GET", "/v1/apps/1/webhooks"):
                return json(["data": [["id": "w1", "attributes": ["url": AscWebhookSyncTests.address]],
                                      ["id": "other", "attributes": ["url": "https://elsewhere.example.com/hook"]]]])
            case ("GET", "/v1/apps/2/webhooks"):
                return json(["data": [["id": "w2", "attributes": ["url": AscWebhookSyncTests.address + "/"]]]])
            case ("GET", "/v1/apps/3/webhooks"):
                return json(["data": []])
            case ("PATCH", let p) where p.hasPrefix("/v1/webhooks/"):
                let id = String(p.dropFirst("/v1/webhooks/".count))
                return failPatch.contains(id) ? json(["errors": [["title": "Forbidden"]]], 403) : json(["data": ["id": id]])
            case ("POST", "/v1/webhookPings"):
                let body = String(decoding: r.httpBody ?? Data(), as: UTF8.self)
                let id = ["w1", "w2"].first { body.contains("\"\($0)\"") } ?? "?"
                pings.withLock { $0[id, default: 0] += 1 }
                return json(["data": ["id": "ping"]], 201)
            case ("GET", let p) where p.hasSuffix("/deliveries"):
                let id = String(p.split(separator: "/")[2])
                let n = pings.withLock { $0[id] ?? 0 }
                var items: [[String: Any]] = old[id].map { [["id": "\(id)-old", "attributes": ["createdDate": "2026-12-02T00:00:00Z", "deliveryState": $0]]] } ?? []
                for k in 0..<n {
                    let states = deliveryState[id] ?? []
                    let state = k < states.count ? states[k] : (states.last ?? "SUCCEEDED")
                    items.append(["id": "\(id)-\(k)", "attributes": ["createdDate": "2026-12-02T00:0\(k + 1):00Z", "deliveryState": state,
                                                                 "response": ["httpStatusCode": state == "FAILED" ? 401 : 200]]])
                }
                return json(["data": items])
            default:
                return json(["errors": [["title": "Not Found"]]], 404)
            }
        }
    }

    static func sync(_ fake: Fake) -> AscWebhookSync {
        AscWebhookSync(credentials: creds, address: address, transport: { fake.handle($0) }, sleep: { _ in })
    }

    @Test func patchesPingsAndVerifiesOnlyMatchingWebhooks() async {
        let fake = Fake()
        let r = await Self.sync(fake).sync(secret: "s3cret-value", waitSeconds: 10)
        #expect(r.ok)
        #expect(r.rows.map(\.webhookID) == ["w1", "w2"])
        #expect(r.rows.allSatisfy { $0.patched == true && $0.pinged == true && $0.delivery == "SUCCEEDED" })
        let log = fake.log.withLock { $0 }
        #expect(log.contains("PATCH /v1/webhooks/w1") && log.contains("PATCH /v1/webhooks/w2"))
        #expect(!log.contains("PATCH /v1/webhooks/other"))
        #expect(log.filter { $0 == "POST /v1/webhookPings" }.count == 2)
        // The secret travels only in the PATCH body and never into the report.
        let bodies = fake.bodies.withLock { $0 }
        #expect(bodies.filter { $0.contains("s3cret-value") }.count == 2)
        let saved = String(decoding: try! JSONEncoder().encode(r), as: UTF8.self)
        #expect(!saved.contains("s3cret-value"))
        #expect(!r.problems.joined().contains("s3cret-value"))
    }

    @Test func failedPatchOrDeliveryIsAProblem() async {
        let fake = Fake(failPatch: ["w1"], deliveryState: ["w2": ["FAILED"]])
        let r = await Self.sync(fake).sync(secret: "x", waitSeconds: 10)
        #expect(!r.ok)
        #expect(r.rows[0].patched == false && r.rows[0].pinged == nil)
        #expect(r.rows[0].problem?.contains("HTTP 403") == true)
        #expect(r.rows[1].delivery == "FAILED" && r.rows[1].problem != nil)
        #expect(r.problems.count == 2 && r.problems[0].hasPrefix("Pocket Garden:"))
        let log = fake.log.withLock { $0 }
        #expect(r.rows[1].problem?.contains("HTTP 401") == true)
        #expect(log.filter { $0 == "POST /v1/webhookPings" }.count == 2)   // w2 twice (one retry), none after a failed PATCH
    }

    @Test func pendingDeliveryTimesOutAsAProblem() async {
        let r = await Self.sync(Fake(deliveryState: ["w1": ["PENDING"]])).sync(secret: "x", waitSeconds: 10)
        #expect(r.rows[0].problem?.contains("not delivered") == true)
        #expect(r.rows[1].ok)
    }

    @Test func noMatchingWebhookIsAProblem() async {
        let fake = Fake()
        let s = AscWebhookSync(credentials: Self.creds, address: "https://nothing.example.com/asc",
                               transport: { fake.handle($0) }, sleep: { _ in })
        let r = await s.sync(secret: "x")
        #expect(!r.ok && r.rows.isEmpty && r.problem != nil)
    }

    @Test func driftFlagsNewestFailedDeliveryWithoutWriting() async {
        let fake = Fake(old: ["w1": "SUCCEEDED", "w2": "FAILED"])
        let r = await Self.sync(fake).drift()
        #expect(r.mode == .drift)
        #expect(r.rows[0].ok && !r.rows[1].ok)
        let log = fake.log.withLock { $0 }
        #expect(!log.contains { $0.hasPrefix("PATCH") || $0.hasPrefix("POST") })
    }

    @Test func refusedPingRightAfterASecretChangeIsRetriedOnce() async {
        let fake = Fake(deliveryState: ["w1": ["FAILED", "SUCCEEDED"]])
        let r = await Self.sync(fake).sync(secret: "x", waitSeconds: 10)
        #expect(r.ok)
        #expect(fake.pings.withLock { $0 } == ["w1": 2, "w2": 1])
    }

    @Test func anOldFailedDeliveryDoesNotCountForANewPing() async {
        let r = await Self.sync(Fake(old: ["w1": "FAILED", "w2": "FAILED"])).sync(secret: "x", waitSeconds: 10)
        #expect(r.ok)
        #expect(r.rows.allSatisfy { $0.delivery == "SUCCEEDED" })
    }

    @Test func driftIsDueDaily() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(AscWebhookSync.driftDue(last: nil, now: now))
        #expect(!AscWebhookSync.driftDue(last: now.addingTimeInterval(-3600), now: now))
        #expect(AscWebhookSync.driftDue(last: now.addingTimeInterval(-86_401), now: now))
        // Failed checks retry after 1 hour instead of locking out for 24 hours.
        #expect(!AscWebhookSync.driftDue(last: now.addingTimeInterval(-1800), lastOK: false, now: now))
        #expect(AscWebhookSync.driftDue(last: now.addingTimeInterval(-3601), lastOK: false, now: now))
        #expect(!AscWebhookSync.driftDue(last: now.addingTimeInterval(-3601), lastOK: true, now: now))
    }

    @Test func recoveryClassifiesAndBoundsRetries() async {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let okReport = AscWebhookSync.Report(mode: .drift, at: now, rows: [
            AscWebhookSync.Row(app: "App", appID: "1", webhookID: "w1", delivery: "SUCCEEDED"),
        ])
        let transientReport = AscWebhookSync.Report(mode: .drift, at: now, rows: [],
                                                    problem: "App Store Connect webhooks: HTTP 401, Authentication credentials are missing or invalid.")
        let permanentReport = AscWebhookSync.Report(mode: .drift, at: now, rows: [],
                                                    problem: "No App Store Connect webhook points at \(Self.address)")
        let failedDeliveryReport = AscWebhookSync.Report(mode: .drift, at: now, rows: [
            AscWebhookSync.Row(app: "App", appID: "1", webhookID: "w1", delivery: "FAILED", problem: "newest delivery failed (HTTP 401)"),
        ])
        let syncedReport = AscWebhookSync.Report(mode: .sync, at: now, rows: [
            AscWebhookSync.Row(app: "App", appID: "1", webhookID: "w1", patched: true, pinged: true, delivery: "SUCCEEDED"),
        ])

        #expect(AscWebhookSync.classify(okReport) == nil)
        #expect(AscWebhookSync.classify(transientReport) == .transient)
        #expect(AscWebhookSync.classify(permanentReport) == .permanent)
        #expect(AscWebhookSync.classify(failedDeliveryReport) == .deliveryFailed)

        // 1. Transient error that clears on confirmation re-check -> heals without calling sync().
        let driftCount1 = Mutex(0), syncCount1 = Mutex(0)
        let out1 = await AscWebhookSync.runDriftWithRecovery(
            drift: { driftCount1.withLock { $0 += 1; return $0 == 1 ? transientReport : okReport } },
            sync: { syncCount1.withLock { $0 += 1 }; return syncedReport },
            autoSyncDue: true, sleep: { _ in }
        )
        #expect(out1.report.ok && out1.healed && !out1.didAutoSync)
        #expect(driftCount1.withLock { $0 } == 2 && syncCount1.withLock { $0 } == 0)

        // 2. Persistent 401 -> bounded to 2 drift checks total, zero syncs.
        let driftCount2 = Mutex(0), syncCount2 = Mutex(0)
        let out2 = await AscWebhookSync.runDriftWithRecovery(
            drift: { driftCount2.withLock { $0 += 1 }; return transientReport },
            sync: { syncCount2.withLock { $0 += 1 }; return syncedReport },
            autoSyncDue: true, sleep: { _ in }
        )
        #expect(!out2.report.ok && !out2.healed && !out2.didAutoSync)
        #expect(driftCount2.withLock { $0 } == 2 && syncCount2.withLock { $0 } == 0)

        // 3. Failed delivery with autoSyncDue -> runs sync once and heals.
        let driftCount3 = Mutex(0), syncCount3 = Mutex(0)
        let out3 = await AscWebhookSync.runDriftWithRecovery(
            drift: { driftCount3.withLock { $0 += 1 }; return failedDeliveryReport },
            sync: { syncCount3.withLock { $0 += 1 }; return syncedReport },
            autoSyncDue: true, sleep: { _ in }
        )
        #expect(out3.report.ok && out3.healed && out3.didAutoSync)
        #expect(driftCount3.withLock { $0 } == 1 && syncCount3.withLock { $0 } == 1)

        // 4. Failed delivery with autoSyncDue == false -> respects 24h sync cap.
        let syncCount4 = Mutex(0)
        let out4 = await AscWebhookSync.runDriftWithRecovery(
            drift: { failedDeliveryReport },
            sync: { syncCount4.withLock { $0 += 1 }; return syncedReport },
            autoSyncDue: false, sleep: { _ in }
        )
        #expect(!out4.report.ok && !out4.didAutoSync && syncCount4.withLock { $0 } == 0)

        // 5. Permanent config problem -> 0 retries, 0 syncs.
        let driftCount5 = Mutex(0), syncCount5 = Mutex(0)
        let out5 = await AscWebhookSync.runDriftWithRecovery(
            drift: { driftCount5.withLock { $0 += 1 }; return permanentReport },
            sync: { syncCount5.withLock { $0 += 1 }; return syncedReport },
            autoSyncDue: true, sleep: { _ in }
        )
        #expect(!out5.report.ok && driftCount5.withLock { $0 } == 1 && syncCount5.withLock { $0 } == 0)
    }

    @Test func requestBodies() throws {
        let patch = AscWebhookSync.patchBody(id: "w1", secret: "abc")
        let data = try #require(patch["data"] as? [String: Any])
        #expect(data["type"] as? String == "webhooks" && data["id"] as? String == "w1")
        #expect((data["attributes"] as? [String: Any])?["secret"] as? String == "abc")
        let ping = try #require(AscWebhookSync.pingBody(id: "w1")["data"] as? [String: Any])
        #expect(ping["type"] as? String == "webhookPings")
    }
}

/// The webhook secret is permanent: made once on first setup, reused by every deploy, Update worker and sync.
@Suite struct PermanentWebhookSecretTests {
    final class Box: @unchecked Sendable {
        var value: String?; var unreadable = false; var saves = 0
        func read() -> PermanentWebhookSecret.Read { unreadable ? .unreadable : value.map { .value($0) } ?? .missing }
        func save(_ s: String) throws { guard value == nil else { throw CancellationError() }; value = s; saves += 1 }
    }

    @Test func existingSecretIsReusedOnEveryUpdateWorkerAndRedeploy() {
        let box = Box(); box.value = "existing-secret"
        // Setup, Update worker, an automatic redeploy, a webhook sync: always the same value, never a write.
        let values = (0..<5).map { _ in PermanentWebhookSecret.obtain(read: box.read, save: box.save) }
        #expect(values.allSatisfy { $0 == "existing-secret" })
        #expect(box.saves == 0)
    }

    @Test func madeOnlyOnFirstSetupThenKept() {
        let box = Box()
        let first = PermanentWebhookSecret.obtain(read: box.read, save: box.save)
        let again = PermanentWebhookSecret.obtain(read: box.read, save: box.save)
        #expect(first != nil && first == again)
        #expect(box.saves == 1)
        #expect((first ?? "").count >= 32)
    }

    @Test func unreadableKeychainNeverMakesANewSecret() {
        let box = Box(); box.value = "existing-secret"; box.unreadable = true
        #expect(PermanentWebhookSecret.obtain(read: box.read, save: box.save) == nil)
        #expect(box.saves == 0 && box.value == "existing-secret")
        #expect(PermanentWebhookSecret.decide(.unreadable) == .refuse)
        #expect(PermanentWebhookSecret.decide(.value("")) == .refuse)
    }
}
