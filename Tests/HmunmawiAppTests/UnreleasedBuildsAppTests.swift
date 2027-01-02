import Foundation
import HmunmawiCore
import Testing
@testable import HmunmawiApp

/// Every screen reads crash rows through the same rule: a build that wasn't on the App Store yet doesn't count.
@Suite(.serialized) @MainActor struct UnreleasedBuildsAppTests {
    @Test func theScreensSeeOnlyReleasedBuilds() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-unreleased-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appending(path: "t.sqlite").path)
        let now = Millis(Date.now.timeIntervalSince1970 * 1000), dayMs: Millis = 86_400_000
        let end = now / dayMs * dayMs - 1, day = DayNumber.day(Int(now / dayMs) - 1)
        func put(_ source: String, _ kind: String, _ app: String, _ at: Millis, _ p: [String: JSONValue]) async throws {
            _ = try await store.ingest(Event(source: source, kind: kind, app: app, payload: .object(p), occurredAt: at, dedupeKey: "\(kind)-\(at)"), rules: [])
        }
        // The version list is older than the days kept in memory, as for an app without recent changes.
        try await put("appstoreconnect", "versions.snapshot", "Tide Clock: Sea Times", now - 30 * dayMs, ["app_id": .string("1"), "versions": .array([
            .object(["version": .string("2.0"), "state": .string("READY_FOR_DISTRIBUTION")])])])
        try await put("appstoreconnect", "release.snapshot", "Tide Clock: Sea Times", now, [
            "live": .bool(true), "live_version": .string("2.0"), "version": .string("2.1"), "state": .string("WAITING_FOR_REVIEW")])
        try await put("sentry", "crash.daily", "Tide Clock", end, [
            "day": .string(day), "sessions": .number(60), "crashed": .number(20), "crashed_users": .number(2), "environments": .string("production"),
            "releases": .array([.object(["release": .string("clock@2.0+20"), "sessions": .number(40), "crashed": .number(1), "crashed_users": .number(1)]),
                                .object(["release": .string("clock@2.1+23"), "sessions": .number(20), "crashed": .number(19), "crashed_users": .number(1)])])])
        let model = AppModel(supportDirectory: dir, runsEngine: false)
        await model.attachTestStore(store)
        let app = try #require(CrashFree.apps(model.events).first)
        #expect(app.sessions == 40 && app.crashed == 1 && !app.needsFixing)
        // What an agent or a report reads straight from the store follows the same rule.
        let raw = try await store.events(kind: "crash.daily", since: 0)
        #expect(raw[0].payload[path: "crashed"]?.number == 20)
        #expect(model.withoutUnreleased(raw)[0].payload[path: "crashed"]?.number == 1)
    }
}
