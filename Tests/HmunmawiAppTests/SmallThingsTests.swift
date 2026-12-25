import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

@MainActor
@Suite struct SmallThingsTests {
    @Test func emailsStayCoveredUntilAsked() {
        #expect(OfferCodesPart.tag("jane.doe@example.com", showEmails: false) == "j•••")
        #expect(OfferCodesPart.tag("Reddit, jane@example.com, Nov", showEmails: false) == "Reddit, j•••, Nov")
        #expect(OfferCodesPart.tag("jane@example.com", showEmails: true) == "jane@example.com")
        #expect(OfferCodesPart.tag("Reddit post", showEmails: false) == "Reddit post")
        #expect(OfferCodesPart.tag("@", showEmails: false) == "•••")
    }

    @Test func appleNewsShowsPlainText() {
        #expect(WorldWatch.plain("Meet *Sample Game* and **Other**") == "Meet Sample Game and Other")
        #expect(WorldWatch.plain("5 * 3 and a_b_c") == "5 * 3 and a_b_c")
    }

    @Test func aBackupThatFailedIsNotListedAsHealed() {
        let now = Millis(Date.now.timeIntervalSince1970 * 1000)
        let audit = [AuditEntry(id: 2, at: now, actor: "app", action: "backup.icloud_failed", subject: nil, detail: .object([:])),
                     AuditEntry(id: 1, at: now - 1000, actor: "app", action: "backup.saved", subject: nil, detail: .object([:]))]
        let s = SystemStatus.make(audit: audit, addOns: [], backups: .temporaryDirectory, disconnected: [], lastBackup: .some(nil))
        #expect(s.heals.filter(\.open).map(\.text) == ["Today's backup didn't reach iCloud Drive"])
        #expect(s.heals.filter { !$0.open }.map(\.text) == ["Daily backup saved"])
    }
}
