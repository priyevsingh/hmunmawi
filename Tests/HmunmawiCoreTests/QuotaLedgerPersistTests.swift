import Foundation
import Testing
@testable import HmunmawiCore

struct QuotaLedgerPersistTests {
    @Test func aReadingSurvivesARoundTripToDisk() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-quota-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "quota-ledger.json")
        let ledger = QuotaLedger()
        ledger.note(host: "api.appstoreconnect.apple.com", status: 200,
                    headers: ["X-Rate-Limit": "user-hour-lim:3500;user-hour-rem:200;"],
                    now: Date(timeIntervalSince1970: 1_800_000_000))
        ledger.persist(to: url, now: Date(timeIntervalSince1970: 1_800_000_010), force: true)
        #expect(ledger.tightness(host: "api.appstoreconnect.apple.com", now: Date(timeIntervalSince1970: 1_800_000_020)) == 900)

        let loaded = QuotaLedger()
        loaded.load(from: url)
        #expect(loaded.tightness(host: "api.appstoreconnect.apple.com", now: Date(timeIntervalSince1970: 1_800_000_020)) == 900)
        let reading = loaded.readings(now: Date(timeIntervalSince1970: 1_800_000_020)).first { $0.host == "api.appstoreconnect.apple.com" }
        #expect(reading?.limit == 3500)
        #expect(reading?.remaining == 200)
    }

    @Test func aComfortableRemainingBudgetIsNotTight() {
        let ledger = QuotaLedger()
        ledger.note(host: "api.appstoreconnect.apple.com", status: 200,
                    headers: ["X-Rate-Limit": "user-hour-lim:3500;user-hour-rem:3000;"])
        #expect(ledger.tightness() == nil)
    }
}
