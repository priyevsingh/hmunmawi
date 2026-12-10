import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct SafariTabLedgerTests {
    static let t0: TimeInterval = 1_800_000_000
    static func entry(_ tag: String = "hm-auto:app:x_read:1:1", at: TimeInterval = t0, unmatched: Bool = false) -> SafariTabLedger.Entry {
        .init(tag: tag, job: "x_read", windowID: 7, index: 4, needle: "x.com", origin: "https://x.com", at: at, unmatched: unmatched)
    }

    @Test func originIsSchemeAndHost() {
        #expect(SafariTabLedger.origin(of: "https://Mail.Zoho.in/zm/#mail/views/all") == "https://mail.zoho.in")
        #expect(SafariTabLedger.origin(of: "https://x.com/ps?x=1") == "https://x.com")
    }

    @Test func recordRemovePruneAndRoundTrip() throws {
        var f = SafariTabLedger.File()
        f = SafariTabLedger.recording(Self.entry("a"), in: f, now: Self.t0)
        f = SafariTabLedger.recording(Self.entry("b"), in: f, now: Self.t0)
        f = SafariTabLedger.recording(Self.entry("a"), in: f, now: Self.t0)          // same tag again: one note
        #expect(f.tabs.map(\.tag).sorted() == ["a", "b"])
        f = SafariTabLedger.removing(tag: "a", from: f)
        #expect(f.tabs.map(\.tag) == ["b"])
        #expect(SafariTabLedger.pruned(f, now: Self.t0 + SafariTabLedger.keepFor + 1).tabs.isEmpty)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        SafariTabLedger.save(f, to: url)
        #expect(SafariTabLedger.load(url) == f)
        #expect(SafariTabLedger.load(url.appendingPathExtension("missing")).tabs.isEmpty)
    }

    @Test func theFileUsesTheKeysTheHubScriptsWrite() throws {
        let json = #"{"version":1,"tabs":[{"tag":"t","job":"j","wid":9,"index":2,"needle":"zoho.","origin":"https://mail.zoho.in","at":1.5,"unmatched":false}]}"#
        let f = try JSONDecoder().decode(SafariTabLedger.File.self, from: Data(json.utf8))
        #expect(f.tabs.first?.windowID == 9 && f.tabs.first?.index == 2)
        #expect(String(decoding: try JSONEncoder().encode(f), as: UTF8.self).contains("\"wid\":9"))
    }

    @Test func aYoungNoteIsLeftAloneAndAnOldOneForgotten() {
        let e = Self.entry()
        let same = SafariTabLedger.Peek(url: "https://x.com/ps", name: "")
        #expect(SafariTabLedger.decide(e, peek: same, now: Self.t0 + 30) == .wait)
        #expect(SafariTabLedger.decide(e, peek: same, now: Self.t0 + SafariTabLedger.keepFor + 5) == .forget)
    }

    @Test func aTabThatLostItsTagOnTheSameSiteIsClosed() {
        let e = Self.entry(), now = Self.t0 + 300
        #expect(SafariTabLedger.decide(e, peek: .init(url: "https://x.com/example_user", name: ""), now: now) == .close)
        #expect(SafariTabLedger.decide(e, peek: .init(url: "https://x.com/anything", name: "missing value"), now: now) == .close)
        #expect(SafariTabLedger.decide(e, peek: .init(url: "https://x.com/ps", name: e.tag), now: now) == .close)   // still ours
    }

    @Test func yourOwnTabIsNeverClosedByGuessing() {
        let e = Self.entry(), now = Self.t0 + 300
        // Another job's tag on it: a tab that job is using right now; ours is gone and the place was reused.
        #expect(SafariTabLedger.decide(e, peek: .init(url: "https://x.com/ps", name: "hm-auto:app:zoho_mail:9:9"), now: now) == .forget)
        // A different site now at that place: our tab is gone, the place was reused (forget, close nothing).
        #expect(SafariTabLedger.decide(e, peek: .init(url: "https://apple.com/", name: ""), now: now) == .forget)
        // The tab is gone.
        #expect(SafariTabLedger.decide(e, peek: nil, now: now) == .forget)
        // The page moved to another host of the same family (a sign-in page): blank name, other origin: show, don't guess.
        let z = SafariTabLedger.Entry(tag: "z", job: "zoho_mail", windowID: 1, index: 2, needle: "zoho.", origin: "https://mail.zoho.in", at: Self.t0)
        #expect(SafariTabLedger.decide(z, peek: .init(url: "https://accounts.zoho.in/signin", name: ""), now: now) == .unmatched)
    }

    @Test func theCloseButtonMayCloseWhatItListsButNotAnotherJobsTab() {
        let z = SafariTabLedger.Entry(tag: "z", job: "zoho_mail", windowID: 1, index: 2, needle: "zoho.", origin: "https://mail.zoho.in", at: Self.t0)
        // Listed because the page moved to another host of the same family with a blank name: the owner may close it.
        #expect(SafariTabLedger.mayCloseByHand(z, peek: .init(url: "https://accounts.zoho.in/signin", name: "")))
        #expect(SafariTabLedger.mayCloseByHand(z, peek: .init(url: "https://mail.zoho.in/zm/", name: "z")))
        // Never another job's tag, another site, or a place that now holds something else.
        #expect(!SafariTabLedger.mayCloseByHand(z, peek: .init(url: "https://mail.zoho.in/zm/", name: "hm-auto:app:x_read:1:1")))
        #expect(!SafariTabLedger.mayCloseByHand(z, peek: .init(url: "https://apple.com/", name: "")))
    }
}
