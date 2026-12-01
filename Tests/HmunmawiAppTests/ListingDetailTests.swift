import Foundation
import Testing
@testable import HmunmawiApp

@Suite struct ListingDetailTests {
    private func item(url: String? = "https://macmenubar.com/hmunmawi", status: String? = "submitted",
                      notes: String? = nil, updated: String? = nil, followUp: String? = nil,
                      followedUpOn: String? = nil, contact: String? = nil, subject: String? = nil,
                      source: String? = nil, type: String = "directory") -> OItem {
        OItem(id: "macmenubar|Hmunmawi|directory", outlet: "MacMenuBar", app: "Hmunmawi", type: type,
              status: status ?? "", date: "2026-12-01", followUp: followUp, followedUpOn: followedUpOn,
              url: url, contact: contact, subject: subject, notes: notes, source: source, updated: updated)
    }

    @Test func missingFieldsAreLabelledNeverBlankOrZero() {
        let empty = item(url: nil, status: "", notes: "", updated: nil, followUp: nil, contact: "", subject: "", source: "")
        #expect(ListingFields.text(empty.status, empty: "Status not recorded") == "Status not recorded")
        #expect(ListingFields.text(empty.notes, empty: "None") == "None")
        #expect(ListingFields.text(empty.source, empty: "Not recorded") == "Not recorded")
        #expect(ListingFields.text(empty.contact, empty: "None") == "None")
        #expect(ListingFields.text(empty.subject, empty: "None") == "None")
        #expect(ListingFields.text(empty.updated, empty: "Not recorded") == "Not recorded")
        #expect(ListingFields.followUpSent(empty) == "No follow-up")
        #expect(ListingFields.url(empty) == nil)
        let pending = item(url: "", followUp: "2026-12-08")
        #expect(ListingFields.followUpSent(pending) == "Not sent")
        #expect(ListingFields.url(pending) == nil)
        let sent = item(followUp: "2026-12-08", followedUpOn: "2026-12-01")
        #expect(ListingFields.followUpSent(sent).contains("Sent"))
        #expect(!ListingFields.followUpSent(sent).isEmpty)
        #expect(ListingFields.url(item())?.absoluteString == "https://macmenubar.com/hmunmawi")
        #expect(ListingFields.url(item(url: "javascript:alert(1)")) == nil)
        #expect(ListingFields.url(item(url: "mailto:hello@example.com")) == nil)
    }
    @Test func noURLUsesNoPublicPageCopyAndCannotCopyLink() {
        let empty = item(url: nil)
        #expect(ListingFields.url(empty) == nil)
        #expect(ListingFields.noPublicPage == "No public page yet")
        #expect(!ListingFields.copyLink(empty))
        #expect(ListingFields.followUpSent(empty) == "No follow-up")
        #expect(!ListingFields.noPublicPage.contains("\n"))
    }

    @Test func listingsExpandControlFitsInTheDefaultCard() {
        #expect(InboxPage.listingsCollapsedLimit == 9)
        #expect(InboxPage.listingsCollapsedLimit < 12)
    }
}
