import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// Verifies `AppModel.filterWaiting` keeps project-scoped views clean (especially website projects
/// with `includeShared == false`) without disturbing the global `waiting` list used for dedup/safety.
@Suite @MainActor struct WaitingScopeTests {
    private func makeAction(id: Int64, title: String, detail: String = "", app: String? = nil) -> WaitingAction {
        let job = Job(
            id: id,
            kind: "outreach.send",
            resource: "outreach",
            priority: 1,
            state: .waitingApproval,
            attempts: 0,
            maxAttempts: 1,
            runAfter: 0,
            owner: nil,
            ruleID: "r",
            eventID: nil,
            payload: .object([:]),
            lastError: nil,
            updatedAt: 1
        )
        return WaitingAction(job: job, title: title, detail: detail, app: app)
    }

    @Test func websiteProjectHidesOtherAppsAndSharedWaitingItems() {
        let actions = [
            makeAction(id: 1, title: "Draft reply", detail: "App review on iOS", app: "Sample App"),
            makeAction(id: 2, title: "Weekly post", detail: "Hill Trails blog update", app: "Hill Trails"),
            makeAction(id: 3, title: "Shared check", detail: "Mac system update", app: "All apps"),
            makeAction(id: 4, title: "Hill Trails link check", detail: "No explicit app field", app: nil),
            makeAction(id: 5, title: "General outreach", detail: "App Store mention", app: nil),
        ]

        let website = Project(name: "Hill Trails", kind: .website, members: ["Hill Trails", "hilltrails"], includeShared: false)
        let showsApp: (String?) -> Bool = { app in
            guard let app, !app.isEmpty else { return false }
            return website.members.contains { app.localizedCaseInsensitiveContains($0) }
        }
        let showsText: (String) -> Bool = { text in
            let lower = text.lowercased()
            return website.members.contains { lower.contains($0.lowercased()) }
        }

        let scoped = AppModel.filterWaiting(actions, showsApp: showsApp, showsText: showsText)
        #expect(scoped.map(\.id) == [2, 4])

        // All projects mode keeps every action visible.
        let all = AppModel.filterWaiting(actions, showsApp: { _ in true }, showsText: { _ in true })
        #expect(all.count == 5)
    }
}
