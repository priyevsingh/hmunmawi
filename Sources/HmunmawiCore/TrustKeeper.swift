import CryptoKit
import Foundation
import Security

/// The key that signs what you approve (add-ons, routines, agent permissions, fix scripts, the activity log). It lives
/// only in the Keychain. Up to 1.9.13 a copy was also kept in the app's preferences, where other programs could read
/// it: that key is replaced once, everything it really signed is signed again with the new one, and the copy is removed.
public enum TrustKeeper {
    static let current = "trust-key", next = "trust-key-next", earlier = "trust-key-old"

    public struct Start: Sendable {
        /// Signs and checks from now on. Nil: no approval counts this session.
        public var key: SymmetricKey?
        /// Only for reading the activity log written before the key was replaced (and, while `replacing`, for telling
        /// real approvals from made-up ones).
        public var earlier: SymmetricKey?
        /// The new key isn't in charge yet: sign again what `earlier` signed, then call `finish`.
        public var replacing = false
        /// This copy of the app has no key that made the saved approvals (a new certificate, another Mac): you have to
        /// approve them once more.
        public var needsApproval = false
        /// The copy in preferences has done its job and can go.
        public var clearExposed = false
    }

    /// The saved key, or nil. Never makes one.
    public static func key(_ store: KeychainSecretStore) -> SymmetricKey? { value(store, current) }

    /// Decides at launch which key counts. `exposed`: preferences still hold a copy of the key.
    public static func start(_ store: KeychainSecretStore, exposed: Bool) -> Start {
        switch store.readState(plugin: "hmunmawi", name: current) {
        case .value:
            guard let k = value(store, current) else { return Start(needsApproval: true) }   // not a key: damaged
            let waiting = value(store, next)
            if let waiting, bytes(waiting) == bytes(k) {   // stopped right after the change: only the tidying is left
                store.deleteSecret(plugin: "hmunmawi", name: next)
                return Start(key: k, earlier: value(store, earlier), clearExposed: true)
            }
            guard exposed || waiting != nil else { return Start(key: k, earlier: value(store, earlier)) }
            let new = waiting ?? SymmetricKey(size: .bits256)
            guard waiting != nil || save(new, store, next), save(k, store, earlier) else {
                return Start(key: k, earlier: value(store, earlier))   // the Keychain refused: tried again at the next launch
            }
            return Start(key: new, earlier: k, replacing: true)
        case .missing:
            // The copy in preferences is never used to bring a key back: anyone could have put it there.
            let new = SymmetricKey(size: .bits256)
            guard save(new, store, current) else { return Start() }
            return Start(key: new, needsApproval: true, clearExposed: true)
        case .unreadable:
            // Saved by a differently signed copy, or the Keychain is locked? Only the first needs your approval.
            return Start(needsApproval: canSave(store))
        case .failed:
            return Start()
        }
    }

    /// Puts the new key in charge once everything is signed with it. False: nothing changed, tried again at the next launch.
    @discardableResult
    public static func finish(_ key: SymmetricKey, _ store: KeychainSecretStore) -> Bool {
        guard save(key, store, current) else { return false }
        store.deleteSecret(plugin: "hmunmawi", name: next)
        return true
    }

    /// A fresh key for a copy of the app that can't read the old one (beside it: the old item stays).
    public static func replaceUnreadable(_ store: KeychainSecretStore) -> SymmetricKey? {
        let new = SymmetricKey(size: .bits256)
        return save(new, store, current) ? new : nil
    }

    private static func bytes(_ k: SymmetricKey) -> Data { k.withUnsafeBytes { Data($0) } }
    private static func value(_ store: KeychainSecretStore, _ name: String) -> SymmetricKey? {
        guard let s = (try? store.peekSecret(plugin: "hmunmawi", name: name)) ?? nil, let d = Data(base64Encoded: s), d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }
    /// Saved only when it reads back.
    private static func save(_ k: SymmetricKey, _ store: KeychainSecretStore, _ name: String) -> Bool {
        do { try store.setSecret(bytes(k).base64EncodedString(), plugin: "hmunmawi", name: name) } catch { return false }
        return value(store, name).map { bytes($0) == bytes(k) } ?? false
    }
    private static func canSave(_ store: KeychainSecretStore) -> Bool {
        let probe = UUID().uuidString
        defer { store.deleteSecret(plugin: "hmunmawi", name: "trust-probe") }
        do {
            try store.setSecret(probe, plugin: "hmunmawi", name: "trust-probe")
            return try store.peekSecret(plugin: "hmunmawi", name: "trust-probe") == probe
        } catch { return false }
    }
}

