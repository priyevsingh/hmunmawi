import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// Verifies that switching the active project immediately isolates snapshots and NextSteps history
/// without waiting for an async store refresh, and without leaking cross-project entries.
@Suite @MainActor struct ProjectSwitchIsolationTests {
    private func snap(id: Int64, kind: String, app: String, key: String) -> StoredEvent {
        StoredEvent(
            id: id,
            source: "scriptfeed",
            kind: kind,
            app: app,
            payload: .object(["id": .string(key), "title": .string(key)]),
            occurredAt: 1000 + id
        )
    }

    @Test func cachedVisibleSnapshotsFiltersImmediatelyByActiveProject() {
        let store = ProjectStore.shared
        let prevID = store.selectedID
        defer { store.selectedID = prevID }

        let website = Project(name: "Hill Trails", kind: .website, members: ["Hill Trails", "hilltrails"], includeShared: false)
        let apps = Project(name: "Sample Suite", kind: .apps, members: ["Sample App", "samplesuite.app"], includeShared: true)
        store.update(website)
        store.update(apps)
        defer {
            store.remove(website)
            store.remove(apps)
        }

        let model = AppModel()
        model.seedSnapshotCacheForTesting([
            "section.snapshot": [
                snap(id: 1, kind: "section.snapshot", app: "Hill Trails", key: "local-pulse"),
                snap(id: 2, kind: "section.snapshot", app: "Sample App", key: "suite-inapp"),
                snap(id: 3, kind: "section.snapshot", app: "samplesuite.app", key: "traffic"),
            ],
            "growth.search": [
                snap(id: 4, kind: "growth.search", app: "Hill Trails", key: "hill-search"),
                snap(id: 5, kind: "growth.search", app: "samplesuite.app", key: "suite-search"),
            ],
        ])

        store.selectedID = website.id
        let sections = model.cachedVisibleSnapshots()["section.snapshot"] ?? []
        let searches = model.cachedVisibleSnapshots()["growth.search"] ?? []
        #expect(sections.map(\.app) == ["Hill Trails"])
        #expect(searches.map(\.app) == ["Hill Trails"])

        store.selectedID = apps.id
        let appSections = model.cachedVisibleSnapshots()["section.snapshot"] ?? []
        #expect(Set(appSections.map(\.app)) == Set(["Sample App", "samplesuite.app"]))
    }

    @Test func nextStepsScopedResultsHidesUnrelatedAndSharedEntries() {
        let website = Project(name: "Hill Trails", kind: .website, members: ["Hill Trails", "hilltrails"], includeShared: false)
        let showsText: (String) -> Bool = { text in
            let lower = text.lowercased()
            return website.members.contains { lower.contains($0.lowercased()) }
        }
        let m1 = PlaybookStore.Mark(state: "done", at: .now, kind: .pageTitle, title: "/compare/other-app/", baseline: 0, higherIsBetter: true, result: "worked", after: 3)
        let m2 = PlaybookStore.Mark(state: "done", at: .now, kind: .pageTitle, title: "Hill Trails arrival guide", baseline: 1, higherIsBetter: true, result: "worked", after: 5)
        let scoped = NextSteps.scopedResults([("id1", m1), ("id2", m2)], showsText: showsText)
        #expect(scoped.map(\.0) == ["id2"])
    }
}
