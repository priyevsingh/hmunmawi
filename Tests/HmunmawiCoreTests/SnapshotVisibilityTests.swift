import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct SnapshotVisibilityTests {
    func ev(_ source: String, kind: String = "section.snapshot", app: String = "Sample Tours") -> StoredEvent {
        StoredEvent(id: 1, source: source, kind: kind, app: app, payload: .object([:]), occurredAt: 1)
    }

    @Test func disconnectedAddOnSnapshotsAreHiddenAndBuiltInOnesStay() {
        let vercel = ev("vercel", kind: "deploy.snapshot")
        let section = ev("vercel", kind: "section.snapshot")
        let cloudflare = ev("cloudflare", kind: "section.snapshot")
        let script = ev("scriptfeed", kind: "money.portal", app: "All apps")
        let live = ev("live", kind: "money.portal", app: "All apps")
        let demo = ev("demo", kind: "section.snapshot")
        let known: Set<String> = ["vercel", "cloudflare", "scriptfeed", "appstoreconnect"]
        let connected: Set<String> = ["cloudflare", "scriptfeed", "appstoreconnect"]
        let disconnected: Set<String> = ["vercel"]
        let kept = SnapshotVisibility.filter(
            [vercel, section, cloudflare, script, live, demo],
            disconnected: disconnected, connectedAddOns: connected, knownAddOns: known)
        #expect(Set(kept.map(\.source)) == ["cloudflare", "scriptfeed", "live", "demo"])
        #expect(!SnapshotVisibility.keeps("vercel", disconnected: disconnected, connectedAddOns: connected, knownAddOns: known))
        #expect(SnapshotVisibility.keeps("scriptfeed", disconnected: disconnected, connectedAddOns: connected, knownAddOns: known))
        #expect(SnapshotVisibility.keeps("live", disconnected: disconnected, connectedAddOns: [], knownAddOns: known))
    }

    @Test func anInstalledAddOnThatIsNotConnectedIsHidden() {
        #expect(!SnapshotVisibility.keeps("vercel", disconnected: [], connectedAddOns: ["cloudflare"],
                                         knownAddOns: ["vercel", "cloudflare"]))
        #expect(SnapshotVisibility.keeps("cloudflare", disconnected: [], connectedAddOns: ["cloudflare"],
                                        knownAddOns: ["vercel", "cloudflare"]))
        #expect(SnapshotVisibility.keeps("mystery", disconnected: [], connectedAddOns: [], knownAddOns: ["vercel"]))
    }
}
