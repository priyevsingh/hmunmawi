import Foundation
import Testing
@testable import HmunmawiCore
import HmunmawiPluginKit
import HmunmawiProtocol

/// 1.7.20: shared App Store Connect budget, one retry after Apple's hour, ntfy 429 retry, webhook alerts, probe wait.
@Suite struct AscRateLimitAlertTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "asc-budget-\(UUID().uuidString).json")
    }

    @Test func lowRemainingPausesBothSidesForAnHour() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url) }
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        #expect(AscSharedBudget.record(at: url, limit: 3500, remaining: 2000, status: 200, retryAfter: nil, now: now) == nil)
        let until = AscSharedBudget.record(at: url, limit: 3500, remaining: 349, status: 200, retryAfter: nil, now: now)
        #expect(until == now.addingTimeInterval(3600))
        #expect(AscSharedBudget.pausedUntil(at: url, now: now.addingTimeInterval(60)) == until)
        #expect(AscSharedBudget.pausedUntil(at: url, now: now.addingTimeInterval(3601)) == nil)
    }

    @Test func a429HonoursRetryAfterAndTheLedgerBacksOff() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url) }
        let ledger = QuotaLedger()
        ledger.sharedBudgetURL = url
        let now = Date()
        ledger.note(host: "api.appstoreconnect.apple.com", status: 429,
                    headers: ["X-Rate-Limit": "user-hour-lim:3500;user-hour-rem:0;", "Retry-After": "1200"], now: now)
        let paused = try #require(AscSharedBudget.pausedUntil(at: url, now: now))
        #expect(abs(paused.timeIntervalSince(now) - 1200) < 2)
        #expect((ledger.tightness(now: now) ?? 0) >= 1190)
    }

    @Test func aPauseWrittenByTheHubStopsHmunmawi() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url) }
        let until = Date().addingTimeInterval(40 * 60)
        let json = #"{"limit": 3500, "remaining": 0, "paused_until": "\#(ISO8601DateFormatter().string(from: until))", "writer": "hub"}"#
        try Data(json.utf8).write(to: url)
        let ledger = QuotaLedger()
        ledger.sharedBudgetURL = url
        #expect((ledger.tightness() ?? 0) > 2300)
        #expect(QuotaLedger().tightness() == nil)   // a ledger without the file is unaffected
    }

    @Test func rateLimitedJobGetsOneRetryAfterTheHour() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(1800))
        let logs = ["refresh: PAUSED\nASC_PAUSED_UNTIL=\(stamp)\n", ""]
        let until = try #require(MacJobRetry.ascPausedUntil(logs, now: now))
        let s = MacJobRetry.recordRateLimited(label: "com.example.store-refresh", until: until, now: now,
                                              nextSlot: now.addingTimeInterval(6 * 3600), previous: nil)
        #expect(s.nextRetryAt == until.addingTimeInterval(60))
        #expect(!s.exhausted)
        #expect(!MacJobRetry.shouldStartRetry(s, now: now.addingTimeInterval(300)).go)   // no 1/5-minute retries
        let go = MacJobRetry.shouldStartRetry(s, now: until.addingTimeInterval(61))
        #expect(go.go && go.state.exhausted)                                             // exactly one
        let late = MacJobRetry.recordRateLimited(label: "x", until: until, now: now, nextSlot: now.addingTimeInterval(600), previous: nil)
        #expect(late.exhausted && late.nextRetryAt == nil)
        // A real failure (line not last) and a stale line are not rate limits.
        #expect(MacJobRetry.ascPausedUntil(["ASC_PAUSED_UNTIL=\(stamp)\nTraceback: boom\n"], now: now) == nil)
        #expect(MacJobRetry.ascPausedUntil(["ASC_PAUSED_UNTIL=2026-01-01T00:00:00Z"], now: now) == nil)
    }

    @Test func ntfy429IsRetriedAfterRetryAfter() async throws {
        var waits: [TimeInterval] = []
        var answers = [HTTPResponseSpec(status: 429, headers: ["retry-after": "3"]), HTTPResponseSpec(status: 200)]
        let (r, tries) = try await PushRetry.run(sleep: { waits.append($0) }) { answers.removeFirst() }
        #expect(r.status == 200 && tries == 2 && waits == [3])
        var busy = 0
        let (last, n) = try await PushRetry.run(sleep: { waits.append($0) }) { busy += 1; return HTTPResponseSpec(status: 429, headers: ["Retry-After": "600"]) }
        #expect(last.status == 429 && n == 3 && busy == 3)
        #expect(waits.suffix(2).allSatisfy { $0 == PushRetry.maxWait })
        #expect(PushRetry.delay(status: 500, headers: [:], attempt: 0) == nil)
    }

    @Test func aUsedUpDayStopsTheTriesAtOnce() async throws {
        #expect(NtfyQuota.resetAt(account: #"{"stats":{"messages":250,"messages_remaining":0,"reset_at":1770000000}}"#) == 1_770_000_000)
        #expect(NtfyQuota.resetAt(account: #"{"stats":{"messages":3,"messages_remaining":247,"reset_at":1770000000}}"#) == nil)
        #expect(NtfyQuota.resetAt(account: #"{"stats":{"messages_remaining":0}}"#) == nil)
        #expect(NtfyQuota.resetAt(account: "<html>") == nil)
        var sends = 0, waits = 0
        await #expect(throws: WireError.self) {
            _ = try await PushRetry.run(sleep: { _ in waits += 1 }, onBusy: { throw WireError("ntfy_limit", "used up", retryAt: 1) }) {
                sends += 1; return HTTPResponseSpec(status: 429)
            }
        }
        #expect(sends == 1 && waits == 0)
        // The time survives the trip from the add-on to the app, and older add-ons without it still decode.
        let e = WireError("ntfy_limit", "used up", retryAt: 1_770_000_000)
        #expect(try JSONDecoder().decode(WireError.self, from: JSONEncoder().encode(e)) == e)
        #expect(try JSONDecoder().decode(WireError.self, from: Data(#"{"code":"a","message":"b"}"#.utf8)).retryAt == nil)
    }

    @Test func failedWebhookReportBecomesAPhoneAlert() throws {
        let ok = AscWebhookSync.Report(mode: .drift, at: .now, rows: [])
        #expect(AscWebhookAlert.event(for: ok) == nil)
        let bad = AscWebhookSync.Report(mode: .drift, at: .now, rows: [], problem: "Apple's last delivery was refused (HTTP 401)")
        let e = try #require(AscWebhookAlert.event(for: bad))
        #expect(e.kind == AscWebhookAlert.kind)
        #expect(e.payload[path: "title"]?.string?.contains("refused (HTTP 401)") == true)
        let rule = AscWebhookAlert.rule(imessage: true, ntfy: true)
        #expect(rule.when == AscWebhookAlert.kind && rule.enabled && !rule.dryRun)
        #expect(Set(rule.actions.compactMap(\.resource)) == ["imessage", "ntfy"])
    }

    @Test func probeWaitReturnsAsSoonAsDone() {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { done.signal() }
        let start = Date()
        // A 600 s cap and a 300 s bound: "returns as soon as done" must not depend on the runner's speed (a busy CI runner
        // took 3.3 s, then 17 s, for what takes 0.2 s). A pump that waited out its cap would take the full 600 s and fail.
        #expect(MainLoopWait.pump(timeout: 600) { done.wait(timeout: .now()) == .success })
        #expect(Date().timeIntervalSince(start) < 300)
        #expect(!MainLoopWait.pump(timeout: 0.2) { false })
    }
}
