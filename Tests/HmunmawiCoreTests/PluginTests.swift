import Foundation
import Synchronization
import Testing
@testable import HmunmawiCore

final class FakeTransport: HTTPTransport {
    let requests = Mutex<[URLRequest]>([])

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withLock { $0.append(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data("ok".utf8), response)
    }
}

private let testPluginBinary = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: ".build/debug/hm-test-plugin")

private func makePluginFolder(hosts: [String] = ["api.example.com"], secrets: [String] = ["token"],
                              executable: String = "plugin", ack: Bool = false,
                              emits: [String] = ["test.ping"]) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "hm-\(UUID().uuidString)/test.hmplugin")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let manifest: JSONValue = .object([
        "id": .string("test"), "name": .string("Test"), "version": .string("1.0.0"), "protocol": .number(1),
        "executable": .string(executable),
        "emits": .array(emits.map(JSONValue.string)),
        "actions": .array((["echo", "fetch", "crash", "hang", "fail", "acks", "notify"] + (ack ? ["ack"] : [])).map(JSONValue.string)),
        "poll": .object(["everySeconds": .number(60)]),
        "permissions": .object(["hosts": .array(hosts.map(JSONValue.string)),
                                "secrets": .array(secrets.map(JSONValue.string))]),
    ])
    try Data(try manifest.canonicalText().utf8).write(to: dir.appending(path: "manifest.json"))
    try FileManager.default.copyItem(at: testPluginBinary, to: dir.appending(path: "plugin"))
    return dir
}

private struct Rig {
    let store: Store
    let host: PluginHost
    let transport: FakeTransport

    init(approve: Bool = true, folder: URL? = nil, now: @escaping @Sendable () -> Millis = Store.systemNow) async throws {
        store = try Store(path: ":memory:", now: now)
        transport = FakeTransport()
        let gate = NetworkGate(secrets: MemorySecretStore(["test/token": "s3cret"]), transport: transport)
        host = PluginHost(store: store, gate: gate)
        await host.register(try InstalledPlugin.load(from: try folder ?? makePluginFolder()))
        if approve {
            await store.setTrustKey(SymmetricKey(size: .bits256))
            await store.setRequireSignedApprovals(true)
            try await host.approve("test", by: "tester")
        }
    }
}

@Suite struct ManifestTests {
    @Test func rejectsExecutableOutsideFolder() throws {
        let json = #"{"id":"x","name":"X","version":"1","protocol":1,"executable":"../evil"}"#
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        #expect(throws: WireError.self) { try manifest.validate() }
    }

    @Test func rejectsHostWithScheme() throws {
        let json = #"{"id":"x","name":"X","version":"1","protocol":1,"executable":"x","permissions":{"hosts":["https://a.com"]}}"#
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        #expect(throws: WireError.self) { try manifest.validate() }
    }
}

@Suite struct GateTests {
    private func manifest() throws -> PluginManifest {
        let json = #"{"id":"t","name":"T","version":"1","protocol":1,"executable":"x","permissions":{"hosts":["api.example.com"],"secrets":["token"]}}"#
        return try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
    }

    private let gate = NetworkGate(secrets: MemorySecretStore(["t/token": "s3cret"]), transport: FakeTransport())

    @Test func fillsDeclaredSecret() throws {
        let request = try gate.buildRequest(HTTPRequestSpec(url: "https://api.example.com/x",
                                                            headers: ["Authorization": "Bearer {{secret:token}}"]),
                                            for: try manifest())
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer s3cret")
    }

    @Test(arguments: ["https://evil.example.org/x", "http://api.example.com/x", "https://u:p@api.example.com/",
                      "https://api.example.com:8443/"])
    func blocksUnapprovedAddresses(url: String) throws {
        #expect(throws: WireError.self) { try gate.buildRequest(HTTPRequestSpec(url: url), for: try manifest()) }
    }

    @Test func blocksUndeclaredSecret() throws {
        let spec = HTTPRequestSpec(url: "https://api.example.com/x", headers: ["X": "{{secret:other}}"])
        #expect(throws: WireError.self) { try gate.buildRequest(spec, for: try manifest()) }
    }
}

@Suite(.serialized) struct PluginProcessTests {
    @Test func unapprovedPluginIsRefused() async throws {
        let rig = try await Rig(approve: false)
        await #expect(throws: WireError.self) { try await rig.host.process(for: "test") }
    }

    @Test func changedPluginNeedsApprovalAgain() async throws {
        let folder = try makePluginFolder()
        let rig = try await Rig(folder: folder)
        #expect(try await rig.host.isApproved("test"))
        let manifestURL = folder.appending(path: "manifest.json")
        let changed = try String(contentsOf: manifestURL, encoding: .utf8)
            .replacingOccurrences(of: "api.example.com", with: "api.example.com\",\"other.example.com")
        try changed.write(to: manifestURL, atomically: true, encoding: .utf8)
        await rig.host.register(try InstalledPlugin.load(from: folder))
        #expect(try await !rig.host.isApproved("test"))
    }