/// The key that opens the encrypted iCloud copies. Since 1.9.14 it is saved with the other keys; before, it had a
/// Keychain item of its own that a new app signature could no longer read. The old item is only ever read.
public struct BackupKeyVault: Sendable {
    public enum State: Sendable, Equatable { case ready, missing, locked }

    /// The old item. `read(asking: true)` may show ONE macOS password box, so only a button you press calls it.
    public protocol OldPlace: Sendable {
        func read(asking: Bool) -> (status: OSStatus, data: Data?)
    }

    let store: KeychainSecretStore
    let old: any OldPlace
    public init(store: KeychainSecretStore, old: any OldPlace) { self.store = store; self.old = old }

    static let name = "backup-key"

    /// The key when this copy of the app can read it without asking. An old item it may read is copied across.
    public func key() -> SymmetricKey? {
        if let k = saved() { return k }
        guard let d = old.read(asking: false).data, d.count == 32 else { return nil }
        let k = SymmetricKey(data: d)
        // Only when nothing is saved in the new place yet, so an older key never replaces a newer one.
        if !store.secretItemExists(plugin: "hmunmawi", name: Self.name) { try? save(k) }
        return k
    }

    public func state() -> State {
        if key() != nil { return .ready }
        if store.secretItemExists(plugin: "hmunmawi", name: Self.name) { return .locked }
        return old.read(asking: false).status == errSecItemNotFound ? .missing : .locked
    }

    /// Reads the locked key with macOS's own password box. Nil: refused, or nothing usable there.
    public func unlock() -> SymmetricKey? {
        if let k = key() { return k }
        if let s = store.readAsking(plugin: "hmunmawi", name: Self.name), let d = Data(base64Encoded: s), d.count == 32 { return SymmetricKey(data: d) }
        if store.secretItemExists(plugin: "hmunmawi", name: Self.name) { return nil }   // one box at a time, never two
        guard let d = old.read(asking: true).data, d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }

    public func save(_ key: SymmetricKey) throws {
        let text = key.withUnsafeBytes { Data($0) }.base64EncodedString()
        try store.setSecret(text, plugin: "hmunmawi", name: Self.name)
        guard saved().map({ $0.withUnsafeBytes { Data($0) }.base64EncodedString() }) == text else {
            throw WireError("keychain", "The Keychain didn't keep the backup key. Try again once the Mac is unlocked.")
        }
    }

    private func saved() -> SymmetricKey? {
        guard let s = (try? store.peekSecret(plugin: "hmunmawi", name: Self.name)) ?? nil, let d = Data(base64Encoded: s), d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }
}

/// The backup key's item from before 1.9.14.
public struct OldBackupKeyItem: BackupKeyVault.OldPlace {
    public init() {}
    public func read(asking: Bool) -> (status: OSStatus, data: Data?) {
        if TestProfile.name != nil { return (errSecItemNotFound, nil) }   // a test profile never touches the real Keychain
        Keychain.neverPrompt()
        if asking { _ = SecKeychainSetUserInteractionAllowed(true) }
        defer { Keychain.neverPrompt() }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "io.github.priyevsingh.Hmunmawi.backup",
                                kSecAttrAccount as String: "backup-key", kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return (status, status == errSecSuccess ? out as? Data : nil)
    }
}

/// Encrypted copies: sealed and opened with the backup key, which is also the recovery code (as text).
public enum BackupSeal {
    public static func seal(_ plain: Data, with key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(plain, using: key).combined else { throw WireError("encrypt", "Couldn't encrypt the copy") }
        return combined
    }
    public static func open(_ sealed: Data, with key: SymmetricKey) throws -> Data {
        do { return try AES.GCM.open(try AES.GCM.SealedBox(combined: sealed), using: key) }
        catch { throw WireError("bad_code", "This copy was made with a different key: enter its recovery code") }
    }
    public static func code(_ key: SymmetricKey) -> String { key.withUnsafeBytes { Data($0) }.base64EncodedString() }
    public static func key(code: String) throws -> SymmetricKey {
        guard let d = Data(base64Encoded: code.trimmingCharacters(in: .whitespacesAndNewlines)), d.count == 32 else {
            throw WireError("bad_code", "That recovery code isn't valid")
        }
        return SymmetricKey(data: d)
    }
    /// How many days ago the newest encrypted copy was made, when that is long enough to say so (3 days or more).
    public static func daysLate(newest: Date?, now: Date = .now) -> Int? {
        guard let newest else { return nil }
        let days = Int(now.timeIntervalSince(newest) / 86_400)
        return days >= 3 ? days : nil
    }
}
