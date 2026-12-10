import Foundation
import Testing
@testable import HmunmawiApp

/// SafariAuto: one lock, tagged tabs found by tag (never by position), leftovers swept (no Safari needed).
@Suite struct SafariAutoTests {
    @Test func tagsCarryOwnerJobAndTime() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let tag = SafariAuto.newTag(job: "zoho mail!", now: now)
        #expect(tag.hasPrefix("hm-auto:app:zohomail:1795000000:"))
        #expect(SafariAuto.tagAge(tag, now: now.addingTimeInterval(30)) == 30)
        #expect(SafariAuto.tagAge("something-else") == nil)
    }

    @Test func onlyOldOrLegacyTagsAreLeftovers() {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        #expect(SafariAuto.isLeftover("hmwatch", now: now))
        #expect(SafariAuto.isLeftover("hm-uf-1795000000-1234", now: now))
        #expect(SafariAuto.isLeftover("hm-auto:hub:x_unfollow:1794999700:1111", now: now))      // five minutes old
        #expect(!SafariAuto.isLeftover("hm-auto:hub:x_unfollow:1794999980:1111", now: now))     // a live session
        #expect(!SafariAuto.isLeftover("the-sites-own-name", now: now))                          // never your pages
        #expect(!SafariAuto.isLeftover("", now: now))
    }

    @Test func onlyPlainHttpsAddressesOpen() {
        #expect(SafariAuto.isPlainHTTPS("https://x.com/someone"))
        #expect(SafariAuto.isPlainHTTPS("https://mail.zoho.in/zm/#mail/views/all"))
        for bad in ["http://x.com/a", "https://x.com/a b", "https://x.com/\"; do shell script", "javascript:alert(1)", "https://x.com/a\\b"] {
            #expect(!SafariAuto.isPlainHTTPS(bad), "\(bad)")
        }
        #expect(SafariAuto.host(of: "https://mail.zoho.in/zm/#x") == "mail.zoho.in")
    }

    @Test func theLockKeepsASecondJobOutUntilTheFirstIsDone() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "safari-lock-\(UUID().uuidString).lock")
        defer { try? FileManager.default.removeItem(at: path) }
        let a = SafariAuto.Lock(path: path), b = SafariAuto.Lock(path: path)
        try await a.acquire(timeout: 1)
        await #expect(throws: SafariAuto.Failure.busy) { try await b.acquire(timeout: 0.3, poll: 0.05) }
        a.release()
        try await b.acquire(timeout: 1)
        b.release()
    }

    @Test func aLockIsFreedWhenItsOwnerGoesAway() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "safari-lock-\(UUID().uuidString).lock")
        defer { try? FileManager.default.removeItem(at: path) }
        do { let a = SafariAuto.Lock(path: path); try await a.acquire(timeout: 1) }       // dropped without release()
        let b = SafariAuto.Lock(path: path)
        try await b.acquire(timeout: 1)
        b.release()
    }

    @Test func tabsAreFoundByTagFirstAndByPositionOnlyWhenTheTagIsGoneAndTheSiteIsAllowed() {
        let script = SafariAuto.actScript
        #expect(SafariAuto.closeScript == script)
        // 1. by tag; 2. only then by the recorded window and position, never "the last/front tab".
        #expect(script.contains("window.name") && script.contains("is tag then"))
        #expect(!script.contains("last tab") && !script.contains("front") && !script.contains("current tab"))
        // The fallback needs an allowed address and a blank name (no other job's tag), and it tags the tab again.
        #expect(script.contains("tab idx of w") && script.contains("good") && script.contains("nm is \"\""))
        #expect(script.contains("window.name='\" & tag"))
        // Finding and acting are one call, so a tab closing in between can't leave a stale position ("Invalid index").
        #expect(script.contains("set found to") && script.contains("return \"__NOTAB__\""))
        #expect(!script.contains("my findTab"))
        #expect(SafariAuto.openScript.contains("on error errMsg") && SafariAuto.openScript.contains("close t"))
        #expect(SafariAuto.openScript.contains("window.name='\" & tag"))
        // Nothing here touches pages outside the allowed hosts: the sweep lists only tabs on them.
        #expect(SafariAuto.sweepHosts.contains("x.com") && !SafariAuto.sweepHosts.contains("github.com"))
    }

    @Test func listingScriptsUseARealTabCharacter() {
        // Inside `tell application "Safari"` the word `tab` is Safari's tab class, not a tab character: a listing built
        // with it never parses, and the sweep of leftover tabs silently did nothing (found 10 Dec 2026).
        for script in [SafariAuto.listScript, SafariAuto.peekScript] {
            #expect(script.contains("(ASCII character 9)") && !script.contains("& tab &"))
        }
    }
}