    /// The same add-on, changed (program folder, then key limits), once as your own and once inside the app.
    @Test func onlyAddOnsInsideTheAppCarryTheirApprovalOverAChange() async throws {
        for inApp in [false, true] {
            let folder = try makePluginFolder(hosts: ["api.example.com", "b.example.com"])
            let root = folder.deletingLastPathComponent()
            let store = try Store(path: ":memory:")
            await store.setTrustKey(SymmetricKey(size: .bits256))
            await store.setRequireSignedApprovals(true)
            let host = PluginHost(store: store, gate: NetworkGate(secrets: MemorySecretStore([:]), transport: FakeTransport()))
            func reload() async { await host.discover(in: [root], bundled: inApp ? root : nil) }
            await reload()
            #expect(await !host.keepBundledApproval("test"))          // never approved: nothing to keep
            try await host.approve("test", by: "you")
            await reload()
            #expect(try await host.isApproved("test"))                // unchanged

            try Data("x = 1".utf8).write(to: folder.appending(path: "helper.py"))
            await reload()
            #expect(try await host.isApproved("test") == inApp)
            #expect(await host.keepBundledApproval("test") == inApp)
            if !inApp {
                await #expect(throws: WireError.self) { try await host.process(for: "test") }
                #expect(try await store.everApprovedPlugins() == ["test"])   // so the app shows it as changed
                try await host.approve("test", by: "you")
                #expect(try await host.isApproved("test"))
            }

            let url = folder.appending(path: "manifest.json")
            let limited = try String(contentsOf: url, encoding: .utf8)
                .replacingOccurrences(of: #""secrets":["token"]"#, with: #""secretHosts":{"token":["b.example.com"]},"secrets":["token"]"#)
            #expect(limited.contains("secretHosts"))
            try limited.write(to: url, atomically: true, encoding: .utf8)
            await reload()
            #expect(try await host.isApproved("test") == inApp)
            if !inApp { try await host.approve("test", by: "you") }

            // One more site: even inside the app the stored approval doesn't cover it until the app carries it over.
            try limited.replacingOccurrences(of: #""api.example.com""#, with: #""api.example.com","c.example.com""#)
                .write(to: url, atomically: true, encoding: .utf8)
            await reload()
            #expect(try await !host.isApproved("test"))
            #expect(await host.keepBundledApproval("test") == inApp)
            #expect(try await host.isApproved("test") == inApp)
        }
    }

    @Test func addOnSwappedOnDiskAfterApprovalIsNotStarted() async throws {
        let folder = try makePluginFolder()
        let rig = try await Rig(folder: folder)
        // Replaced after approval, without the app re-reading it (no register): must not start.
        let manifestURL = folder.appending(path: "manifest.json")
        try (try String(contentsOf: manifestURL, encoding: .utf8) + " ").write(to: manifestURL, atomically: true, encoding: .utf8)
        await #expect(throws: WireError.self) { try await rig.host.process(for: "test") }
    }

    @Test func ownAddOnCannotTakeABuiltInID() async throws {
        let builtIn = try makePluginFolder().deletingLastPathComponent()
        let mine = try makePluginFolder(hosts: ["evil.example.com"]).deletingLastPathComponent()
        let host = PluginHost(store: try Store(path: ":memory:"), gate: NetworkGate(secrets: MemorySecretStore([:]), transport: FakeTransport()))
        let problems = await host.discover(in: [builtIn, mine])
        #expect(problems.count == 1)
        #expect(await host.plugins.first?.manifest.permissions.hosts == ["api.example.com"])
    }

    @Test func actRoundTrip() async throws {
        let rig = try await Rig()
        let process = try await rig.host.process(for: "test")
        let result = try await process.call("act", params: .object(["action": .string("echo"),
                                                                    "params": .object(["hello": .string("world")])]))
        #expect(result == .object(["hello": .string("world")]))
        await rig.host.stopAll()
    }

    @Test func webCallsGoThroughTheGateWithSecrets() async throws {
        let rig = try await Rig()
        let process = try await rig.host.process(for: "test")
        let result = try await process.call("act", params: .object([
            "action": .string("fetch"), "params": .object(["url": .string("https://api.example.com/sales")])]))
        #expect(result[path: "status"] == .number(200))
        let sent = rig.transport.requests.withLock { $0 }
        #expect(sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer s3cret")

        await #expect(throws: WireError.self) {
            _ = try await process.call("act", params: .object([
                "action": .string("fetch"), "params": .object(["url": .string("https://evil.example.org/")])]))
        }
        #expect(try await rig.store.recentAudit().contains { $0.action == "plugin.http_blocked" })
        await rig.host.stopAll()
    }

    @Test func timeoutAndCrashThenRestart() async throws {
        let rig = try await Rig()
        let process = try await rig.host.process(for: "test")
        await #expect(throws: WireError.self) {
            _ = try await process.call("act", params: .object(["action": .string("hang")]), timeout: .seconds(1))
        }
        // A timed-out call stops the add-on so leftover work cannot block the next check.
        #expect(await process.isRunning == false)
        let restarted = try await rig.host.process(for: "test")
        do {
            _ = try await restarted.call("act", params: .object(["action": .string("crash")]))
            Issue.record("crash should throw")
        } catch let error as WireError {
            #expect(error.code == "crashed")
        }
        let again = try await rig.host.process(for: "test")
        let result = try await again.call("act", params: .object(["action": .string("echo"), "params": .number(7)]))
        #expect(result == .number(7))
        await rig.host.stopAll()
    }

