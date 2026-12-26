import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// The published page says what each figure covers, names the app it belongs to, and shows no made-up numbers.
@Suite(.serialized) @MainActor struct PortalHonestLabelsTests {
    private func ev(_ id: Int64, _ kind: String, _ app: String, _ p: [String: JSONValue]) -> StoredEvent {
        StoredEvent(id: id, source: "scriptfeed", kind: kind, app: app, payload: .object(p), occurredAt: 1000 + id)
    }
    private func model(_ rows: [StoredEvent]) -> AppModel {
        let m = AppModel()
        m.seedSnapshotCacheForTesting(Dictionary(grouping: rows, by: \.kind))
        return m
    }
    private func months(partial: Bool = false) -> StoredEvent {
        ev(1, "earnings.months", "All apps", ["months": .array([
            .object(["label": .string("Oct 2026"), "usd": .number(100), "partial": .bool(false)]),
            .object(["label": .string("Nov 2026"), "usd": .number(50), "partial": .bool(partial)])])])
    }

    @Test func earningsNameTheMonthsTheyCover() throws {
        let s = try #require(PortalPublisher.extraSections(model([months()])).first { $0.id == "earnings" })
        #expect(s.unit == "earned, Oct 2026 to Nov 2026, after Apple's cut" && s.headline?.hasPrefix("≥") == false)
        let short = try #require(PortalPublisher.extraSections(model([months(partial: true)])).first { $0.id == "earnings" })
        #expect(short.headline?.hasPrefix("≥ ") == true)
    }

    @Test func lifetimeEarningsWinOverTheMonths() throws {
        let life = ev(2, "money.lifetime_inr", "All apps", ["net": .number(900), "range": .string("2026-01 to 2026-12-24")])
        let s = try #require(PortalPublisher.extraSections(model([months(), life])).first { $0.id == "earnings" })
        #expect(s.headline == Money.shared.format(900, from: "INR", decimals: 0))
        #expect(s.unit?.contains("Jan 2026 to") == true && s.unit?.contains("24") == true)
        #expect(s.footnote?.contains("Nov 2026") == true)
    }

    @Test func percentagesAreNeverMultiplied() {
        #expect(PortalPublisher.pct(0.8) == "0.8%" && PortalPublisher.figure(1, "percent") == "1%")
        #expect(PortalPublisher.share(0.143) == "14.3%" && PortalPublisher.pct(43.8) == "43.8%")
    }

    @Test func viewsThatXDidNotGiveAreLeftOut() {
        let glance: JSONValue = .object(["articles": .array([
            .object(["title": .string("Quiet hours"), "url": .string("https://x.com/example/status/1"), "views": .number(0), "likes": .number(14)])])])
        #expect(PortalPublisher.xRows(glance).first?.views == nil && PortalPublisher.xRows(glance).first?.likes == 14)
        #expect(GrowthPage.xGlance(glance).first?.value.contains("views") == false)
    }

    @Test func theNextCertificateIsTheSoonestOne() throws {
        func cert(_ t: String, _ d: String) -> JSONValue { .object(["kind": .string("Certificate"), "type": .string(t), "expires": .string(d)]) }
        let m = model([ev(1, "account.snapshot", "Apple", ["next_certificate_expiry": .string("2099-12-13"), "devices": .number(2)]),
                       ev(2, "expiry.snapshot", "Apple", ["items": .array([cert("DEVELOPER_ID_APPLICATION_G2", "2099-12-13"), cert("DEVELOPMENT", "2099-03-19")])])])
        let s = try #require(PortalPublisher.extraSections(m).first { $0.id == "account" })
        #expect(s.stats.first { $0.label == "Next certificate expires" }?.value.contains("Mar") == true)
        #expect(s.lines.contains { $0.hasPrefix("Development certificate") } && s.lines.contains { $0.hasPrefix("Developer ID certificate") })
    }

