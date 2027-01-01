import Foundation
import Security
import Testing
@testable import HmunmawiCore

/// A Keychain where some items were made by "another signature": reads and changes of them are refused, as macOS does
/// for a release build meeting a development build's items.
final class FakeKeychain: KeychainBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String] = [:]
    private var foreign = Set<String>()
    var updateSucceedsOnForeign = false
    func addForeign(_ account: String, _ value: String) { lock.lock(); items[account] = value; foreign.insert(account); lock.unlock() }
    func read(service: String, account: String) -> (status: OSStatus, value: String?) {
        lock.lock(); defer { lock.unlock() }
        if refusesAll { return (errSecInteractionNotAllowed, nil) }
        guard let v = items[account] else { return (errSecItemNotFound, nil) }
        return foreign.contains(account) ? (errSecAuthFailed, nil) : (errSecSuccess, v)
    }
    func exists(service: String, account: String) -> Bool { lock.lock(); defer { lock.unlock() }; return items[account] != nil }
    func update(service: String, account: String, value: String) -> OSStatus {
        lock.lock(); defer { lock.unlock() }
        if refusesAll { return errSecInteractionNotAllowed }
        guard items[account] != nil else { return errSecItemNotFound }
        if foreign.contains(account) { return updateSucceedsOnForeign ? errSecSuccess : errSecInteractionNotAllowed }
        items[account] = value; return errSecSuccess
    }
    func add(service: String, account: String, value: String) -> OSStatus {
        lock.lock(); defer { lock.unlock() }
        if refusesAll { return errSecInteractionNotAllowed }
        guard items[account] == nil else { return errSecDuplicateItem }
        items[account] = value; return errSecSuccess
    }
    func delete(service: String, account: String) {
        lock.lock(); defer { lock.unlock() }
        if !foreign.contains(account) { items[account] = nil }
    }
    /// A new certificate: everything saved so far now belongs to "another signature".
    func changeSignature() { lock.lock(); foreign.formUnion(items.keys); lock.unlock() }
    var refusesAll = false
    func accounts() -> [String] { lock.lock(); defer { lock.unlock() }; return items.keys.sorted() }
}

/// One at a time: several tests change the same saved list of disconnected connections.
@Suite(.serialized) struct KeychainIdentityChangeTests {
    private func store(_ k: FakeKeychain) -> KeychainSecretStore { KeychainSecretStore(service: "t", backend: k) }

    @Test func itemFromAnotherSignatureIsUnreadableButExists() throws {
        let k = FakeKeychain(); k.addForeign("sentry/authToken", "old")
        let s = store(k)
        #expect(s.secretItemExists(plugin: "sentry", name: "authToken"))
        #expect(throws: (any Error).self) { try s.peekSecret(plugin: "sentry", name: "authToken") }
    }

    @Test func savingNextToAnotherSignaturesItemWorksWithoutAPrompt() throws {
        let k = FakeKeychain(); k.addForeign("sentry/authToken", "old")
        let s = store(k)
        try s.replaceSecret("new", plugin: "sentry", name: "authToken")
        #expect(try s.peekSecret(plugin: "sentry", name: "authToken") == "new")
        #expect(k.accounts() == ["sentry/authToken", "sentry/authToken#1"])
        // Changing it again updates the item this copy made.
        try s.setSecret("newer", plugin: "sentry", name: "authToken")
        #expect(try s.peekSecret(plugin: "sentry", name: "authToken") == "newer")
        #expect(k.accounts() == ["sentry/authToken", "sentry/authToken#1"])
    }

    @Test func updateThatReportsSuccessOnAForeignItemStillMovesOn() throws {
        let k = FakeKeychain(); k.updateSucceedsOnForeign = true; k.addForeign("sentry/authToken", "old")
        let s = store(k)
        try s.replaceSecret("new", plugin: "sentry", name: "authToken")
        #expect(try s.peekSecret(plugin: "sentry", name: "authToken") == "new")
    }

    @Test func aSecondIdentityChangeMovesOnAgain() throws {
        let k = FakeKeychain(); k.addForeign("a/b", "1"); k.addForeign("a/b#1", "2")
        let s = store(k)
        try s.setSecret("3", plugin: "a", name: "b")
        #expect(try s.peekSecret(plugin: "a", name: "b") == "3")
        #expect(k.accounts().contains("a/b#2"))
    }

