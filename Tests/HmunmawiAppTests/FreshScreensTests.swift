import Foundation
import Observation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// A screen that was drawn from remembered numbers must hear about newer ones.
@MainActor
@Suite(.serialized) struct FreshScreensTests {
    private final class Flag: @unchecked Sendable { var on = false }

    private func rows(_ n: Double) -> [String: [StoredEvent]] {
        ["section.snapshot": [StoredEvent(id: Int64(n), source: "scriptfeed", kind: "section.snapshot", app: "Sample App",
                                          payload: .object(["visitors": .number(n)]), occurredAt: 1000)]]
    }

    @Test func aScreenDrawnFromTheMemoRedrawsWhenNewNumbersArrive() {
        let model = AppModel()
        model.seedSnapshotCacheForTesting(rows(88))
        _ = model.cachedVisibleSnapshots()          // another screen filled the memo
        let redraw = Flag()
        let shown = withObservationTracking { model.snapshots("section.snapshot").first?.payload[path: "visitors"]?.number }
            onChange: { redraw.on = true }
        #expect(shown == 88)
        model.seedSnapshotCacheForTesting(rows(71))
        #expect(redraw.on)
        #expect(model.snapshots("section.snapshot").first?.payload[path: "visitors"]?.number == 71)
    }

    @Test func theDaysRunsRedrawAndFollowTheProject() {
        let store = ProjectStore.shared, before = store.selectedID
        let site = Project(name: "Hill Trails", kind: .website, members: ["Hill Trails"])
        store.update(site)
        defer { store.selectedID = before; store.remove(site) }
        let model = AppModel()
        store.selectedID = nil
        let all = AutomationDay.cacheKey(model)
        _ = AutomationDay.runs(model)
        let redraw = Flag()
        withObservationTracking { _ = AutomationDay.runs(model) } onChange: { redraw.on = true }
        store.selectedID = site.id
        #expect(redraw.on)
        #expect(AutomationDay.cacheKey(model) != all)
    }
}
