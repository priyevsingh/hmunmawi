import CryptoKit
import Foundation
import Security
import Testing
@testable import HmunmawiCore

private func same(_ a: SymmetricKey?, _ b: SymmetricKey?) -> Bool {
    guard let a, let b else { return a == nil && b == nil }
    return BackupSeal.code(a) == BackupSeal.code(b)
}

@Suite struct TrustKeeperTests {
    private func store(_ k: FakeKeychain) -> KeychainSecretStore { KeychainSecretStore(service: "t", backend: k) }

    @Test func aFreshInstallMakesOneKeyAndKeepsIt() {
        let s = store(FakeKeychain())
        let first = TrustKeeper.start(s, exposed: false)
        #expect(first.key != nil && first.needsApproval && !first.replacing)
        let second = TrustKeeper.start(s, exposed: false)
        #expect(same(first.key, second.key) && !second.needsApproval && !second.replacing)
    }

    @Test func aKeyThatWasInPreferencesIsReplacedOnce() throws {
        let s = store(FakeKeychain())
        let old = try #require(TrustKeeper.start(s, exposed: false).key)
        let start = TrustKeeper.start(s, exposed: true)
        let new = try #require(start.key)
        #expect(start.replacing && same(start.earlier, old) && !same(new, old))
        #expect(same(TrustKeeper.key(s), old))   // not in charge until everything is signed again
        // Stopped half-way (a crash, a power cut): the next launch goes on with the same new key.
        let again = TrustKeeper.start(s, exposed: true)
        #expect(again.replacing && same(again.key, new) && same(again.earlier, old))
        #expect(TrustKeeper.finish(new, s))
        #expect(same(TrustKeeper.key(s), new))
        // Preferences not tidied yet: nothing is replaced a second time only when the change had just finished.
        let after = TrustKeeper.start(s, exposed: false)
        #expect(!after.replacing && same(after.key, new) && same(after.earlier, old))
    }

    @Test func stoppedBetweenTheChangeAndTheTidying() throws {
        let k = FakeKeychain(), s = store(k)
        let old = try #require(TrustKeeper.start(s, exposed: false).key)
        let new = try #require(TrustKeeper.start(s, exposed: true).key)
        try s.setSecret(BackupSeal.code(new), plugin: "hmunmawi", name: "trust-key")   // `finish` stopped before removing "next"
        let start = TrustKeeper.start(s, exposed: true)
        #expect(!start.replacing && start.clearExposed && same(start.key, new) && same(start.earlier, old))
    }

    @Test func aNewSignatureAsksInsteadOfTrustingAnything() throws {
        let k = FakeKeychain(), s = store(k)
        let old = TrustKeeper.start(s, exposed: false).key
        k.changeSignature()
        for exposed in [false, true] {   // the copy in preferences is not a way in
            let start = TrustKeeper.start(s, exposed: exposed)
            #expect(start.key == nil && start.needsApproval && !start.replacing)
        }
        let new = try #require(TrustKeeper.replaceUnreadable(s))
        #expect(!same(new, old) && same(TrustKeeper.start(s, exposed: false).key, new))
    }

    @Test func aLockedKeychainIsNotANewSignature() {
        let k = FakeKeychain(), s = store(k)
        _ = TrustKeeper.start(s, exposed: false)
        k.refusesAll = true
        let start = TrustKeeper.start(s, exposed: true)
        #expect(start.key == nil && !start.needsApproval && !start.replacing && !start.clearExposed)
    }

    @Test func theLogReadsAcrossAKeyChange() async throws {
        let old = SymmetricKey(size: .bits256), new = SymmetricKey(size: .bits256)
        let s = try Store(path: ":memory:")
        await s.setTrustKey(old)
        for a in ["a", "b"] { try await s.appendAudit(actor: "app", action: a) }
        await s.setTrustKey(new)
        #expect(try await s.firstBrokenAuditEntry(requireSigned: true) == 1)   // without the earlier key
        await s.setEarlierTrustKey(old)
        for a in ["c", "d"] { try await s.appendAudit(actor: "app", action: a) }
        #expect(try await s.firstBrokenAuditEntry(requireSigned: true) == nil)
        // The earlier key can't write new entries: once the new key has signed, it no longer counts.
        await s.setTrustKey(old)
        try await s.appendAudit(actor: "app", action: "forged")
        await s.setTrustKey(new)
        #expect(try await s.firstBrokenAuditEntry(requireSigned: true) == 5)
    }

