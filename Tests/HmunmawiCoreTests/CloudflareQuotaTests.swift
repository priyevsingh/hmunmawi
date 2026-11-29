import Foundation
import HmunmawiProtocol
import Testing
@testable import HmunmawiCore
@testable import HmunmawiPluginKit

@Suite struct CloudflareQuotaTests {
    private func iso(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func sumsEveryWorkerOfTheAccount() throws {
        let body = #"{"data":{"viewer":{"accounts":[{"workersInvocationsAdaptive":[{"dimensions":{"scriptName":"site-a"},"sum":{"errors":2,"requests":1561}},{"dimensions":{"scriptName":"site-b"},"sum":{"errors":0,"requests":176}},{"dimensions":{"scriptName":"hooks"},"sum":{"errors":0,"requests":15}}]}]}},"errors":null}"#
        let usage = try CloudflareQuota.parse(status: 200, body: body).get()
        #expect(usage == CloudflareQuota.Usage(requests: 1752, errors: 2, scripts: 3))
    }

    @Test func anAccountWithNoInvocationsYetIsAnHonestZero() throws {
        let body = #"{"data":{"viewer":{"accounts":[{"workersInvocationsAdaptive":[]}]}},"errors":null}"#
        #expect(try CloudflareQuota.parse(status: 200, body: body).get().requests == 0)
    }

    @Test func permissionAnswersSayWhatTheKeyNeeds() {
        #expect(CloudflareQuota.parse(status: 403, body: "{}") == .failure(.permission))
        #expect(CloudflareQuota.parse(status: 401, body: "") == .failure(.permission))
        let authz = #"{"data":null,"errors":[{"message":"zone '' does not have access to the path"}]}"#
        #expect(CloudflareQuota.parse(status: 200, body: authz) == .failure(.permission))
        let noAccount = #"{"data":{"viewer":{"accounts":[]}},"errors":null}"#
        #expect(CloudflareQuota.parse(status: 200, body: noAccount) == .failure(.permission))
        #expect(CloudflareQuota.Problem.permission.plain.contains("Account Analytics"))
    }

    @Test func otherFailuresAreFailuresNeverZeros() {
        if case .success = CloudflareQuota.parse(status: 500, body: "oops") { Issue.record("a 500 must not read as a number") }
        if case .success = CloudflareQuota.parse(status: 200, body: "not json") { Issue.record("garbage must not read as a number") }
        let bad = #"{"data":null,"errors":[{"message":"internal error"}]}"#
        if case .failure(.failed) = CloudflareQuota.parse(status: 200, body: bad) {} else { Issue.record("expected a plain failure") }
    }

    @Test func theUTCDayRollsOverAtMidnightUTC() {
        let late = iso("2026-11-29T23:59:59Z"), early = iso("2026-11-30T00:00:00Z")
        #expect(CloudflareQuota.sinceText(late) == "2026-11-29T00:00:00Z")
        #expect(CloudflareQuota.sinceText(early) == "2026-11-30T00:00:00Z")
        #expect(CloudflareQuota.nextReset(late) == early)
        #expect(CloudflareQuota.nextReset(early) == iso("2026-12-01T00:00:00Z"))
        // A month and year boundary.
        #expect(CloudflareQuota.nextReset(iso("2026-12-31T12:00:00Z")) == iso("2027-01-01T00:00:00Z"))
    }

    @Test func payloadCarriesUsedLimitAndReset() throws {
        let now = iso("2026-11-29T10:00:00Z")
        let p = CloudflareQuota.payload(.success(.init(requests: 1752, errors: 0, scripts: 3)), now: now)
        #expect(p["used"]?.number == 1752 && p["limit"]?.number == 100_000 && p["window"]?.string == "day")
        #expect(p["resets_ms"]?.number == iso("2026-11-30T00:00:00Z").timeIntervalSince1970 * 1000)
        let bad = CloudflareQuota.payload(.failure(.permission), now: now)
        #expect(bad["used"] == nil && bad["problem"]?.string?.contains("Account Analytics") == true)
    }

    @Test func ledgerShowsTheRowWithPercentAndTodayWording() {
        let ledger = QuotaLedger()
        let now = iso("2026-11-29T10:00:00Z")
        ledger.set(host: QuotaReading.cloudflareWorkersHost, used: 52_000, limit: 100_000, window: "day",
                   resetsAt: CloudflareQuota.nextReset(now), note: nil, seen: now)
        let r = ledger.readings(now: now)
        #expect(r.count == 1 && r[0].service == "Cloudflare Workers")
        #expect(r[0].usedPercent == 52)
        #expect(r[0].detail() == "\(48_000.formatted()) of \(100_000.formatted()) requests left today")   // grouping follows the Mac's region
        #expect(r[0].trouble() == nil)
    }

    @Test func ledgerKeepsACantReadNoteInsteadOfAZero() {
        let ledger = QuotaLedger()
        ledger.set(host: QuotaReading.cloudflareWorkersHost, used: nil, limit: nil, window: nil, resetsAt: nil,
                   note: CloudflareQuota.Problem.permission.plain)
        let r = ledger.readings()
        #expect(r.count == 1 && r[0].usedPercent == nil)
        #expect(r[0].detail() == "not read yet")
        #expect(r[0].trouble()?.contains("Account Analytics") == true)
    }

    @Test func overTheLimitNeverGoesNegative() {
        let ledger = QuotaLedger()
        ledger.set(host: QuotaReading.cloudflareWorkersHost, used: 120_000, limit: 100_000, window: "day", resetsAt: nil, note: nil)
        #expect(ledger.readings()[0].remaining == 0 && ledger.readings()[0].usedPercent == 100)
    }
}
