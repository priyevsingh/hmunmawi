import CryptoKit
import Foundation

/// What a connection was allowed to do when you last said Allow, kept so that when it changes the screen can say what
/// is different instead of a bare "Allow".
public struct ApprovedPermissions: Codable, Equatable, Sendable {
    public var emits: [String], hosts: [String], secrets: [String], mac: [String]
    /// Which sites each key may go to (a key not listed may go to any of `hosts`). Nil in a record saved before this was kept.
    public var secretHosts: [String: [String]]?
    public init(emits: [String], hosts: [String], secrets: [String], mac: [String], secretHosts: [String: [String]] = [:]) {
        self.emits = emits.sorted(); self.hosts = hosts.sorted(); self.secrets = secrets.sorted(); self.mac = mac.sorted()
        self.secretHosts = secretHosts.mapValues { $0.sorted() }
    }
    public init(_ m: PluginManifest) {
        self.init(emits: m.emits, hosts: m.permissions.hosts, secrets: m.permissions.secrets, mac: m.permissions.mac,
                  secretHosts: m.permissions.secretHosts)
    }

    /// Stable across re-signing the same add-on binary. Without key limits it equals `hashWithoutKeyLimits`.
    public func stableHash() -> String {
        var p = self
        if p.secretHosts?.isEmpty == true { p.secretHosts = nil }   // left out of the JSON
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = (try? enc.encode(p)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The hash as it was before `secretHosts` counted (up to 1.9.26).
    public func hashWithoutKeyLimits() -> String {
        var p = self
        p.secretHosts = nil
        return p.stableHash()
    }

    /// The sites this key can really reach.
    func sites(for secret: String) -> [String] {
        guard let only = secretHosts?[secret] else { return hosts }
        return only.filter(hosts.contains)
    }
}

public enum PermissionDiff {
    /// Plain-words lines for what the connection may do now that it wasn't allowed to do before (and what it dropped).
    /// `old` nil = no record of the earlier allowance. When nothing about the permissions changed, only its program did.
    public static func lines(old: ApprovedPermissions?, new: ApprovedPermissions) -> [String] {
        guard let old else { return ["Its program changed since you last allowed it, so Hmunmawi asks again."] }
        var out: [String] = []
        func added(_ a: [String], _ b: [String]) -> [String] { b.filter { !a.contains($0) } }
        let emits = added(old.emits, new.emits), hosts = added(old.hosts, new.hosts), secrets = added(old.secrets, new.secrets), mac = added(old.mac, new.mac)
        if !emits.isEmpty { out.append("Now also reports: " + emits.joined(separator: ", ")) }
        if !hosts.isEmpty { out.append("Now also contacts: " + hosts.joined(separator: ", ")) }
        if !secrets.isEmpty { out.append("Now also uses the key: " + secrets.joined(separator: ", ")) }
        if !mac.isEmpty { out.append("Now also may use on this Mac: " + mac.joined(separator: ", ")) }
        // A key that may now go to more (or fewer) of the sites. Both unlimited: the "contacts" line already says it.
        if old.secretHosts != nil {
            for s in new.secrets where old.secrets.contains(s) && (old.secretHosts?[s] != nil || new.secretHosts?[s] != nil) {
                let more = added(old.sites(for: s), new.sites(for: s)), fewer = added(new.sites(for: s), old.sites(for: s))
                if !more.isEmpty { out.append("Now may also send the key “\(s)” to: " + more.joined(separator: ", ")) }
                if !fewer.isEmpty { out.append("No longer sends the key “\(s)” to: " + fewer.joined(separator: ", ")) }
            }
        }
        let dropped = added(new.emits, old.emits) + added(new.hosts, old.hosts)
        if !dropped.isEmpty { out.append("No longer: " + dropped.joined(separator: ", ")) }
        // An older record doesn't say where keys could go, so "the same as before" can't be promised.
        if out.isEmpty, old.secretHosts == nil, !new.secrets.isEmpty { return lines(old: nil, new: new) }
        return out.isEmpty ? ["Its program was updated. What it may do is the same as before."] : out
    }
}