    @Test func plainSaveReadDeleteStillWork() throws {
        let k = FakeKeychain(); let s = store(k)
        #expect(try s.peekSecret(plugin: "x", name: "y") == nil)
        try s.setSecret("v", plugin: "x", name: "y")
        #expect(try s.peekSecret(plugin: "x", name: "y") == "v")
        s.deleteSecret(plugin: "x", name: "y")
        #expect(!s.secretItemExists(plugin: "x", name: "y"))
    }

    @Test func rebindImportsFromTheSavedFileOverAnotherSignaturesItem() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let env = dir.appending(path: "s.env")
        try "SENTRY_AUTH_TOKEN=fromfile\n".write(to: env, atomically: true, encoding: .utf8)
        let catalog = SecretSourceCatalog(url: dir.appending(path: "sources.json"))
        catalog.record(plugin: "sentry", name: "authToken", ref: SecretSourceRef(path: env.path, kind: .envLine, field: "SENTRY_AUTH_TOKEN"))
        let k = FakeKeychain(); k.addForeign("sentry/authToken", "old")
        let s = store(k)
        #expect(SecretRebinder.rebind(store: s, catalog: catalog, plugin: "sentry", name: "authToken"))
        #expect(try s.peekSecret(plugin: "sentry", name: "authToken") == "fromfile")
    }

    @Test func signingChangeNoteNamesThePermissions() {
        #expect(SigningIdentity.changeNote(previous: nil, current: "Developer ID (X)") == nil)
        #expect(SigningIdentity.changeNote(previous: "A (X)", current: "A (X)") == nil)
        let note = SigningIdentity.changeNote(previous: "Apple Development (X)", current: "Developer ID (X)")
        #expect(note?.contains("Full Disk Access") == true)
        // The team id is shown once, and a copy that saved it twice isn't a new signature.
        #expect(SigningIdentity.tidy("Developer ID: A (ABCDE12345) (ABCDE12345)") == "Developer ID: A (ABCDE12345)")
        #expect(SigningIdentity.changeNote(previous: "A (ABCDE12345) (ABCDE12345)", current: "A (ABCDE12345)") == nil)
        #expect(note?.contains("Calendars") == true)
        #expect(note?.contains("Accessibility") == true)
    }

    @Test func aDisconnectedConnectionIsNotRebuiltFromItsFile() throws {
        // 29 Nov 2026: Disconnect was undone within a second because every missing key with a saved source is re-imported.
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let env = dir.appending(path: "s.env")
        try "TOK=fromfile\n".write(to: env, atomically: true, encoding: .utf8)
        let catalog = SecretSourceCatalog(url: dir.appending(path: "sources.json"))
        let plugin = "disconnecttest\(UUID().uuidString.prefix(6).lowercased())"
        catalog.record(plugin: plugin, name: "authToken", ref: SecretSourceRef(path: env.path, kind: .envLine, field: "TOK"))
        let s = store(FakeKeychain())
        DisconnectedConnections.mark(plugin)
        defer { DisconnectedConnections.clear(plugin) }
        #expect(!SecretRebinder.rebind(store: s, catalog: catalog, plugin: plugin, name: "authToken"))
        #expect(!s.secretItemExists(plugin: plugin, name: "authToken"))
        // Saving a key again (the app clears the mark) lets the recovery work as before.
        DisconnectedConnections.clear(plugin)
        #expect(SecretRebinder.rebind(store: s, catalog: catalog, plugin: plugin, name: "authToken"))
    }

    @Test func removingATypedKeyFileDeletesIt() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(SecretSourceDefaults.mirrorTypedKey("abc", plugin: "vercel", name: "apiToken", in: dir))
        let url = try #require(SecretSourceDefaults.typedKeyURL(plugin: "vercel", name: "apiToken", in: dir))
        #expect(FileManager.default.fileExists(atPath: url.path))
        SecretSourceDefaults.removeTypedKey(plugin: "vercel", name: "apiToken", in: dir)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func catalogForgetsASourceOnDisconnect() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let catalog = SecretSourceCatalog(url: dir.appending(path: "sources.json"))
        catalog.record(plugin: "x", name: "tok", ref: SecretSourceRef(path: "/tmp/a.env", kind: .envLine, field: "X_TOKEN"))
        #expect(catalog.ref(plugin: "x", name: "tok") != nil)
        catalog.remove(plugin: "x", name: "tok")
        #expect(catalog.ref(plugin: "x", name: "tok") == nil)
    }

    @Test func aKeyTypedOverAnOlderFileIsTheOneRecovered() throws {
        // 26 Dec 2026: a new key was typed, but the recovery still pointed at the file with the old, archived one.
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let typed = dir.appending(path: "typed", directoryHint: .isDirectory), env = dir.appending(path: "s.env")
        try "TOK=old\n".write(to: env, atomically: true, encoding: .utf8)
        let file = SecretSourceRef(path: env.path, kind: .envLine, field: "TOK")
        let catalog = SecretSourceCatalog(url: dir.appending(path: "sources.json"))
        let plugin = "typedtest\(UUID().uuidString.prefix(6).lowercased())"
        func lost() -> String? {
            let s = store(FakeKeychain())
            return SecretRebinder.rebind(store: s, catalog: catalog, plugin: plugin, name: "tok") ? (try? s.peekSecret(plugin: plugin, name: "tok")) ?? nil : nil
        }
        // Found with Find my key: the value is the file's own, so the file stays the source (it may be renewed there).
        catalog.record(plugin: plugin, name: "tok", ref: file)
        SecretSourceDefaults.rememberTypedKey("old", plugin: plugin, name: "tok", catalog: catalog, keyFolder: nil, typedFolder: typed)
        #expect(catalog.ref(plugin: plugin, name: "tok") == file)
        SecretSourceDefaults.rememberTypedKey("new", plugin: plugin, name: "tok", catalog: catalog, keyFolder: nil, typedFolder: typed)
        #expect(lost() == "new")
        // A normal install keeps no typed copy: the old file is forgotten, never read back.
        catalog.record(plugin: plugin, name: "tok", ref: file)
        SecretSourceDefaults.rememberTypedKey("new", plugin: plugin, name: "tok", catalog: catalog, keyFolder: nil, typedFolder: nil)
        #expect(catalog.ref(plugin: plugin, name: "tok") == nil && lost() == nil)
    }

    @Test func aKeyTypedBeforeThisVersionIsAdoptedAtLaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let typed = dir.appending(path: "typed", directoryHint: .isDirectory), env = dir.appending(path: "s.env")
        try "TOK=old\n".write(to: env, atomically: true, encoding: .utf8)
        let file = SecretSourceRef(path: env.path, kind: .envLine, field: "TOK")
        let catalog = SecretSourceCatalog(url: dir.appending(path: "sources.json"))
        catalog.record(plugin: "p", name: "tok", ref: file)
        SecretSourceDefaults.mirrorTypedKey("new", plugin: "p", name: "tok", in: typed)
        let s = store(FakeKeychain())
        // The key in use came from the file (renewed since): nothing changes.
        try s.setSecret("old", plugin: "p", name: "tok")
        SecretRebinder.adoptTypedKey(store: s, catalog: catalog, plugin: "p", name: "tok", pass: nil, typedFolder: typed)
        #expect(catalog.ref(plugin: "p", name: "tok") == file)
        try s.setSecret("new", plugin: "p", name: "tok")
        SecretRebinder.adoptTypedKey(store: s, catalog: catalog, plugin: "p", name: "tok", pass: nil, typedFolder: typed)
        #expect(catalog.ref(plugin: "p", name: "tok")?.kind == .wholeFile)
        #expect((try? s.peekSecret(plugin: "p", name: "tok")) == "new")
    }

    @Test func oneRemovedKeyStaysRemoved() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "kic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let env = dir.appending(path: "s.env")
        try "TOK=a\nTWO=b\n".write(to: env, atomically: true, encoding: .utf8)
        let catalog = SecretSourceCatalog(url: dir.appending(path: "sources.json"))
        let plugin = "removedtest\(UUID().uuidString.prefix(6).lowercased())"
        catalog.record(plugin: plugin, name: "one", ref: SecretSourceRef(path: env.path, kind: .envLine, field: "TOK"))
        catalog.record(plugin: plugin, name: "two", ref: SecretSourceRef(path: env.path, kind: .envLine, field: "TWO"))
        DisconnectedConnections.mark("\(plugin)/one")
        defer { DisconnectedConnections.clear("\(plugin)/one") }
        let s = store(FakeKeychain())
        #expect(!SecretRebinder.rebind(store: s, catalog: catalog, plugin: plugin, name: "one"))
        #expect(SecretRebinder.rebind(store: s, catalog: catalog, plugin: plugin, name: "two"))
    }
}
