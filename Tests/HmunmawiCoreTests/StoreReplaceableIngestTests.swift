import Foundation
import Testing
import HmunmawiProtocol
@testable import HmunmawiCore

struct StoreReplaceableIngestTests {
    @Test func aCurrentReleaseSnapshotIsUpsertedAndDoesNotRunRules() async throws {
        let store = try Store(path: ":memory:")
        let key = "appstoreconnect:" + ReleaseStage.snapshotDedupeKey(appID: "123")
        let first = Event(source: "appstoreconnect", kind: ReleaseStage.snapshotKind, app: "Body Vitals",
                          payload: .object(["state": .string("PREPARE_FOR_SUBMISSION"), "build": .string("186")]),
                          occurredAt: 1_000, dedupeKey: key)
        let rule = Rule(id: "should-not-fire", when: ReleaseStage.snapshotKind,
                        actions: [RuleAction(action: "notify", resource: "ntfy")], approval: .auto, dryRun: false)
        let a = try await store.ingest(first, rules: [rule])
        #expect(a.duplicate == false)
        #expect(a.jobIDs.isEmpty)
        let id = a.eventID
        #expect(id != nil)

        let second = Event(source: "appstoreconnect", kind: ReleaseStage.snapshotKind, app: "Body Vitals",
                           payload: .object(["state": .string("PREPARE_FOR_SUBMISSION"), "build": .string("187")]),
                           occurredAt: 2_000, dedupeKey: key)
        let b = try await store.ingest(second, rules: [rule])
        #expect(b.eventID == id)
        #expect(b.duplicate == false)
        #expect(b.jobIDs.isEmpty)

        let row = try await store.event(id!)
        #expect(row?.payload[path: "build"]?.string == "187")
        #expect(row?.occurredAt == 2_000)
    }

    @Test func anUnchangedCurrentSnapshotStillAdvancesTheCheckTime() async throws {
        let store = try Store(path: ":memory:")
        let key = "appstoreconnect:" + ReleaseStage.snapshotDedupeKey(appID: "123")
        let payload: JSONValue = .object(["state": .string("IN_REVIEW"), "build": .string("187")])
        let first = Event(source: "appstoreconnect", kind: ReleaseStage.snapshotKind, app: "Body Vitals",
                          payload: payload, occurredAt: 1_000, dedupeKey: key)
        let id = try await store.ingest(first, rules: []).eventID
        let second = Event(source: "appstoreconnect", kind: ReleaseStage.snapshotKind, app: "Body Vitals",
                           payload: payload, occurredAt: 3_000, dedupeKey: key)
        let b = try await store.ingest(second, rules: [])
        #expect(b.eventID == id)
        #expect(b.duplicate == true)
        #expect(try await store.event(id!)?.occurredAt == 3_000)
    }
}
