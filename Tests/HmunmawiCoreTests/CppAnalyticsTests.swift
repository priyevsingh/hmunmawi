import Foundation
import Testing
import HmunmawiProtocol
@testable import HmunmawiCore
@testable import HmunmawiPluginKit

@Suite struct CppAnalyticsTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func ascManifest() throws -> PluginManifest {
        let data = try Data(contentsOf: root.appending(path: "AddOns/appstoreconnect/manifest.json"))
        return try JSONDecoder().decode(PluginManifest.self, from: data)
    }

    @Test func networkGateBlocksSecretsToS3AndBlocksUnlistedS3Buckets() throws {
        let manifest = try ascManifest()
        let secrets = MemorySecretStore([
            "appstoreconnect/keyID": "ABC12345",
            "appstoreconnect/issuerID": "00000000-0000-0000-0000-000000000000",
            "appstoreconnect/privateKey": "-----BEGIN PRIVATE KEY-----\nTEST\n-----END PRIVATE KEY-----",
        ])
        let gate = NetworkGate(secrets: secrets)

        let goodReq = try gate.buildRequest(
            HTTPRequestSpec(url: "https://asp-us-west-2.s3.us-west-2.amazonaws.com/segment.csv.gz?X-Amz-Signature=ok"),
            for: manifest
        )
        #expect(goodReq.url?.host == "asp-us-west-2.s3.us-west-2.amazonaws.com")

        #expect(throws: WireError.self) {
            _ = try gate.buildRequest(
                HTTPRequestSpec(
                    url: "https://asp-us-west-2.s3.us-west-2.amazonaws.com/segment.csv.gz",
                    headers: ["Authorization": "Bearer {{asc-jwt}}"]
                ),
                for: manifest
            )
        }

        #expect(throws: WireError.self) {
            _ = try gate.buildRequest(
                HTTPRequestSpec(url: "https://evil.s3.us-west-2.amazonaws.com/segment.csv.gz"),
                for: manifest
            )
        }
    }

    private final class ClockBox: @unchecked Sendable {
        var value: Millis = 1_000
    }

    @Test func storeUpsertsCppAnalyticsInPlaceAndAdvancesWindowEpoch() async throws {
        let clock = ClockBox()
        let store = try Store(path: ":memory:", now: { clock.value })
        let rule = Rule(id: "no-alert", when: "cpp_analytics.snapshot",
                        actions: [RuleAction(action: "notify", resource: "ntfy")], approval: .auto, dryRun: false)
        let key = "appstoreconnect:cpp-analytics-6760609127"

        let first = Event(source: "appstoreconnect", kind: "cpp_analytics.snapshot", app: "Body Vitals",
                          payload: .object(["app_id": .string("6760609127"), "state": .string("pending_first_report")]),
                          occurredAt: 1_000, dedupeKey: key)
        let res1 = try await store.ingest(first, rules: [rule])
        #expect(res1.duplicate == false)
        #expect(res1.jobIDs.isEmpty)

        var window = EventWindow(days: 8)
        _ = try await window.update(from: store, now: 5_000)
        let initialEpoch = window.epoch
        #expect(window.rows.first?.payload[path: "state"]?.string == "pending_first_report")

        clock.value = 2_000
        let second = Event(source: "appstoreconnect", kind: "cpp_analytics.snapshot", app: "Body Vitals",
                           payload: .object(["app_id": .string("6760609127"), "state": .string("ready"), "synced_days": .number(7)]),
                           occurredAt: 2_000, dedupeKey: key)
        let res2 = try await store.ingest(second, rules: [rule])
        #expect(res2.eventID == res1.eventID)
        #expect(res2.duplicate == false)
        #expect(res2.jobIDs.isEmpty)

        _ = try await window.update(from: store, now: 5_000)
        #expect(window.epoch > initialEpoch)
        #expect(window.rows.first?.payload[path: "state"]?.string == "ready")
    }

    @Test func discoveryTSVParsesReorderedColumnsAndDefaultAliases() throws {
        // Reordered columns with UTF-8 BOM, mixed case, and all 3 Apple default page strings.
        let tsv = "\u{FEFF}" + [
            "Counts\tPage Title\tEvent\tPage Type\tSource Type\tUnique Counts",
            "120\tDefault product page\tPage view\tProduct page\tApp Store Search\t100",
            "30\tDefault custom product page\tPage view\tStore sheet\tApp Store Browse\t25",
            "10\tDefault page\tPage view\tProduct page\tApp Store Search\t8",
            "500\tNo page\tImpression\tNo page\tApp Store Search\t450",
            "85\tSleep & Recovery\tPage view\tProduct page\tWeb Referrer\t80",
            "210\tSleep & Recovery\tImpression\tProduct page\tWeb Referrer\t190",
            "14\tSome In-App Event\tPage view\tIn-app event\tApp Store Search\t12",
        ].joined(separator: "\n")

        var day: [String: CppAnalyticsMath.PageDayMetrics] = [:]
        try CppAnalyticsMath.parseDiscoveryTSV(tsv, into: &day)

        let def = day["__default__"]
        #expect(def?.views == 160)
        #expect(def?.uniqueViews == 133)
        #expect(CppAnalyticsMath.topSource(for: def!) == "App Store Search")

        let cpp = day["sleep & recovery"]
        #expect(cpp?.views == 85)
        #expect(cpp?.impressions == 210)
        #expect(CppAnalyticsMath.topSource(for: cpp!) == "Web Referrer")

        #expect(day["no page"] == nil)
        #expect(day["some in-app event"] == nil)
    }

    @Test func downloadsTSVExcludesAutoUpdatesAndRestores() throws {
        let tsv = [
            "Date\tDownload Type\tPage Type\tPage Title\tSource Type\tCounts",
            "2026-12-14\tFirst-time download\tProduct page\tSleep & Recovery\tWeb Referrer\t12",
            "2026-12-14\tRedownload\tProduct page\tSleep & Recovery\tWeb Referrer\t3",
            "2026-12-14\tAuto-update\tProduct page\tDefault product page\tUnavailable\t950",
            "2026-12-14\tManual update\tProduct page\tDefault custom product page\tUnavailable\t42",
            "2026-12-14\tRestore\tProduct page\tSleep & Recovery\tUnavailable\t99",
            "2026-12-14\tFirst-time download\tProduct page\tDefault page\tApp Store Search\t20",
        ].joined(separator: "\n")

        var day: [String: CppAnalyticsMath.PageDayMetrics] = [:]
        try CppAnalyticsMath.parseDownloadsTSV(tsv, into: &day)

        #expect(day["sleep & recovery"]?.downloads == 15)
        #expect(day["__default__"]?.downloads == 20)
    }

    @Test func cvrZeroDivisionAndCachePruningAreSafe() throws {
        #expect(CppAnalyticsMath.safeCVR(downloads: 5, views: 0) == nil)
        #expect(CppAnalyticsMath.safeCVR(downloads: 18, views: 100) == 0.18)

        let now = try Date("2026-12-16T12:00:00Z", strategy: .iso8601)
        var cache = CppAnalyticsMath.DailyCache(
            doneInstances: ["disc|old": "2026-10-01", "disc|recent": "2026-12-14"],
            days: ["2026-10-01": ["__default__": .init(views: 10)], "2026-12-14": ["__default__": .init(views: 20)]]
        )
        CppAnalyticsMath.pruneDailyCache(&cache, from: now)
        #expect(cache.days["2026-10-01"] == nil)
        #expect(cache.days["2026-12-14"]?.values.first?.views == 20)
        #expect(cache.doneInstances["disc|old"] == nil)
        #expect(cache.doneInstances["disc|recent"] == "2026-12-14")
    }
}
