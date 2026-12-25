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

    /// Watch time YouTube never sent is left out, not shown as 0 minutes.
    @Test func watchTimeIsOnlyShownWhenYouTubeSentIt() {
        #expect(GrowthPage.youtubeLine(subscribers: 8, videos: 53, minutes: nil) == "8 subscribers, 53 videos.")
        #expect(GrowthPage.youtubeLine(subscribers: 1, videos: 1, minutes: 45) == "1 subscriber, 45 minutes watched across 1 video.")
    }

    /// "Titles stay as they are" and "rewrite its title" never stand together.
    @Test func heldTitlesGetNoRewriteAdvice() {
        #expect(Playbook.titlesHeld(.pageTitle, phase: "advice"))
        #expect(!Playbook.titlesHeld(.pageTitle, phase: "planned") && !Playbook.titlesHeld(.pageTitle, phase: nil))
        #expect(!Playbook.titlesHeld(.channel, phase: "advice"))
    }

    /// One offer with two batches of codes is one reminder; another end date is its own.
    @Test func anOfferWithTwoBatchesIsListedOnce() {
        let list = [(name: "Pocket Garden: SPRING", expires: "2027-01-05"), (name: "Pocket Garden: SPRING", expires: "2027-01-05T00:00:00Z"),
                    (name: "Pocket Garden: SPRING", expires: "2027-02-05")]
        #expect(OfferCodes.oncePerOffer(list).map(\.expires) == ["2027-01-05", "2027-02-05"])
    }

    /// Batches with different end dates keep their own dates, in the reminder list and on the codes card.
    @Test func eachBatchKeepsItsOwnEndDate() {
        func item(_ kind: String, _ day: String) -> ExpiryWatch.Item {
            .init(kind: kind, name: "Pocket Garden: SPRING", expires: try? Date(day + "T12:00:00Z", strategy: .iso8601), note: nil)
        }
        #expect(item(ExpiryWatch.offerKind, "2027-01-05").id != item(ExpiryWatch.offerKind, "2027-02-15").id)
        #expect(item("Domain", "2027-01-05").id == "Domain|Pocket Garden: SPRING")   // daily reminders keep their key
        let jan = OfferCodesPart.day("2027-01-05"), feb = OfferCodesPart.day("2027-02-15")
        #expect(OfferCodes.endsLine([("2027-02-15", 482), ("2027-01-05", 500)]) == "500 expire \(jan), 482 on \(feb)")
        #expect(OfferCodes.endsLine([("2027-01-05", 1), ("2027-01-05T00:00:00Z", 1)]) == "expire \(jan)")
        #expect(OfferCodes.endsLine([]) == nil)
    }

    /// The pause check comes with the app: without it, every Zoho Mail send answered "Claude is paused".
    @Test func theBundledPauseCheckIsFound() throws {
        let url = try #require(AIPolicyService.scriptURL())
        #expect(FileManager.default.isReadableFile(atPath: url.path))
        #expect(BundledFile.url("zoho_mcp.py") != nil)
        #expect(BundledFile.url("not-there.py") == nil)   // a missing file is an answer, not a crash
    }
}