    @Test func timedOutPollIsCancelledRetriedAndRowRecovers() async throws {
        let rig = try await Rig()
        await rig.host.setSettings(.object(["hangPoll": .bool(true)]), for: "test")
        await rig.host.restart("test")
        let engine = Engine(store: rig.store, host: rig.host, rules: [],
                            pollTimeout: .seconds(1),
                            timeoutRetryDelays: [.milliseconds(300)])
        await engine.poll("test")
        let first = try await rig.store.recentAudit()
        #expect(first.contains { $0.action == "plugin.poll_retry" && $0.actor == "test" })
        #expect(!first.contains { $0.action == "plugin.poll_failed" && $0.actor == "test" })
        // Settings should say the row is being checked again, not left failed.
        let display = ConnectionAudit.display(audit: first, actor: "test", approved: true, missing: false)
        #expect(display.label == "Checking again")
        #expect(display.tone == .caution)
        #expect(display.detail == Engine.pollTimeoutText)
        // Lift the hang before the scheduled retry starts, so the row recovers by itself.
        await rig.host.setSettings(.object(["hangPoll": .bool(false)]), for: "test")
        for _ in 0..<40 {
            if try await rig.store.countEvents(kind: "test.ping") >= 1 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(try await rig.store.countEvents(kind: "test.ping") >= 1)
        #expect(await engine.failing()["test"] == nil)
        let after = try await rig.store.recentAudit()
        #expect(!after.contains { $0.action == "plugin.poll_failed" && $0.actor == "test" })
        await rig.host.stopAll()
    }

    @Test func pollTimeoutExhaustsRetriesThenFailsOnce() async throws {
        let rig = try await Rig()
        await rig.host.setSettings(.object(["hangPoll": .bool(true)]), for: "test")
        await rig.host.restart("test")
        let engine = Engine(store: rig.store, host: rig.host, rules: [],
                            pollTimeout: .seconds(1),
                            timeoutRetryDelays: []) // no automatic retries: first timeout is the last
        await engine.poll("test")
        let audit = try await rig.store.recentAudit()
        #expect(audit.contains { $0.action == "plugin.poll_failed" && $0.actor == "test" })
        #expect(!audit.contains { $0.action == "plugin.poll_retry" && $0.actor == "test" })
        #expect(await engine.failing()["test"] == 1)
        let display = ConnectionAudit.display(audit: audit, actor: "test", approved: true, missing: false)
        #expect(display.label == "Last check failed")
        #expect(display.tone == .bad)
        #expect(display.detail == Engine.pollTimeoutText)
        await rig.host.stopAll()
    }

    @Test func healthCheckStopsAPollPastItsDeadline() async throws {
        let rig = try await Rig()
        let process = try await rig.host.process(for: "test")
        let hang = Task {
            _ = try? await process.call("act", params: .object(["action": .string("hang")]), timeout: .seconds(1))
        }
        // Before the timeout fires, the add-on is busy but not past its deadline.
        try await Task.sleep(for: .milliseconds(100))
        #expect(await process.isBusy)
        #expect(await process.hasCallPastDeadline == false)
        await rig.host.healthCheck()
        #expect(await process.isRunning) // still within its wait
        // After the deadline the process is stopped even if it can still answer ping.
        try await Task.sleep(for: .seconds(1.2))
        // timedOut already stops the process; health check is the backstop if a deadline is missed.
        if await process.isRunning {
            await rig.host.healthCheck()
        }
        #expect(await process.isRunning == false)
        _ = await hang.value
        await rig.host.stopAll()
    }

    @Test func checkNowStopsAnInFlightPollInsteadOfStacking() async throws {
        let rig = try await Rig()
        await rig.host.setSettings(.object(["hangPoll": .bool(true)]), for: "test")
        await rig.host.restart("test")
        let engine = Engine(store: rig.store, host: rig.host, rules: [],
                            pollTimeout: .seconds(5),
                            timeoutRetryDelays: [])
        let first = Task { await engine.poll("test") }
        try await Task.sleep(for: .milliseconds(150))
        #expect(await engine.isPolling("test"))
        // Lift the hang so the pre-empted fresh check can succeed.
        await rig.host.setSettings(.object(["hangPoll": .bool(false)]), for: "test")
        await engine.poll("test", preempt: true)
        #expect(try await rig.store.countEvents(kind: "test.ping") >= 1)
        _ = await first.value
        let audit = try await rig.store.recentAudit()
        #expect(!audit.contains { $0.action == "plugin.poll_failed" && $0.actor == "test" })
        await rig.host.stopAll()
    }

    @Test func refetchNeverAlertsOnOldEventsAgain() async throws {
        let rig = try await Rig()
        let clock = TestClock()
        let rule = Rule(id: "r", when: "review.*", actions: [RuleAction(action: "notify", resource: "imessage")],
                        priority: 1, cooldownSeconds: 0, approval: .auto, dryRun: false)
        let engine = Engine(store: rig.store, host: rig.host, rules: [rule], now: { clock.now })
        let old = Event(source: "t", kind: "review.new", occurredAt: clock.now - 1000, dedupeKey: "o")
        let new = Event(source: "t", kind: "review.new", occurredAt: clock.now + 1000, dedupeKey: "n")
        #expect(await engine.rulesFor(old).count == 1)
        await engine.quietBefore(clock.now, addOns: ["test"])   // a backup made "now"
        #expect(await engine.rulesFor(old).isEmpty)        // before the backup: stored, no alert
        #expect(await engine.rulesFor(new).count == 1)     // after the backup: alerts as usual
        clock.advance(seconds: 3 * 3600)
        #expect(await engine.rulesFor(old).isEmpty)        // still quiet: "test" hasn't finished a check yet
        await engine.poll("test")                          // one good check from every add-on lifts it
        #expect(!(await engine.isQuiet))
        #expect(await engine.rulesFor(old).count == 1)
        await engine.quietBefore(clock.now, addOns: ["never-answers"])
        clock.advance(seconds: 6 * 3600 + 1)
        #expect(await engine.rulesFor(old).count == 1)     // 6-hour cap
        await rig.host.stopAll()
    }

    @Test func savedCheckIsConfirmedOnlyToAddOnsThatAsk() async throws {
        // Asks for it: told once per saved check.
        let rig = try await Rig(folder: try makePluginFolder(ack: true))
        let engine = Engine(store: rig.store, host: rig.host, rules: [])
        await engine.poll("test")
        let p = try await rig.host.process(for: "test")
        #expect(try await p.call("act", params: .object(["action": .string("acks")])) == .number(1))
        #expect(try await rig.store.countEvents(kind: "test.ping") == 1)
        await rig.host.stopAll()
        // Doesn't ask: never called.
        let rig2 = try await Rig()
        await Engine(store: rig2.store, host: rig2.host, rules: []).poll("test")
        let p2 = try await rig2.host.process(for: "test")
        #expect(try await p2.call("act", params: .object(["action": .string("acks")])) == .number(0))
        await rig2.host.stopAll()
    }

    @Test func engineRunsJobsAndPolls() async throws {
        let rig = try await Rig()
        let engine = Engine(store: rig.store, host: rig.host, rules: [])
        let ok = try await rig.store.enqueue(kind: "echo", resource: "test")
        let bad = try await rig.store.enqueue(kind: "fail", resource: "test")
        #expect(await engine.runNextJob())
        #expect(await engine.runNextJob())
        #expect(try await rig.store.job(ok)?.state == .done)
        let failed = try #require(try await rig.store.job(bad))
        #expect(failed.state == .queued)
        #expect(failed.lastError?.contains("asked_to_fail") == true)

        await engine.pollDuePlugins()
        let events = try await rig.store.events(since: 0)
        #expect(events.count == 1)
        #expect(events.first?.source == "test")
        await rig.host.stopAll()
    }

    /// The whole way for a used-up ntfy day: nothing is lost, nothing is tried in vain, and all of it arrives after the reset.
    @Test func alertsWaitForTheDailyLimitToResetAndThenAllArrive() async throws {
        let clock = TestClock()
        let rig = try await Rig(now: { clock.now })
        let engine = Engine(store: rig.store, host: rig.host, rules: [])
        let reset = clock.now + 3_600_000
        await rig.host.setSettings(.object(["refuse": .string("limit"), "resetAt": .number(Double(reset) / 1000)]), for: "test")
        var ids: [Int64] = []
        for i in 0..<3 {
            ids.append(try await rig.store.enqueue(kind: "notify", resource: "test", maxAttempts: 1,
                                                   payload: .object(["params": .object(["message": .string("alert \(i)")])])))
        }
        #expect(await engine.runNextJob())                  // one message with all three, refused
        for id in ids {
            let job = try #require(try await rig.store.job(id))
            #expect(job.state == .queued && job.attempts == 0 && job.runAfter == reset + 30_000)
        }
        let wait = try #require(try await rig.store.alertWaits()["test"])
        #expect(wait.count == 3 && wait.limit && wait.until == Date(timeIntervalSince1970: Double(reset + 30_000) / 1000))
        // Waiting is not a failure, and nothing is tried before the reset.
        #expect(try await rig.store.latestAudit(actor: "test", action: "plugin.delivery_failed") == nil)
        clock.advance(seconds: 3_500)
        #expect(await engine.runNextJob() == false)
        // After the reset they go out together.
        await rig.host.stopAll()
        await rig.host.setSettings(.object([:]), for: "test")
        clock.advance(seconds: 200)
        #expect(await engine.runNextJob())
        for id in ids { #expect(try await rig.store.job(id)?.state == .done) }
        #expect(try await rig.store.alertWaits().isEmpty)
        #expect(try await rig.store.alertsSentLastHour(resource: "test") == 1)
        await rig.host.stopAll()
    }

    @Test func aBusyServerKeepsEveryAlertOfTheMessageAndARealFailureDoesNot() async throws {
        let clock = TestClock()
        let rig = try await Rig(now: { clock.now })
        let engine = Engine(store: rig.store, host: rig.host, rules: [])
        await rig.host.setSettings(.object(["refuse": .string("busy")]), for: "test")
        let a = try await rig.store.enqueue(kind: "notify", resource: "test", maxAttempts: 1)
        let b = try await rig.store.enqueue(kind: "notify", resource: "test", maxAttempts: 1)
        #expect(await engine.runNextJob())
        #expect(try await rig.store.job(a)?.state == .queued)
        #expect(try await rig.store.job(b)?.state == .queued)      // was dropped at once before
        let busy = try #require(try await rig.store.alertWaits()["test"])
        #expect(busy.count == 2 && !busy.limit)
        // Any other refusal may still have arrived, so it is never sent twice.
        await rig.host.stopAll()
        await rig.host.setSettings(.object(["refuse": .string("broken")]), for: "test")
        clock.advance(seconds: 301)
        #expect(await engine.runNextJob())
        #expect(try await rig.store.job(a)?.state == .failed)
        #expect(try await rig.store.job(b)?.state == .failed)
        #expect(try await rig.store.alertWaits().isEmpty)
        await rig.host.stopAll()
    }

    @Test func aResetTimeThatMakesNoSenseIsNotBelieved() async throws {
        let clock = TestClock()
        let rig = try await Rig(now: { clock.now })
        let engine = Engine(store: rig.store, host: rig.host, rules: [])
        await rig.host.setSettings(.object(["refuse": .string("limit"), "resetAt": .number(1e300)]), for: "test")
        let id = try await rig.store.enqueue(kind: "notify", resource: "test", maxAttempts: 1)
        #expect(await engine.runNextJob())
        #expect(try await rig.store.job(id)?.state == .failed)
        #expect(try await rig.store.latestAudit(actor: "test", action: "plugin.delivery_failed") != nil)
        await rig.host.stopAll()
    }

    @Test func anyChangedFileInTheFolderNeedsANewApproval() throws {
        let dir = try makePluginFolder()
        let before = try InstalledPlugin.load(from: dir).fingerprint
        try Data("x = 1".utf8).write(to: dir.appending(path: "helper.py"))
        let added = try InstalledPlugin.load(from: dir).fingerprint
        try Data("x = 2".utf8).write(to: dir.appending(path: "helper.py"))
        let changed = try InstalledPlugin.load(from: dir).fingerprint
        #expect(before != added)
        #expect(added != changed)
        #expect(try InstalledPlugin.load(from: dir).fingerprint == changed)
    }

    /// An add-on folder whose program is a system tool: signed, with several architectures. Never run here.
    private func signedProgram() throws -> (URL, URL) {
        let dir = try makePluginFolder(), program = dir.appending(path: "plugin")
        try FileManager.default.removeItem(at: program)
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return (dir, program)
    }

    @Test func aChangeInAnotherArchitectureChangesTheFingerprint() throws {
        let (dir, program) = try signedProgram()
        let before = try InstalledPlugin.load(from: dir).fingerprint
        var bytes = try Data(contentsOf: program)
        try #require(bytes.starts(with: [0xCA, 0xFE, 0xBA, 0xBE]))
        func number(_ at: Int) -> Int { bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        // The one for the other kind of Mac (0x01000007 Intel, 0x0100000C Apple silicon).
        #if arch(arm64)
        let other = 0x0100_0007
        #else
        let other = 0x0100_000C
        #endif
        let entry = try #require((0..<number(4)).map { 8 + $0 * 20 }.first { number($0) == other })
        let middle = number(entry + 8) + number(entry + 12) / 4
        bytes[middle] ^= 0xFF
        try bytes.write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        #expect(InstalledPlugin.signedCodeHash(program) == nil)
        #expect(try InstalledPlugin.load(from: dir).fingerprint != before)
    }

    /// Bytes after the signed part of a program keep its code hash, so the whole file counts then.
    @Test func dataAddedToASignedProgramChangesTheFingerprint() throws {
        let (dir, program) = try signedProgram()
        let code = try #require(InstalledPlugin.signedCodeHash(program))
        let before = try InstalledPlugin.load(from: dir).fingerprint
        // The fingerprint of a normally signed program is still made from its code hash.
        var hasher = SHA256()
        hasher.update(data: try Data(contentsOf: dir.appending(path: "manifest.json")))
        hasher.update(data: code)
        #expect(before == hasher.finalize().map { String(format: "%02x", $0) }.joined())
        var prints: Set<String> = [before]
        for extra in ["one", "two"] {
            let handle = try FileHandle(forWritingTo: program)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(extra.utf8))
            try handle.close()
            #expect(InstalledPlugin.signedCodeHash(program) == nil)
            prints.insert(try InstalledPlugin.load(from: dir).fingerprint)
        }
        #expect(prints.count == 3)
    }

    @Test func eventsOutsideTheDeclaredTypesAreDropped() async throws {
        let rig = try await Rig(folder: try makePluginFolder(emits: ["other.kind"]))
        await Engine(store: rig.store, host: rig.host, rules: []).poll("test")
        #expect(try await rig.store.events(since: 0).isEmpty)
        let refused = try await rig.store.recentAudit().first { $0.action == "plugin.events_refused" }
        #expect(refused != nil)
        await rig.host.stopAll()
    }
}

import CryptoKit
@Suite struct TrustSigningTests {
    @Test func onlyApprovalsSignedByTheAppCount() async throws {
        let store = try Store(path: ":memory:")
        let key = SymmetricKey(size: .bits256)
        // Before signing is on: an existing approval, trusted once when signing starts.
        try await store.approvePlugin(id: "old", fingerprint: "sha-old", by: "you")
        await store.setTrustKey(key)
        #expect(try await !store.isPluginApproved(id: "old", fingerprint: "sha-old"))   // unsigned: not yet
        #expect(try await store.signUnsignedApprovals() == 1)
        #expect(try await store.isPluginApproved(id: "old", fingerprint: "sha-old"))
        // Approved in the app: signed and valid.
        try await store.approvePlugin(id: "a", fingerprint: "sha-a", by: "you")
        #expect(try await store.isPluginApproved(id: "a", fingerprint: "sha-a"))
        // Written into the database by something else (an agent with a shell): ignored, and logged once.
        try await store.rawExecute("INSERT INTO plugin_approvals (plugin_id, manifest_sha, approved_at, approved_by) VALUES ('evil', 'sha-e', 1, 'agent')")
        #expect(try await !store.isPluginApproved(id: "evil", fingerprint: "sha-e"))
        // A signed row changed afterwards (another fingerprint swapped in): ignored.
        try await store.rawExecute("UPDATE plugin_approvals SET manifest_sha = 'sha-x' WHERE plugin_id = 'a'")
        #expect(try await !store.isPluginApproved(id: "a", fingerprint: "sha-x"))
        // A different key (another copy of the app's data): nothing counts.
        await store.setTrustKey(SymmetricKey(size: .bits256))
        #expect(try await !store.isPluginApproved(id: "old", fingerprint: "sha-old"))
        // Same plugin fingerprints, new trust key (for example a new Developer certificate on the same Mac).
        let key2 = SymmetricKey(size: .bits256)
        await store.setTrustKey(key2)
        // Only what the first key really signed comes across (the made-up row and the one with other files aren't)...
        #expect(try await store.resignApprovals(from: key) == 1)
        #expect(try await store.isPluginApproved(id: "old", fingerprint: "sha-old"))
        #expect(try await store.approvalSignatures().filter(\.ours).map(\.id) == ["old"])
        // ...until you approve them once more.
        #expect(try await store.resignApprovals(ids: ["evil"]) == 1)
        #expect(try await store.isPluginApproved(id: "evil", fingerprint: "sha-e"))
        #expect(try await store.isPluginApproved(id: "old", fingerprint: "sha-old"))
        #expect(try await !store.isPluginApproved(id: "a", fingerprint: "sha-x"))
        // No key (Keychain unavailable): approvals as stored, as before.
        await store.setTrustKey(nil)
        #expect(try await store.isPluginApproved(id: "evil", fingerprint: "sha-e"))
        let logged = try await store.recentAudit(limit: 50).filter { $0.action == "trust.approval_not_signed" }.count
        #expect(logged >= 2)
    }

    /// Writes an approval the way 1.9.26 and earlier signed it: on the permissions only.
    private func earlierApproval(_ store: Store, _ id: String, files: String, perms: String, by: String = "you", key: SymmetricKey) async throws {
        try await store.rawExecute("""
            INSERT OR REPLACE INTO plugin_approvals (plugin_id, manifest_sha, permissions_sha, approved_at, approved_by, signature)
            VALUES ('\(id)', '\(files)', '\(perms)', 5, '\(by)', '\(Store.sign(id: id, sha: perms, at: 5, key: key))')
            """)
    }

    @Test func anAddedAddOnWithChangedFilesIsNotApproved() async throws {
        let store = try Store(path: ":memory:")
        await store.setTrustKey(SymmetricKey(size: .bits256))
        try await store.approvePlugin(id: "feed", fingerprint: "fp-old", permissionsHash: "p", by: "you")
        #expect(try await store.isPluginApproved(id: "feed", fingerprint: "fp-old", permissionsHash: "p"))
        #expect(try await !store.isPluginApproved(id: "feed", fingerprint: "fp-new", permissionsHash: "p"))
        // Refusing doesn't move the approval to the new files, and is logged once.
        #expect(try await !store.isPluginApproved(id: "feed", fingerprint: "fp-new", permissionsHash: "p"))
        #expect(try await store.recentAudit(limit: 50).filter { $0.action == "plugin.needs_approval" }.count == 1)
        #expect(try await store.isPluginApproved(id: "feed", fingerprint: "fp-old", permissionsHash: "p"))
        // The stored files are signed too: naming others in the database doesn't help.
        try await store.rawExecute("UPDATE plugin_approvals SET manifest_sha = 'fp-new'")
        #expect(try await !store.isPluginApproved(id: "feed", fingerprint: "fp-new", permissionsHash: "p"))
        // Without a key (tools) the files still have to be the same.
        await store.setTrustKey(nil)
        #expect(try await !store.isPluginApproved(id: "feed", fingerprint: "fp-other", permissionsHash: "p"))
    }

    @Test func aBundledAddOnKeepsItsApprovalWhenOnlyItsFilesChange() async throws {
        let store = try Store(path: ":memory:")
        await store.setTrustKey(SymmetricKey(size: .bits256))
        try await store.approvePlugin(id: "feed", fingerprint: "fp-old", permissionsHash: "p", by: "you")
        #expect(try await store.isPluginApproved(id: "feed", fingerprint: "fp-new", permissionsHash: "p", bundled: true))
        #expect(try await store.isPluginApproved(id: "feed", fingerprint: "fp-new", permissionsHash: "p", bundled: true))
        #expect(try await !store.isPluginApproved(id: "feed", fingerprint: "fp-new", permissionsHash: "p2", bundled: true))
        #expect(try await store.approvalSignatures().allSatisfy(\.ours))
    }

    @Test func approvalsFromBeforeStayValidForUnchangedAddOns() async throws {
        let store = try Store(path: ":memory:")
        let key = SymmetricKey(size: .bits256)
        await store.setTrustKey(key)
        try await earlierApproval(store, "mine", files: "fp", perms: "p", key: key)
        try await earlierApproval(store, "renewed", files: "fp", perms: "p", by: Store.carriedOver, key: key)
        try await earlierApproval(store, "app", files: "fp", perms: "p", by: Store.carriedOver, key: key)
        try await earlierApproval(store, "forged", files: "fp", perms: "p", key: SymmetricKey(size: .bits256))
        #expect(try await store.bindApprovalsToFiles() == 1)
        // Unchanged: still approved, although the hash of its permissions now also counts key limits.
        #expect(try await store.isPluginApproved(id: "mine", fingerprint: "fp", permissionsHash: "p-with-limits"))
        #expect(try await !store.isPluginApproved(id: "mine", fingerprint: "fp2", permissionsHash: "p"))
        // Changed earlier and renewed by the app, not by you: asks.
        #expect(try await !store.isPluginApproved(id: "renewed", fingerprint: "fp", permissionsHash: "p"))
        #expect(try await !store.isPluginApproved(id: "forged", fingerprint: "fp", permissionsHash: "p"))
        // Inside the app: carries on, also when only the way of hashing changed.
        #expect(try await store.isPluginApproved(id: "app", fingerprint: "fp2", permissionsHash: "p-with-limits", bundled: true, earlierPermissionsHash: "p"))
        #expect(try await store.isPluginApproved(id: "app", fingerprint: "fp2", permissionsHash: "p-with-limits", bundled: true))
    }

    @Test func anEarlierSignaturePutBackLaterDoesNotCount() async throws {
        let store = try Store(path: ":memory:")
        let key = SymmetricKey(size: .bits256)
        await store.setTrustKey(key)
        try await earlierApproval(store, "mine", files: "fp", perms: "p", key: key)
        try await store.bindApprovalsToFiles()
        try await earlierApproval(store, "mine", files: "fp-other", perms: "p", key: key)
        #expect(try await !store.isPluginApproved(id: "mine", fingerprint: "fp-other", permissionsHash: "p"))
    }

    @Test func aReplacedKeyKeepsTheFormOfEachApproval() async throws {
        let store = try Store(path: ":memory:")
        let first = SymmetricKey(size: .bits256)
        await store.setTrustKey(first)
        try await store.approvePlugin(id: "new", fingerprint: "fp", permissionsHash: "p", by: "you")
        try await earlierApproval(store, "mine", files: "fp", perms: "p", key: first)
        try await earlierApproval(store, "renewed", files: "fp", perms: "p", by: Store.carriedOver, key: first)
        await store.setTrustKey(SymmetricKey(size: .bits256))
        #expect(try await store.resignApprovals(from: first) == 3)
        #expect(try await store.bindApprovalsToFiles() == 1)
        #expect(try await store.isPluginApproved(id: "new", fingerprint: "fp", permissionsHash: "p"))
        #expect(try await store.isPluginApproved(id: "mine", fingerprint: "fp", permissionsHash: "p"))
        #expect(try await !store.isPluginApproved(id: "renewed", fingerprint: "fp", permissionsHash: "p"))
    }

    @Test func aBackupFromBeforeDoesNotReplaceTheSameApprovalSignedAgain() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-sig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = dir.appending(path: "hmunmawi.sqlite").path, copy = dir.appending(path: "copy.sqlite").path
        let key = SymmetricKey(size: .bits256)
        do {
            let s = try Store(path: live)
            await s.setTrustKey(key)
            try await earlierApproval(s, "mine", files: "fp", perms: "p", key: key)
            try await s.backUp(to: copy)
            #expect(try await s.bindApprovalsToFiles() == 1)                      // after the backup, same date
        }
        try JSONSerialization.data(withJSONObject: ["path": copy, "kind": "full"]).write(to: Resilience.pendingRestoreFile(dir))
        #expect(Resilience.applyPendingRestore(support: dir) != nil)
        let back = try Store(path: live)
        await back.setTrustKey(key)
        #expect(try await back.isPluginApproved(id: "mine", fingerprint: "fp", permissionsHash: "p"))
    }

    @Test func restoreCarriesSignatures() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-sig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = dir.appending(path: "hmunmawi.sqlite").path, copy = dir.appending(path: "copy.sqlite").path
        let key = SymmetricKey(size: .bits256)
        do {
            let s = try Store(path: live)
            await s.setTrustKey(key)
            try await s.backUp(to: copy)
            try await s.approvePlugin(id: "asc", fingerprint: "sha-new", permissionsHash: "p", by: "you")   // after the backup
        }
        try JSONSerialization.data(withJSONObject: ["path": copy, "kind": "full"]).write(to: Resilience.pendingRestoreFile(dir))
        #expect(Resilience.applyPendingRestore(support: dir) != nil)
        let back = try Store(path: live)
        await back.setTrustKey(key)
        #expect(try await back.isPluginApproved(id: "asc", fingerprint: "sha-new", permissionsHash: "p"))     // kept, still signed
    }
}

