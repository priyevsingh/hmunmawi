import Foundation
import HmunmawiProtocol
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// 29 Nov 2026: pressing Disconnect on a connection deletes its keys but leaves it approved, and an approved connection
/// with missing keys counted as "isn't working", turning Today's Health red for a connection you chose to switch off.
@Suite struct DisconnectedAddOnTests {
    private func row(id: String, missing: [String]) throws -> AddOnRow {
        let json = """
        {"id":"\(id)","name":"\(id.capitalized)","version":"1.0.0","protocol":1,"executable":"\(id)-addon",
         "settings":[{"key":"apiToken","label":"Token","type":"secret"}]}
        """
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
        let plugin = InstalledPlugin(manifest: manifest, directory: URL(filePath: "/tmp"), fingerprint: "fp")
        return AddOnRow(plugin: plugin, approved: true, savedSecrets: [], missing: missing)
    }

    private func audit(_ action: String, subject: String?, actor: String, at: Millis) -> AuditEntry {
        AuditEntry(id: at, at: at, actor: actor, action: action, subject: subject, detail: .object([:]))
    }

    @Test func aDisconnectedConnectionIsNotBrokenAndNotCounted() throws {
        let now = Millis(Date.now.timeIntervalSince1970 * 1000)
        let vercel = try row(id: "vercel", missing: ["apiToken"])
        let ok = try row(id: "sentry", missing: [])
        let entries = [audit("plugin.keys_removed", subject: "plugin:vercel", actor: "app", at: now - 1000)]
        let s = SystemStatus.make(audit: entries, addOns: [vercel, ok], backups: URL(filePath: "/tmp"), launchedAt: 0, disconnected: [])
        #expect(s.connections.map(\.name) == ["Sentry"])
    }

    @Test func aConnectionWhoseKeyVanishedWithoutDisconnectStillShowsAsBroken() throws {
        let vercel = try row(id: "vercel", missing: ["apiToken"])
        let s = SystemStatus.make(audit: [], addOns: [vercel], backups: URL(filePath: "/tmp"), launchedAt: 0, disconnected: [])
        #expect(s.connections.count == 1 && s.connections[0].healthy == false)
    }

    @Test func theSavedMarkKeepsItQuietAfterTheLogEntryScrollsOut() throws {
        let vercel = try row(id: "vercel", missing: ["apiToken"])
        let s = SystemStatus.make(audit: [], addOns: [vercel], backups: URL(filePath: "/tmp"), launchedAt: 0, disconnected: ["vercel"])
        #expect(s.connections.isEmpty)
    }

    @Test func aPausedConnectionWithKeysKeptIsExcludedFromStatus() throws {
        let vercel = try row(id: "vercel", missing: [])
        let s = SystemStatus.make(audit: [], addOns: [vercel], backups: URL(filePath: "/tmp"), launchedAt: 0, disconnected: ["vercel"])
        #expect(s.connections.isEmpty)
    }

    @Test func waitingAlertsAreAmberNotBrokenAndNotFine() throws {
        let now = Millis(Date.now.timeIntervalSince1970 * 1000)
        let ntfy = try row(id: "ntfy", missing: [])
        let check = audit("plugin.http", subject: "ntfy.sh", actor: "ntfy", at: now - 1000)
        let wait = AlertWait(resource: "ntfy", count: 2, until: .now.addingTimeInterval(600), limit: true)
        func make(_ audit: [AuditEntry], _ waits: [String: AlertWait]) -> SystemStatus {
            SystemStatus.make(audit: audit, addOns: [ntfy], backups: URL(filePath: "/tmp"), launchedAt: 0, disconnected: [], waits: waits)
        }
        let held = make([check], ["ntfy": wait])
        #expect(held.level == .caution && held.connections[0].healthy)
        #expect(held.connections[0].waiting?.hasPrefix("daily limit used up, 2 alerts wait until") == true)
        #expect(make([check], [:]).level == .good)
        // A failed send stays a problem although the silent check afterwards passed; an alert that arrives clears it.
        let fail = audit("plugin.delivery_failed", subject: "notify", actor: "ntfy", at: now - 2000)
        #expect(make([check, fail], [:]).connections[0].healthy == false)
        let sent = audit("plugin.delivered", subject: "notify", actor: "ntfy", at: now - 500)
        #expect(make([sent, check, fail], [:]).connections[0].healthy)
    }
}
