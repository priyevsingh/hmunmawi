import Foundation
import Testing
@testable import HmunmawiCore

/// The real case: Body Vitals 4.2.3 was parked for approval while in Prepare for Submission (11 Dec 02:45), then went
/// to Waiting for Review at 13:00 and is live now, but the "Needs your OK" row stayed.
@Suite struct ShieldExpiryTests {
    func check(_ id: Int64, _ vid: String, _ state: String, at: Millis) -> StoredEvent {
        StoredEvent(id: id, source: "appstoreconnect", kind: "release.check", app: "Body Vitals",
                    payload: .object(["version_id": .string(vid), "state": .string(state), "version": .string("4.2.3")]), occurredAt: at)
    }

    @Test func aVersionThatMovedOnMakesTheParkedFixStale() {
        let checks = [check(1, "v423", "PREPARE_FOR_SUBMISSION", at: 1_000), check(2, "v423", "WAITING_FOR_REVIEW", at: 2_000)]
        #expect(ShieldExpiry.staleReason(versionID: "v423", checks: checks)?.contains("waiting for review") == true)
    }

    @Test func aVersionStillInPrepareStaysOpen() {
        let checks = [check(1, "v423", "WAITING_FOR_REVIEW", at: 1_000), check(2, "v423", "PREPARE_FOR_SUBMISSION", at: 2_000)]
        #expect(ShieldExpiry.staleReason(versionID: "v423", checks: checks) == nil)   // newest reading wins
    }

    @Test func otherVersionsAndUnknownOnesAreLeftAlone() {
        let checks = [check(1, "other", "READY_FOR_SALE", at: 1_000)]
        #expect(ShieldExpiry.staleReason(versionID: "v423", checks: checks) == nil)
        #expect(ShieldExpiry.staleReason(versionID: "", checks: checks) == nil)
        #expect(ShieldExpiry.staleReason(versionID: "v423", checks: []) == nil)
    }
}
