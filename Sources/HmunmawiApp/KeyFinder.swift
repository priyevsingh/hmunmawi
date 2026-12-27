import AppKit
import Foundation
import HmunmawiCore
import Security
import SwiftUI

/// "Find my key": looks for a connection's key where people usually keep them (nothing is read until you press it):
///   1. folders you added under "Also look in", your key folder and workspace (Your extras; the owner's on an owner Mac)
///   2. .env and config.toml in standard places (~/.config, .env files in your home folder) and those folders
///   3. App Store Connect AuthKey_*.p8 files
///   4. keys an older Hmunmawi saved in the Keychain under an older name ("Keychain · <service>")
///   5. macOS Keychain passwords whose name mentions the service
/// You pick one; macOS may ask once to let Hmunmawi read a Keychain item. Values are never shown, only where they're from.
enum KeyFinder {
    struct Match: Identifiable, Hashable {
        let id = UUID()
        let label: String
        let source: String
        let sourceRef: SecretSourceRef?
        let fetch: @Sendable () -> String?
        let rank: Int

        static func == (a: Match, b: Match) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    static func find(addOn: String, field: String, wantsFile: Bool) async -> [Match] {
        await Task.detached(priority: .userInitiated) {
            Self.collect(addOn: addOn, field: field, wantsFile: wantsFile)
        }.value
    }

    // MARK: Sources

    nonisolated private static func collect(addOn: String, field: String, wantsFile: Bool) -> [Match] {
        var out: [Match] = []
        out += canonical(addOn: addOn, field: field, wantsFile: wantsFile)
        out += legacyKeychain(addOn: addOn, field: field, sources: LegacySecretMigrator.keychainSources)
        let hints = hints(addOn: addOn, field: field)
        let envKeys = preferredEnvKeys(addOn: addOn, field: field)
        if wantsFile || addOn == "appstoreconnect" && field.lowercased().contains("private") {
            out += p8Files(rank: 1)
        }
        out += envFiles(hints: hints, envKeys: envKeys)
        out += wholeFileCandidates(addOn: addOn, field: field, wantsFile: wantsFile)
        if addOn == "vercel" && field == "apiToken" {
            out += vercelCLIAuthMatches(rank: 1)
        }
        if addOn == "vercel" && field == "githubToken" {
            out += ghCLIKeychain(rank: 1)
        }
        out += keychain(hints: hints, rank: 3)
        return deduped(out)
    }

    /// Returns the best non-prompting secret value for automatic configuration (canonical key folder, env files, CLI configs).
    static func firstAutoValue(addOn: String, field: String, wantsFile: Bool = false) async -> (value: String, sourceRef: SecretSourceRef?)? {
        let matches = await find(addOn: addOn, field: field, wantsFile: wantsFile)
        for m in matches where m.rank <= 1 && autoSafe(addOn: addOn, field: field, ref: m.sourceRef) {
            if let v = m.fetch()?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return (v, m.sourceRef)
            }
        }
        return nil
    }

    /// A key found in a file may be filled in and sent to a service on its own only when its name says it belongs to that
    /// service (VERCEL_TOKEN for Vercel, GITHUB_TOKEN for GitHub). The broad words Find my key also suggests (TOKEN,
    /// API_KEY) are fine for a list you choose from, never for an automatic pick: on 29 Nov 2026 the Vercel auto-setup
    /// took ANTHROPIC_API_KEY for a Vercel token and sent it to api.vercel.com (403, twice).
    nonisolated static func autoSafe(addOn: String, field: String, ref: SecretSourceRef?) -> Bool {
        guard let ref else { return true }   // Keychain and CLI matches are looked up by name already
        let key = ref.field.uppercased()
        guard !key.isEmpty else { return false }
        let generic: Set<String> = ["TOKEN", "BEARER", "API_KEY", "APIKEY", "KEY_ID", "KEYID", "ISSUER", "ISSUER_ID"]
        let words = hints(addOn: addOn, field: field).filter { !generic.contains($0) }
        return words.contains { $0.count <= 3 ? key.hasPrefix($0) : key.contains($0) }
    }