    @Test func everySectionIsThereAndNamesItsApp() {
        var rows = [ev(1, "app.snapshot", "Hill Trails", [:]), ev(2, "app.snapshot", "Tide Clock", [:])]
        for i in 0..<14 {
            rows.append(ev(Int64(10 + i), "section.snapshot", "Website", ["id": .string("w\(i)"), "title": .string("Part \(i)"),
                                                                       "outcome": .string("All fine."), "order": .number(Double(i))]))
        }
        rows.append(ev(40, "section.snapshot", "Tide Clock", ["id": .string("ren"), "title": .string("Renewals"), "outcome": .string("4 of 10 renew"), "order": .number(99)]))
        rows.append(ev(41, "section.snapshot", "Tide Clock", ["id": .string("in"), "title": .string("Tide Clock in-app"), "outcome": .string("Busy"), "order": .number(98)]))
        let shown = PortalPublisher.page(model(rows)).sections
        #expect(shown.contains { $0.title == "Tide Clock in-app" })
        #expect(shown.contains { $0.title == "Renewals · Tide Clock" && $0.meaning == "4 of 10 renew." })
        #expect(shown.filter { $0.title.hasPrefix("Part ") }.count == 14 && !shown.contains { $0.meaning?.hasSuffix("..") == true })
    }

    @Test func aSitesSectionNamesTheSiteAndSharedOnesDoNot() {
        func part(_ id: Int64, _ app: String, _ title: String) -> StoredEvent {
            ev(id, "section.snapshot", app, ["id": .string("p\(id)"), "title": .string(title), "outcome": .string("Fine")])
        }
        let shown = PortalPublisher.page(model([part(1, "harbour.example", "Blog posts"), part(2, "Tide Clock", "Users"),
                                                part(3, "All apps", "This week"), part(4, "Mac", "Messages")])).sections.map(\.title)
        #expect(shown.contains("Blog posts · harbour.example") && shown.contains("Users · Tide Clock"))
        #expect(shown.contains("This week") && shown.contains("Messages"))
        let one = PortalPublisher.page(model([part(1, "harbour.example", "Blog posts")])).sections.map(\.title)
        #expect(one.contains("Blog posts"))
    }

    @Test func theMostSeriousProblemComesFirstAndSaysItsDays() throws {
        let m = model([ev(1, "attention.items", "Tide Clock", ["items": .array([
            .object(["title": .string("One low rating"), "severity": .string("medium")]),
            .object(["title": .string("Crashes at 97%"), "severity": .string("high"), "outcome": .string("3 of 100 sessions in 90 days"), "action": .string("Fix it")])])])])
        let s = try #require(PortalPublisher.extraSections(m).first { $0.id == "attention" })
        #expect(s.lines == ["Tide Clock: Crashes at 97% · 3 of 100 sessions in 90 days → Fix it", "Tide Clock: One low rating"])
    }

    @Test func crashFreeAndVideoViewsSayTheirDays() throws {
        let day = Date.now.addingTimeInterval(-86_400).formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
        let m = model([ev(2, "growth.youtube", "Example Channel", ["views": .number(500)])])
        let search = model([ev(3, "growth.search", "harbour.example", ["impressions_28d": .number(90)])])
        #expect(PortalPublisher.extraSections(search).contains { $0.title == "Google Search · harbour.example" })
        let crash = ev(1, "crash.daily", "Tide Clock", ["day": .string(day), "sessions": .number(200), "crashed": .number(1)])
        #expect(PortalPublisher.crashFreeLabel([crash]) == "Crash-free sessions, last 7 full days")
        #expect(PortalPublisher.crashFreeLabel([]) == "Crash-free sessions")
        #expect(PortalPublisher.extraSections(m).first { $0.id == "youtube" }?.tiles.first?.unit == "views, all time")
    }

    @Test func theListOfProblemsStaysOutOfAPublicCopy() {
        let m = model([ev(1, "attention.items", "Tide Clock", ["items": .array([.object(["title": .string("Crash on launch")])])])])
        let page = PortalBuilder.publicSafe(PortalPublisher.page(m))
        #expect(!PortalBuilder.html(page, css: "").contains("Crash on launch"))
    }
}
