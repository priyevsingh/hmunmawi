import Foundation
import Testing
import HmunmawiCore
@testable import HmunmawiApp

/// Numbers and texts say only what was measured (Dec 2026 audit).
@Suite struct WebsiteCheckTests {
    let now = Date(timeIntervalSince1970: 1_797_069_600)

    @Test func nothingWatchingIsNotCheckedNeverUp() {
        let w = WebsiteCheck.make(downNote: nil, watching: false, answers: [], now: now)
        let info = InfoModel(icon: .symbol("globe"), tint: Brand.good, title: "Website")
        #expect(HealthCheck.Check(id: "s", symbol: "globe", title: "Website", value: w.headline, unknown: true, detail: info).mark == "minus.circle")
        #expect(HealthCheck.Check(id: "s", symbol: "globe", title: "Website", value: "Up", detail: info).mark == "checkmark.circle.fill")
        #expect(w.state == .notChecked && w.headline == "Not checked")
        #expect(w.detail.contains("Watch your website"))
    }

    @Test func anOldAnswerSaysNothingAboutNow() {
        let old = WebsiteCheck.Answer(at: now.addingTimeInterval(-90_000), up: true, host: "example.com")
        #expect(WebsiteCheck.make(downNote: nil, watching: true, answers: [old], now: now).state == .notChecked)
    }

    @Test func theLastAnswerDecides() {
        let up = WebsiteCheck.Answer(at: now.addingTimeInterval(-600), up: true, host: "example.com")
        let down = WebsiteCheck.Answer(at: now.addingTimeInterval(-300), up: false, host: "example.org")
        #expect(WebsiteCheck.make(downNote: nil, watching: true, answers: [up], now: now).state == .up)
        let both = WebsiteCheck.make(downNote: nil, watching: true, answers: [up, down], now: now)
        #expect(both.state == .down && both.detail.contains("example.org"))
        #expect(WebsiteCheck.make(downNote: "example.com has pages down", watching: false, answers: [up], now: now).state == .down)
    }

    @Test func scriptSiteUpCountsAndReportsPageCountHonestly() {
        let multi = WebsiteCheck.Answer(at: now.addingTimeInterval(-600), up: true, host: "example.com", pages: 42)
        let wMulti = WebsiteCheck.make(downNote: nil, watching: false, answers: [multi], now: now)
        #expect(wMulti.state == .up && wMulti.headline == "Up")
        #expect(wMulti.detail.contains("example.com") && wMulti.detail.contains("42 pages checked."))

        let unspecified = WebsiteCheck.Answer(at: now.addingTimeInterval(-600), up: true, host: "example.com")
        let wUnspecified = WebsiteCheck.make(downNote: nil, watching: false, answers: [unspecified], now: now)
        #expect(wUnspecified.state == .up && !wUnspecified.detail.contains("One page is checked"))

        let stale = WebsiteCheck.Answer(at: now.addingTimeInterval(-90_000), up: true, host: "example.com", pages: 42)
        #expect(WebsiteCheck.make(downNote: nil, watching: false, answers: [stale], now: now).state == .notChecked)
    }
}

@Suite struct ReleaseSourcePrecedenceTests {
    @MainActor @Test func directAppStoreConnectSnapshotBeatsNewerScriptFeedSnapshot() {
        let direct = StoredEvent(
            id: 1, source: "appstoreconnect", kind: "release.snapshot", app: "Sample App: Tools",
            payload: .object(["live": .bool(true), "live_version": .string("2.1"), "live_state": .string("READY_FOR_DISTRIBUTION")]),
            occurredAt: 1_797_990_000_000
        )
        let staleFeed = StoredEvent(
            id: 2, source: "scriptfeed", kind: "release.snapshot", app: "Sample App",
            payload: .object(["live": .bool(true), "live_version": .string("2.0"), "version": .string("2.1"),
                              "state": .string("WAITING_FOR_REVIEW"), "build": .string("42")]),
            occurredAt: 1_797_999_000_000
        )
        #expect(ComingSoon.releases(from: [direct, staleFeed]).isEmpty)
        #expect(ComingSoon.releases(from: [staleFeed, direct]).isEmpty)
        #expect(ComingSoon.releases(from: [staleFeed]).count == 1)
    }
}