    /// Reads the Vercel CLI's local `auth.json` token when `vercel login` has already been run on this Mac.
    nonisolated static func vercelCLIAuthMatches(rank: Int) -> [Match] {
        let home = URL.homeDirectory
        let candidates = [
            home.appending(path: "Library/Application Support/com.vercel.cli/Data/auth.json"),
            home.appending(path: ".local/share/com.vercel.cli/auth.json"),
            home.appending(path: ".config/vercel/auth.json"),
        ]
        var out: [Match] = []
        for url in candidates {
            guard let d = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let tok = (obj["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  tok.count >= 12 else { continue }
            let short = url.path.replacingOccurrences(of: home.path, with: "~")
            out.append(Match(label: "Vercel CLI · \(short)", source: "File", sourceRef: nil, fetch: { tok }, rank: rank))
        }
        return out
    }

    /// Decodes a macOS Keychain secret blob, including `go-keyring-base64:` values written by tools like `gh`.
    nonisolated static func decodeKeychainData(_ data: Data) -> String? {
        guard let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        let prefix = "go-keyring-base64:"
        if raw.hasPrefix(prefix) {
            let b64 = String(raw.dropFirst(prefix.count))
            guard let decoded = Data(base64Encoded: b64),
                  let text = String(data: decoded, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return text
        }
        return raw
    }

    /// Surfaces the local `gh` CLI GitHub token (`gh:github.com`) when picking a GitHub token for Vercel.
    nonisolated private static func ghCLIKeychain(rank: Int) -> [Match] {
        if TestProfile.name != nil { return [] }
        let ghPaths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "gh:github.com",
                                kSecMatchLimit as String: kSecMatchLimitOne, kSecReturnAttributes as String: true]
        var result: CFTypeRef?
        let hasKeychain = SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess
        let ghExe = ghPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
        guard hasKeychain || ghExe != nil else { return [] }
        let acct = ((result as? [String: Any])?[kSecAttrAccount as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let label = acct.map { "GitHub CLI (gh:github.com · \($0))" } ?? "GitHub CLI (gh:github.com)"
        return [Match(label: label, source: "Keychain", sourceRef: nil, fetch: {
            let fq: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "gh:github.com",
                                     kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var data: CFTypeRef?
            if SecItemCopyMatching(fq as CFDictionary, &data) == errSecSuccess, let d = data as? Data,
               let decoded = decodeKeychainData(d) {
                return decoded
            }
            if let ghExe {
                let p = Process(); let out = Pipe()
                p.executableURL = URL(filePath: ghExe); p.arguments = ["auth", "token"]
                p.standardOutput = out; p.standardError = FileHandle.nullDevice
                if (try? p.run()) != nil {
                    let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                    if p.terminationStatus == 0,
                       let t = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                        return t
                    }
                }
            }
            return nil
        }, rank: rank)]
    }

    /// Folders you chose for Find my key to look in too (Settings → Connections → Also look in).
    static let foldersKey = "HMKeyFolders"
    nonisolated static var userFolders: [URL] {
        (UserDefaults.standard.stringArray(forKey: foldersKey) ?? []).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    }
    static func addFolder(_ url: URL) {
        var list = UserDefaults.standard.stringArray(forKey: foldersKey) ?? []
        let p = url.path.replacingOccurrences(of: URL.homeDirectory.path, with: "~")
        if !list.contains(p) { list.append(p); UserDefaults.standard.set(list, forKey: foldersKey) }
    }
    static func removeFolder(_ path: String) {
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: foldersKey) ?? []).filter { $0 != path }, forKey: foldersKey)
    }

    /// Your key folder and workspace (Settings → General → Your extras), or the owner's on an owner Mac.
    nonisolated static var extraFolders: [URL] {
        let e = Extras.current
        return [e.keyFolder.url, e.workspace.url].compactMap { $0 }
    }

