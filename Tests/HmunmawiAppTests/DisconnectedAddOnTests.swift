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
}