@Suite struct SentenceCapitalTests {
    @Test func appAndProductNamesKeepTheirCapital() {
        #expect(StoryCards.midSentence("RepCounter downloads are up", names: ["RepCounter"]) == "RepCounter downloads are up")
        #expect(StoryCards.midSentence("Sample Tours seen on Google up", names: ["Sample Tours"]) == "Sample Tours seen on Google up")
        #expect(StoryCards.midSentence("Google clicks are up") == "Google clicks are up")
        #expect(StoryCards.midSentence("Sales are up", names: ["Sale"]) == "sales are up")
    }
}

/// Every address the app or an add-on contacts is named in PRIVACY.md.
@Suite struct PrivacyHostsTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Addresses that are only opened in your browser, shown as text or used in an example: the app itself sends nothing there.
    static let linksOnly: Set<String> = [
        "appstoreconnect.apple.com", "apps.apple.com", "console.cloud.google.com", "platform.openai.com", "platform.claude.com",
        "console.mistral.ai", "console.groq.com", "developers.cloudflare.com", "news.ycombinator.com", "bsky.app", "youtu.be", "www.youtube.com",
        "www.saashub.com", "howardhinnant.github.io", "indieappsales.com", "indiegoodies.com", "rarebigdeal.com", "apps.deals",
    ]
    /// Named in PRIVACY.md by service instead of by address.
    static let byName: [String: String] = [
        "api.cloudflare.com": "Cloudflare", "api.appstoreconnect.apple.com": "App Store Connect", "www.googleapis.com": "Google Search Console",
        "oauth2.googleapis.com": "YouTube", "ntfy.sh": "ntfy", "ssl.bing.com": "Bing", "api.revenuecat.com": "RevenueCat",
        "public.api.bsky.app": "Bluesky", "hn.algolia.com": "Hacker News", "mail.zoho.in": "Zoho Mail",
        "developer.apple.com": "Apple Developer news feed", "www.apple.com": "Apple's system status page", "apple.com": "apple.com",
        "www.cloudflare.com": "cloudflare.com/cdn-cgi/trace", "generativelanguage.googleapis.com": "The AI provider you choose",
        "api.mistral.ai": "The AI provider you choose", "api.groq.com": "The AI provider you choose",
        "claude.ai": "Each service's own website", "openai.com": "Each service's own website", "grok.com": "Each service's own website",
        "cursor.com": "Each service's own website", "us.sentry.io": "Sentry", "de.sentry.io": "Sentry",
        "us.posthog.com": "PostHog", "eu.posthog.com": "PostHog",
    ]

    @Test func everyContactedAddressIsInThePrivacyPage() throws {
        let privacy = try String(contentsOf: Self.root.appending(path: "PRIVACY.md"), encoding: .utf8)
        var hosts: [String: String] = [:]
        let fm = FileManager.default
        for folder in ["Sources", "AddOns"] {
            let files = fm.enumerator(at: Self.root.appending(path: folder), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for f in files where ["swift", "py"].contains(f.pathExtension) {
                let text = try String(contentsOf: f, encoding: .utf8)
                for m in text.matches(of: /https:\/\/([A-Za-z0-9][A-Za-z0-9.-]*\.[a-z]{2,})/) { hosts[String(m.output.1).lowercased()] = f.lastPathComponent }
            }
            for f in files where f.lastPathComponent == "manifest.json" {
                let d = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any]
                for h in (d?["permissions"] as? [String: Any])?["hosts"] as? [String] ?? [] { hosts[h.lowercased()] = "\(f.deletingLastPathComponent().lastPathComponent) manifest" }
            }
        }
        #expect(hosts.count > 30)   // the scan really found them
        for (h, file) in hosts.sorted(by: { $0.key < $1.key }) {
            if h.contains("example.") || h.hasPrefix("my-portal.") || h == "mysite.com" || Self.linksOnly.contains(h) { continue }
            #expect(privacy.contains(h) || Self.byName[h].map(privacy.contains) == true, "\(h) (\(file)) is contacted but not in PRIVACY.md")
        }
    }
}