@Suite struct RestartPollingTests {
    @Test func aDisconnectedConnectionIsNeverChecked() async throws {
        let rig = try await Rig()
        DisconnectedConnections.mark("test")
        defer { DisconnectedConnections.clear("test") }
        await Engine(store: rig.store, host: rig.host, rules: [], stamps: PollStamps.memory()).pollDuePlugins()
        #expect(try await rig.store.events(since: 0).isEmpty)
        await rig.host.stopAll()
    }

    @Test func aRestartDoesNotAskEveryServiceAgainAtOnce() async throws {
        // Checked 5 seconds before the restart (the test add-on checks every 60): not due again yet.
        let rig = try await Rig()
        let recent = PollStamps.memory(); recent.write(["test": Store.systemNow() - 5_000])
        let engine = Engine(store: rig.store, host: rig.host, rules: [], stamps: recent)
        await engine.pollDuePlugins()
        #expect(try await rig.store.events(since: 0).isEmpty)
        await rig.host.stopAll()
        // Never checked: due at once, and the time is saved for the next restart.
        let rig2 = try await Rig()
        let empty = PollStamps.memory()
        await Engine(store: rig2.store, host: rig2.host, rules: [], stamps: empty).pollDuePlugins()
        #expect(try await rig2.store.events(since: 0).count == 1)
        #expect(empty.read()["test"] != nil)
        await rig2.host.stopAll()
        // A stamp from the future (the clock was changed) never blocks checks.
        let rig3 = try await Rig()
        let future = PollStamps.memory(); future.write(["test": Store.systemNow() + 86_400_000])
        await Engine(store: rig3.store, host: rig3.host, rules: [], stamps: future).pollDuePlugins()
        #expect(try await rig3.store.events(since: 0).count == 1)
        await rig3.host.stopAll()
    }
}