    /// Where Find my key looks, in order: your chosen folders, the owner's folders (owner Macs only), then standard
    /// places. Never a hard-coded personal folder.
    nonisolated static func envRoots() -> [URL] {
        let home = URL.homeDirectory
        var roots: [URL] = userFolders
        for u in extraFolders where !roots.contains(u) { roots.append(u) }
        roots.append(home.appending(path: ".config"))
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []) where name == ".env" || name.hasSuffix(".env") {
            roots.append(home.appending(path: name))
        }
        if let repos = Extras.current.reposFolder.url,
           let list = try? FileManager.default.contentsOfDirectory(at: repos, includingPropertiesForKeys: nil) {
            roots += list.prefix(40)
        }
        return roots
    }

    /// Folders that rank first (yours, and the owner's own).
    nonisolated static func preferredRoot(_ path: String) -> Bool {
        let firsts = userFolders + extraFolders
        return firsts.contains { path.hasPrefix($0.path) }
    }

    /// The owner's own key files (owner Macs only; see OwnerConfig).
    nonisolated private static func canonical(addOn: String, field: String, wantsFile: Bool) -> [Match] {
        guard let ref = SecretSourceDefaults.ref(plugin: addOn, name: field) else { return [] }
        guard let value = SecretFileReader.value(ref: ref), !value.isEmpty else { return [] }
        if wantsFile || ref.kind == .wholeFile || ref.kind == .tomlPathFile {
            guard value.count >= 8 else { return [] }
        }
        let home = URL.homeDirectory
        let short = ref.path.replacingOccurrences(of: home.path, with: "~")
        let label = ref.kind == .wholeFile ? short : "\(ref.field.isEmpty ? ref.path : ref.field) · \(short)"
        return [Match(label: label, source: "Your key folder", sourceRef: ref, fetch: { value }, rank: 0)]
    }

    nonisolated private static func wholeFileCandidates(addOn: String, field: String, wantsFile: Bool) -> [Match] {
        guard wantsFile, addOn == "searchconsole", field == "serviceAccount" else { return [] }
        let home = URL.homeDirectory
        guard let path = SecretSourceDefaults.keyFolder()?.appending(path: "gsc_service_account.json"),
              let text = try? String(contentsOf: path, encoding: .utf8), text.count >= 32 else { return [] }
        let ref = SecretSourceRef(path: path.path, kind: .wholeFile, field: "")
        let short = path.path.replacingOccurrences(of: home.path, with: "~")
        return [Match(label: short, source: "File", sourceRef: ref, fetch: { text }, rank: 0)]
    }

    /// Words to look for when scanning generic env files and the Keychain.
    static func hints(addOn: String, field: String) -> [String] {
        let base: [String: [String]] = [
            "appstoreconnect": ["APPSTORE", "ASC", "APP_STORE", "ISSUER", "KEY_ID"],
            "posthog": ["POSTHOG"],
            "sentry": ["SENTRY"],
            "revenuecat": ["REVENUECAT", "RC_"],
            "youtube": ["YOUTUBE", "GOOGLE_API", "GCP"],
            "bing": ["BING"],
            "x-api": ["X_BEARER", "TWITTER_BEARER", "X_API"],
            "searchconsole": ["GSC", "SEARCH_CONSOLE", "SERVICE_ACCOUNT"],
            "cloudflare": ["CLOUDFLARE", "CF_"],
            "ntfy": ["NTFY"],
            "vercel": ["VERCEL"],
            "ai": ["ANTHROPIC", "OPENAI", "GEMINI", "OPENROUTER", "GROQ", "MISTRAL"],
            "usage": ["ANTHROPIC_ADMIN"],
        ]
        // For vercel/githubToken, search for GitHub hints, not Vercel ones.
        if (addOn == "vercel" || addOn == "cloudflare") && field == "githubToken" {
            return ["GITHUB", "GH_TOKEN"]
        }
        // App Store Connect fields are distinct: don't mix Issuer ID, Key ID, or unrelated "App Store" entries.
        if addOn == "appstoreconnect" {
            switch field {
            case "issuerID": return ["ASC_ISSUER_ID", "ISSUER_ID"]
            case "keyID": return ["ASC_KEY_ID", "KEY_ID"]
            default: break
            }
        }
        var words = base[addOn] ?? [addOn.uppercased()]
        let f = field.uppercased()
        if f.contains("ISSUER") { words += ["ISSUER", "ISSUER_ID"] }
        if f.contains("KEYID") || f == "KEY_ID" { words += ["KEY_ID", "KEYID"] }
        if f.contains("TOKEN") { words += ["TOKEN", "BEARER"] }
        if f.contains("API") { words += ["API_KEY", "APIKEY"] }
        return words
    }

    /// Exact env var names to prefer (tried first in owner key folders).
    nonisolated private static func preferredEnvKeys(addOn: String, field: String) -> [String] {
        switch (addOn, field) {
        case ("posthog", "apiKey"): return ["POSTHOG_API_KEY"]
        case ("sentry", "authToken"): return ["SENTRY_AUTH_TOKEN"]
        case ("bing", "apiKey"): return ["BING_WEBMASTER_API_KEY"]
        case ("cloudflare", "apiToken"): return ["CF_ANALYTICS_TOKEN", "CLOUDFLARE_API_TOKEN", "CF_API_TOKEN"]
        case ("youtube", "apiKey"): return ["YOUTUBE_API_KEY", "GOOGLE_API_KEY", "GCP_API_KEY"]
        case ("appstoreconnect", "issuerID"): return ["ASC_ISSUER_ID", "ISSUER_ID"]
        case ("appstoreconnect", "keyID"): return ["ASC_KEY_ID", "KEY_ID"]
        case ("vercel", "apiToken"): return ["VERCEL_TOKEN"]
        case ("vercel", "githubToken"), ("cloudflare", "githubToken"): return ["GITHUB_TOKEN", "GH_TOKEN"]
        case ("ai", "claude"): return ["ANTHROPIC_API_KEY"]
        case ("ai", "openai"): return ["OPENAI_API_KEY"]
        case ("usage", "anthropic-admin"): return ["ANTHROPIC_ADMIN_KEY"]
        case ("ai", "gemini"): return ["GEMINI_API_KEY"]
        case ("ai", "openrouter"): return ["OPENROUTER_API_KEY"]
        case ("ai", "groq"): return ["GROQ_API_KEY"]
        case ("ai", "mistral"): return ["MISTRAL_API_KEY"]
        default: return []
        }
    }

    nonisolated private static func envFiles(hints: [String], envKeys: [String]) -> [Match] {
        let home = URL.homeDirectory
        let roots = envRoots()
        let keyFolder = SecretSourceDefaults.keyFolder()?.path
        var out: [Match] = []
        var seen = Set<String>()
        for root in roots {
            if !((try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false) {
                out += parseEnv(root, hints: hints, envKeys: envKeys, home: home, rank: preferredRoot(root.path) ? 0 : 1, seen: &seen)
                continue
            }
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsPackageDescendants]) else { continue }
            let shallow = root.path == keyFolder || root.path == home.appending(path: ".config").path
            let maxDepth = shallow ? 2 : 5
            var n = 0
            while let f = e.nextObject() as? URL {
                n += 1
                if n > 5000 { break }
                let name = f.lastPathComponent
                if ["node_modules", ".git", "build", "DerivedData", ".build", "Library", "out", "data"].contains(name) { e.skipDescendants(); continue }
                if e.level > maxDepth { e.skipDescendants(); continue }
                let isEnv = name == ".env" || name.hasSuffix(".env") || name.hasPrefix(".env.")
                let isToml = name == "config.toml"
                guard isEnv || isToml, !seen.contains(f.path) else { continue }
                seen.insert(f.path)
                let rank = preferredRoot(root.path) ? 0 : 1
                if isToml {
                    out += parseToml(f, hints: hints, home: home, rank: rank)
                } else {
                    out += parseEnv(f, hints: hints, envKeys: envKeys, home: home, rank: rank, seen: &seen)
                }
            }
        }
        return out
    }

    nonisolated private static func parseEnv(_ f: URL, hints: [String], envKeys: [String], home: URL, rank: Int, seen: inout Set<String>) -> [Match] {
        guard ((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 128_000,
              let text = try? String(contentsOf: f, encoding: .utf8) else { return [] }
        var out: [Match] = []
        let short = f.path.replacingOccurrences(of: home.path, with: "~")
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let key = String(l[..<eq])
            let preferred = envKeys.contains(where: { $0.caseInsensitiveCompare(key) == .orderedSame })
            let hinted = hints.contains(where: { h in
                let ku = key.uppercased()
                return h.count <= 3 ? ku.hasPrefix(h) : ku.contains(h)
            })
            guard preferred || hinted else { continue }
            var raw = String(l[l.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !raw.hasPrefix("\""), !raw.hasPrefix("'"), let hash = raw.range(of: " #") { raw = String(raw[..<hash.lowerBound]) }
            let value = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            guard value.count >= 8 else { continue }
            let dedupe = "\(f.path)|\(key)"
            guard seen.insert(dedupe).inserted else { continue }
            let ref = SecretSourceRef(path: f.path, kind: .envLine, field: key)
            let lineRank = preferred ? min(rank, 0) : rank
            let path = f.path
            out.append(Match(label: "\(key) · \(short)", source: "File", sourceRef: ref, fetch: { SecretFileReader.envValue(path: path, key: key) }, rank: lineRank))
        }
        return out
    }

    nonisolated private static func parseToml(_ f: URL, hints: [String], home: URL, rank: Int) -> [Match] {
        guard ((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 64_000,
              let text = try? String(contentsOf: f, encoding: .utf8) else { return [] }
        var out: [Match] = []
        let short = f.path.replacingOccurrences(of: home.path, with: "~")
        let path = f.path
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let key = String(l[..<eq]).trimmingCharacters(in: .whitespaces)
            let ku = key.uppercased()
            guard hints.contains(where: { h in h.count <= 3 ? ku.hasPrefix(h) : ku.contains(h) }) else { continue }
            guard let value = SecretFileReader.tomlValue(path: path, key: key), value.count >= (key.contains("issuer") ? 8 : 4) else { continue }
            let ref = SecretSourceRef(path: path, kind: .tomlKey, field: key)
            out.append(Match(label: "\(key) · \(short)", source: "config.toml", sourceRef: ref, fetch: { value }, rank: rank))
        }
        return out
    }

    nonisolated private static func p8Files(rank: Int) -> [Match] {
        let home = URL.homeDirectory
        var dirs = userFolders.map(\.path) + [SecretSourceDefaults.hub()?.path].compactMap { $0 } + [
            home.appending(path: "Documents").path,
            home.appending(path: "Downloads").path,
            home.appending(path: "Desktop").path,
            home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs").path,
            home.appending(path: ".appstoreconnect/private_keys").path,
            home.appending(path: "private_keys").path,
        ]
        if let asc = SecretSourceDefaults.ascConfig()?.path,
           let path = SecretFileReader.tomlValue(path: asc, key: "private_key_path"), FileManager.default.fileExists(atPath: path) {
            dirs.insert((path as NSString).deletingLastPathComponent, at: 0)
        }
        var out: [Match] = []
        var seen = Set<String>()
        for d in dirs {
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: d), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { continue }
            var n = 0
            while let f = e.nextObject() as? URL {
                n += 1; if n > 15_000 { break }
                if e.level > 6 { e.skipDescendants(); continue }
                guard f.pathExtension == "p8", f.lastPathComponent.hasPrefix("AuthKey_"),
                      !f.lastPathComponent.hasPrefix("AuthKey_SIWA_") else { continue }
                guard seen.insert(f.path).inserted else { continue }
                let path = f.path
                let ref = SecretSourceRef(path: path, kind: .wholeFile, field: "")
                let label = "\(f.lastPathComponent) · \(f.deletingLastPathComponent().path.replacingOccurrences(of: home.path, with: "~"))"
                out.append(Match(label: label, source: "File", sourceRef: ref, fetch: { try? String(contentsOfFile: path, encoding: .utf8) }, rank: rank))
            }
        }
        return out
    }

    /// How a key kept by an older Hmunmawi is listed (the value is never shown).
    nonisolated static func legacyLabel(service: String) -> String { "Keychain · \(service)" }

    /// The same add-on and field saved by an older Hmunmawi (older Keychain service name). Read without a password box
    /// when this copy is allowed to; otherwise picking it asks macOS once, because you chose it.
    nonisolated static func legacyKeychain(addOn: String, field: String, sources: [LegacySecretSource]) -> [Match] {
        let account = "\(addOn)/\(field)"
        return sources.filter { $0.accounts().contains(account) }.map { source in
            Match(label: legacyLabel(service: source.name), source: "Keychain", sourceRef: nil, fetch: {
                switch source.read(account: account) {
                case .value(let v): return v
                case .missing: return nil
                case .unreadable:
                    guard let k = source as? KeychainLegacySource else { return nil }
                    SecKeychainSetUserInteractionAllowed(true)
                    defer { Keychain.neverPrompt() }
                    let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: k.service,
                                            kSecAttrAccount as String: account, kSecReturnData as String: true,
                                            kSecMatchLimit as String: kSecMatchLimitOne]
                    var data: CFTypeRef?
                    guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let d = data as? Data else { return nil }
                    return String(data: d, encoding: .utf8)
                }
            }, rank: 0)
        }
    }

    nonisolated private static func keychain(hints: [String], rank: Int) -> [Match] {
        if TestProfile.name != nil { return [] }   // a test profile (and `swift test`) never looks in the real Keychain
        var out: [Match] = []
        for cls in [kSecClassGenericPassword, kSecClassInternetPassword] {
            let q: [String: Any] = [kSecClass as String: cls, kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true]
            var result: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let items = result as? [[String: Any]] else { continue }
            for a in items {
                let service = (a[kSecAttrService as String] as? String) ?? (a[kSecAttrServer as String] as? String) ?? ""
                let account = (a[kSecAttrAccount as String] as? String) ?? ""
                let label = (a[kSecAttrLabel as String] as? String) ?? ""
                let text = (service + " " + account + " " + label).uppercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
                let words = "_" + text + "_"
                guard hints.contains(where: { h in
                    let core = h.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
                    return core.count <= 3 ? words.contains("_\(core)_") : text.contains(core)
                }),
                !text.contains("SAFE_STORAGE"),
                !service.hasPrefix("io.github.priyevsingh.Hmunmawi") else { continue }
                let svc = service, acct = account, internet = (cls == kSecClassInternetPassword)
                out.append(Match(label: [label.isEmpty ? svc : label, acct].filter { !$0.isEmpty }.joined(separator: " · "), source: "Keychain", sourceRef: nil,
                                 fetch: {
                    var q: [String: Any] = [kSecClass as String: internet ? kSecClassInternetPassword : kSecClassGenericPassword, kSecAttrAccount as String: acct, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
                    q[(internet ? kSecAttrServer : kSecAttrService) as String] = svc
                    var data: CFTypeRef?
                    guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let d = data as? Data else { return nil }
                    return decodeKeychainData(d)
                }, rank: rank))
            }
        }
        return out
    }

    nonisolated private static func deduped(_ matches: [Match]) -> [Match] {
        var byLabel: [String: Match] = [:]
        for m in matches {
            if let old = byLabel[m.label], old.rank <= m.rank { continue }
            byLabel[m.label] = m
        }
        return byLabel.values.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }.prefix(40).map { $0 }
    }
}

extension KeyFinder {
    /// "Issuer ID" from "Issuer ID (from Users and Access)": what VoiceOver and the tooltip say.
    static func shortLabel(_ label: String) -> String {
        let cut = label.split(separator: "(").first.map(String.init) ?? label
        let t = cut.trimmingCharacters(in: .whitespaces)
        return t.count > 40 ? String(t.prefix(40)).trimmingCharacters(in: .whitespaces) + "…" : t
    }
    /// "Keychain, YOUTUBE_API_KEY" or "File, POSTHOG_API_KEY in posthog.env": short, no folder paths read aloud.
    static func spokenLabel(_ m: Match) -> String {
        let parts = m.label.components(separatedBy: " · ")
        let name = parts.first ?? m.label
        let file = parts.count > 1 ? (parts.last.map { ($0 as NSString).lastPathComponent } ?? "") : ""
        return file.isEmpty || file == name ? "\(m.source), \(name)" : "\(m.source), \(name) in \(file)"
    }
}

/// The small "Find my key" button next to a key field, with a picker of what it found.
struct FindKeyButton: View {
    let addOn: String
    let field: String
    let label: String
    var wantsFile = false
    var onSource: ((SecretSourceRef) -> Void)?
    let fill: (String) -> Void
    @State private var matches: [KeyFinder.Match]?
    @State private var busy = false

    var body: some View {
        Button { Task { busy = true; matches = await KeyFinder.find(addOn: addOn, field: field, wantsFile: wantsFile); busy = false } } label: {
            Label(busy ? "Looking" : "Find my key", systemImage: "key.viewfinder")
        }
        .buttonStyle(.pill).disabled(busy)
        .help("Look in your Keychain and key files for \(KeyFinder.shortLabel(label))")
        .accessibilityLabel("Find my key for \(KeyFinder.shortLabel(label))")
        .popover(isPresented: Binding(get: { matches != nil }, set: { if !$0 { matches = nil } })) {
            VStack(alignment: .leading, spacing: 8) {
                Text(matches?.isEmpty == true ? Quips.pick(["No key hiding anywhere obvious. Paste it in and we're friends.",
                                                             "Searched the usual spots: nothing. It's playing hide and seek."])
                     : "Pick the one for \(label)").font(.headline).fixedSize(horizontal: false, vertical: true)
                ForEach(matches ?? []) { m in
                    Button {
                        if let v = m.fetch()?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                            if let ref = m.sourceRef { onSource?(ref) }
                            fill(v)
                        }
                        matches = nil
                    } label: {
                        HStack {
                            Image(systemName: m.source == "Keychain" ? "key.fill" : "doc.text").foregroundStyle(.secondary)
                            Text(m.label).font(.callout).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(KeyFinder.spokenLabel(m))
                }
                Button("Also look in a folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
                    panel.message = "Find my key will also look in this folder from now on (Settings keeps the list)."
                    if panel.runModal() == .OK, let url = panel.url {
                        KeyFinder.addFolder(url)
                        Task { busy = true; matches = await KeyFinder.find(addOn: addOn, field: field, wantsFile: wantsFile); busy = false }
                    }
                }
                .buttonStyle(.borderless).font(.callout)
                Text("Values aren't shown. Only the one you pick goes into this field, and it stays in your Keychain.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(width: 440)
        }
    }
}

/// Reads `.vercel/project.json` and `.git/config` from a local repo folder so Vercel settings fill in one click.
enum VercelDetector {
    struct Detected: Equatable {
        var projectID: String?
        var orgID: String?
        var projectName: String?
        var repo: String?
        var branch: String?
    }

    static func detect(in folder: URL) -> Detected {
        var out = Detected()
        let vercelFile = folder.appending(path: ".vercel/project.json")
        if let d = try? Data(contentsOf: vercelFile),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if let pid = obj["projectId"] as? String, !pid.isEmpty { out.projectID = pid }
            if let oid = obj["orgId"] as? String, oid.hasPrefix("team_") { out.orgID = oid }
            if let name = obj["projectName"] as? String, !name.isEmpty { out.projectName = name }
        }
        let gitConfig = folder.appending(path: ".git/config")
        if let text = try? String(contentsOf: gitConfig, encoding: .utf8) {
            out.repo = parseGitHubRepo(fromGitConfig: text)
        }
        if let ref = (try? String(contentsOf: folder.appending(path: ".git/refs/remotes/origin/HEAD"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let b = ref.split(separator: "/").last.map(String.init), !b.isEmpty {
            out.branch = b
        } else if let head = (try? String(contentsOf: folder.appending(path: ".git/HEAD"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            head.hasPrefix("ref: refs/heads/") {
            let b = String(head.dropFirst("ref: refs/heads/".count))
            if !b.isEmpty { out.branch = b }
        }
        return out
    }

    static func parseGitHubRepo(fromGitConfig text: String) -> String? {
        var inOrigin = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inOrigin = line.lowercased().hasPrefix("[remote \"origin\"")
                continue
            }
            guard inOrigin, line.lowercased().hasPrefix("url") else { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let url = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let repo = extractGitHubSlug(url) { return repo }
        }
        return nil
    }

    static func extractGitHubSlug(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasSuffix(".git") { s = String(s.dropLast(4)) }
        if s.hasPrefix("git@github.com:") {
            s = String(s.dropFirst("git@github.com:".count))
        } else if let r = s.range(of: "github.com/", options: .caseInsensitive) {
            s = String(s[r.upperBound...])
        } else {
            return nil
        }
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count == 2,
              parts[0].wholeMatch(of: /[A-Za-z0-9_.-]{1,100}/) != nil,
              parts[1].wholeMatch(of: /[A-Za-z0-9_.-]{1,100}/) != nil else { return nil }
        return "\(parts[0])/\(parts[1])"
    }

    /// Merges one or more detected repositories into Vercel's comma-separated settings fields, keeping indices aligned.
    static func merge(values: [String: String], detected: [Detected]) -> [String: String] {
        var out = values
        func splitList(_ key: String) -> [String] {
            (out[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        var projects = splitList("project")
        var repos = splitList("repo")
        var branches = splitList("branch")
        var sites = splitList("siteName")
        for d in detected {
            if let oid = d.orgID, (out["teamID"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                out["teamID"] = oid
            }
            guard let pid = d.projectID, !projects.contains(pid) else {
                if let r = d.repo, projects.count <= 1, !repos.contains(r) { repos.append(r) }
                if let b = d.branch, (out["branch"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty { branches = [b] }
                if let s = d.projectName, (out["siteName"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty { sites = [s] }
                continue
            }
            let prevCount = projects.count
            projects.append(pid)
            if let r = d.repo, !r.isEmpty {
                while repos.count < prevCount { repos.append("") }
                repos.append(r)
            } else if !repos.isEmpty {
                repos.append("")
            }
            if let b = d.branch, !b.isEmpty {
                while branches.count < prevCount { branches.append(branches.first ?? "main") }
                branches.append(b)
            } else if !branches.isEmpty {
                branches.append(branches.first ?? "main")
            }
            if let s = d.projectName, !s.isEmpty {
                while sites.count < prevCount { sites.append(projects[sites.count]) }
                sites.append(s)
            } else if !sites.isEmpty {
                sites.append(pid)
            }
        }
        if !projects.isEmpty { out["project"] = projects.joined(separator: ", ") }
        if !repos.isEmpty && !repos.contains("") { out["repo"] = repos.joined(separator: ", ") }
        else if repos.count == 1, !repos[0].isEmpty { out["repo"] = repos[0] }
        if !branches.isEmpty {
            out["branch"] = Set(branches).count == 1 ? (branches.first ?? "") : branches.joined(separator: ", ")
        }
        if !sites.isEmpty { out["siteName"] = sites.joined(separator: ", ") }
        return out
    }

    struct AutoDetectResult: Sendable {
        var values: [String: String]
        var foundAPIToken: String?
        var apiTokenSource: SecretSourceRef?
        var foundGitHubToken: String?
        var githubTokenSource: SecretSourceRef?
        var projectCount: Int
        var summary: String
    }

    /// Standard repo folders on this Mac that contain `.vercel/project.json` or `vercel.json`.
    nonisolated static func scanLocalRepos(roots: [URL]? = nil) -> [Detected] {
        let fm = FileManager.default
        let home = URL.homeDirectory
        let baseRoots: [URL] = roots ?? ([
            Extras.current.reposFolder.url,
            home.appending(path: "Documents/repos", directoryHint: .isDirectory),
        ].compactMap { $0 } + KeyFinder.userFolders)

        var dirs: [URL] = []
        var seen = Set<String>()
        for root in baseRoots {
            let children = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for child in ([root] + children) where dirs.count < 80 {
                let p = child.standardizedFileURL.path
                guard seen.insert(p).inserted else { continue }
                let hasVercel = fm.fileExists(atPath: child.appending(path: ".vercel/project.json").path)
                    || fm.fileExists(atPath: child.appending(path: "vercel.json").path)
                if hasVercel { dirs.append(child) }
            }
        }
        return dirs.map { detect(in: $0) }
            .filter { $0.projectID != nil || $0.repo != nil }
    }

    private nonisolated static func normalizedSiteKey(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "www.", with: "")
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Parses Vercel `/v9/projects` JSON, mapping projects to local repos, custom domain aliases, and Hmunmawi project members.
    nonisolated static func parseAPIProjects(
        data: Data,
        defaultTeamID: String?,
        knownMembers: [String] = [],
        localRepos: [Detected] = []
    ) -> [Detected] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["projects"] as? [[String: Any]] else { return [] }

        struct RawEntry {
            var detected: Detected
            var hasLiveDomainOrMember: Bool
            var memberRank: Int
        }

        let normMembers: [(idx: Int, original: String, key: String)] = knownMembers.enumerated().map {
            ($0.offset, $0.element, normalizedSiteKey($0.element))
        }.filter { !$0.key.isEmpty }

        var parsed: [RawEntry] = []
        for obj in list {
            guard let pid = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty else { continue }
            let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? pid
            let acct = (obj["accountId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let teamID = (acct?.hasPrefix("team_") == true ? acct : nil) ?? (defaultTeamID?.hasPrefix("team_") == true ? defaultTeamID : nil)

            let link = obj["link"] as? [String: Any]
            let linkOrg = (link?["org"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let linkRepo = (link?["repo"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var repo: String? = (link?["type"] as? String == "github" && linkOrg?.isEmpty == false && linkRepo?.isEmpty == false)
                ? "\(linkOrg!)/\(linkRepo!)" : nil
            var branch = (link?["productionBranch"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            let prod = (obj["targets"] as? [String: Any])?["production"] as? [String: Any]
            let aliases = (prod?["alias"] as? [String]) ?? []

            // Fill missing repo/branch from matching local repo checkout if Vercel link is absent.
            let nameKey = normalizedSiteKey(name)
            if repo == nil || (branch ?? "").isEmpty {
                if let local = localRepos.first(where: { lr in
                    lr.projectID == pid
                    || lr.repo.map { normalizedSiteKey($0.split(separator: "/").last.map(String.init) ?? $0) == nameKey } == true
                    || normalizedSiteKey(lr.projectName ?? "") == nameKey
                }) {
                    if repo == nil { repo = local.repo }
                    if (branch ?? "").isEmpty { branch = local.branch }
                }
            }

            // Pick a clean display site name: exact Hmunmawi project member > custom domain alias > Vercel project name.
            let aliasKeys = aliases.map { normalizedSiteKey($0) }
            let repoTailKey = repo.map { normalizedSiteKey($0.split(separator: "/").last.map(String.init) ?? "") }
            var matchedMember: (idx: Int, name: String)?
            for m in normMembers {
                let isHit = m.key == nameKey
                    || aliasKeys.contains(where: { $0 == m.key || $0.hasPrefix(m.key) })
                    || (repoTailKey.map { $0.contains(m.key) || m.key.contains($0) } ?? false)
                if isHit {
                    matchedMember = (m.idx, m.original)
                    break
                }
            }
            let customAlias = aliases.first { !$0.lowercased().hasSuffix(".vercel.app") }
            let siteName = matchedMember?.name ?? (customAlias.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? name)
            let matchesLocal = localRepos.contains {
                $0.projectID == pid || ($0.repo != nil && $0.repo == repo)
            }
            let isLiveOrRelevant = matchedMember != nil || customAlias != nil || matchesLocal
            parsed.append(RawEntry(
                detected: Detected(projectID: pid, orgID: teamID, projectName: siteName, repo: repo, branch: branch),
                hasLiveDomainOrMember: isLiveOrRelevant,
                memberRank: matchedMember?.idx ?? Int.max
            ))
        }

        let hasRelevant = parsed.contains(where: \.hasLiveDomainOrMember)
        let filtered = hasRelevant ? parsed.filter(\.hasLiveDomainOrMember) : parsed
        return filtered.sorted { a, b in
            if a.memberRank != b.memberRank { return a.memberRank < b.memberRank }
            return (a.detected.projectName ?? "") < (b.detected.projectName ?? "")
        }.map(\.detected)
    }

    /// Fetches Vercel teams and projects using `token` from the Vercel REST API.
    static func detectViaAPI(
        token: String,
        knownMembers: [String] = [],
        localRepos: [Detected] = []
    ) async -> [Detected] {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { return [] }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: config)

        func get(_ urlString: String) async -> Data? {
            guard let url = URL(string: urlString) else { return nil }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }

        var teamIDs: [String] = []
        if let tData = await get("https://api.vercel.com/v2/teams"),
           let obj = try? JSONSerialization.jsonObject(with: tData) as? [String: Any],
           let teams = obj["teams"] as? [[String: Any]] {
            teamIDs = teams.compactMap { $0["id"] as? String }.filter { $0.hasPrefix("team_") }
        }

        var all: [Detected] = []
        var seenIDs = Set<String>()
        let queries: [(url: String, team: String?)] = [("https://api.vercel.com/v9/projects?limit=50", nil)]
            + teamIDs.map { ("https://api.vercel.com/v9/projects?teamId=\($0)&limit=50", $0) }
        for q in queries {
            guard let pData = await get(q.url) else { continue }
            for d in parseAPIProjects(data: pData, defaultTeamID: q.team, knownMembers: knownMembers, localRepos: localRepos) {
                if let pid = d.projectID, seenIDs.insert(pid).inserted {
                    all.append(d)
                }
            }
        }
        return all
    }

    /// Discovers Vercel API/GitHub tokens, Vercel team/projects via API, and local website repositories in one call.
    static func autoDetect(
        currentValues: [String: String],
        apiToken: String?,
        hasSavedGitHubToken: Bool,
        knownMembers: [String] = []
    ) async -> AutoDetectResult {
        var resolvedToken = (apiToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var apiSource: SecretSourceRef?
        var foundToken: String?
        if resolvedToken.isEmpty, let match = await KeyFinder.firstAutoValue(addOn: "vercel", field: "apiToken") {
            resolvedToken = match.value
            foundToken = match.value
            apiSource = match.sourceRef
        }

        var foundGH: String?
        var ghSource: SecretSourceRef?
        let typedGH = (currentValues["githubToken"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasSavedGitHubToken, typedGH.isEmpty,
           let match = await KeyFinder.firstAutoValue(addOn: "vercel", field: "githubToken") {
            foundGH = match.value
            ghSource = match.sourceRef
        }

        let localRepos = scanLocalRepos()
        let apiProjects = resolvedToken.isEmpty ? [] : await detectViaAPI(token: resolvedToken, knownMembers: knownMembers, localRepos: localRepos)
        let merged = merge(values: currentValues, detected: apiProjects.isEmpty ? localRepos : apiProjects)
        let projCount = apiProjects.isEmpty ? localRepos.filter { $0.projectID != nil }.count : apiProjects.count
        let names = (apiProjects.isEmpty ? localRepos : apiProjects).compactMap(\.projectName)

        let summary: String
        if projCount > 0 {
            summary = "Auto-filled \(projCount) Vercel project\(projCount == 1 ? "" : "s") (\(names.joined(separator: ", ")))."
        } else if resolvedToken.isEmpty {
            summary = "No Vercel token found in Keychain, vercel.env, or Vercel CLI yet. Add an Access token or Pick repo… manually."
        } else {
            summary = "Checked Vercel with your token, but found no matching projects."
        }
        return AutoDetectResult(
            values: merged,
            foundAPIToken: foundToken,
            apiTokenSource: apiSource,
            foundGitHubToken: foundGH,
            githubTokenSource: ghSource,
            projectCount: projCount,
            summary: summary
        )
    }
}