    @Test func aLogFromAnotherKeyIsCheckedAsAChain() async throws {
        let s = try Store(path: ":memory:"), new = SymmetricKey(size: .bits256)
        await s.setTrustKey(SymmetricKey(size: .bits256))
        for a in ["a", "b", "c"] { try await s.appendAudit(actor: "app", action: a) }
        let head = try #require(try await s.unreadableAuditHead(trying: [new]))
        await s.setUnreadableAudit(through: head.id, hash: head.hash)
        await s.setTrustKey(new)
        try await s.appendAudit(actor: "app", action: "d")
        #expect(try await s.unreadableAuditHead(trying: [new]) == nil)
        #expect(try await s.firstBrokenAuditEntry(requireSigned: true) == nil)
        try await s.rawExecute("DELETE FROM audit WHERE id = 2")
        #expect(try await s.firstBrokenAuditEntry(requireSigned: true) == 3)
    }
}

@Suite struct BackupKeyVaultTests {
    /// The backup key's own item from before, saved by another signature: only macOS's password box opens it.
    final class OldItem: BackupKeyVault.OldPlace, @unchecked Sendable {
        var data: Data?, locked: Bool, agrees: Bool, boxes = 0
        init(_ data: Data?, locked: Bool, agrees: Bool = true) { self.data = data; self.locked = locked; self.agrees = agrees }
        func read(asking: Bool) -> (status: OSStatus, data: Data?) {
            guard let data else { return (errSecItemNotFound, nil) }
            if !locked { return (errSecSuccess, data) }
            guard asking else { return (errSecInteractionNotAllowed, nil) }
            boxes += 1
            return agrees ? (errSecSuccess, data) : (errSecUserCanceled, nil)
        }
    }
    private let raw = Data((0..<32).map { UInt8($0) })
    private func vault(_ k: FakeKeychain, _ old: OldItem) -> BackupKeyVault { BackupKeyVault(store: KeychainSecretStore(service: "t", backend: k), old: old) }

    @Test func aReadableOldKeyMovesInWithoutAsking() {
        let k = FakeKeychain(), old = OldItem(raw, locked: false)
        #expect(vault(k, old).key().map(BackupSeal.code) == raw.base64EncodedString())
        #expect(k.accounts() == ["hmunmawi/backup-key"] && old.boxes == 0)
    }

    @Test func aLockedOldKeyIsNeverAskedForByItselfAndUnlocksOnce() throws {
        let k = FakeKeychain(), old = OldItem(raw, locked: true), v = vault(k, old)
        #expect(v.key() == nil && v.state() == .locked && old.boxes == 0)
        let key = try #require(v.unlock())
        #expect(old.boxes == 1 && BackupSeal.code(key) == raw.base64EncodedString())
        try v.save(key)
        #expect(v.state() == .ready && v.key() != nil && old.boxes == 1)
        // The next change of signature: locked again, never lost, and one press opens it.
        k.changeSignature()
        #expect(v.state() == .locked && v.key() == nil)
    }

    @Test func refusedStaysLockedAndNoneIsMissing() {
        let old = OldItem(raw, locked: true, agrees: false), v = vault(FakeKeychain(), old)
        #expect(v.unlock() == nil && v.state() == .locked)
        #expect(vault(FakeKeychain(), OldItem(nil, locked: false)).state() == .missing)
    }

    @Test func aNewKeyWinsOverTheOldItem() throws {
        let k = FakeKeychain(), v = vault(k, OldItem(raw, locked: false)), new = SymmetricKey(size: .bits256)
        try v.save(new)
        #expect(v.key().map(BackupSeal.code) == BackupSeal.code(new))
    }

    @Test func copiesOpenOnlyWithTheirCode() throws {
        let key = SymmetricKey(size: .bits256), plain = Data("backup".utf8)
        let sealed = try BackupSeal.seal(plain, with: key)
        #expect(try BackupSeal.open(sealed, with: BackupSeal.key(code: " \(BackupSeal.code(key))\n")) == plain)
        #expect(throws: WireError.self) { try BackupSeal.open(sealed, with: SymmetricKey(size: .bits256)) }
        #expect(throws: WireError.self) { try BackupSeal.key(code: "The Keychain didn't answer; try again") }
    }

    @Test func lateAfterThreeDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(BackupSeal.daysLate(newest: now.addingTimeInterval(-2.9 * 86_400), now: now) == nil)
        #expect(BackupSeal.daysLate(newest: now.addingTimeInterval(-42.5 * 86_400), now: now) == 42)
        #expect(BackupSeal.daysLate(newest: nil, now: now) == nil)
    }

    @Test func errorsReadAsPlainWords() {
        #expect((WireError("keychain", "The Keychain didn't answer") as any Error).localizedDescription == "The Keychain didn't answer")
    }
}
