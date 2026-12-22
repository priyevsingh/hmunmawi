import CryptoKit
import Foundation
import HmunmawiCore
import Testing
@testable import HmunmawiApp

@MainActor @Suite struct TrustAndBackupTests {
    @Test func routinesFollowTheKeyOnlyWhenReallySigned() {
        let old = SymmetricKey(size: .bits256), new = SymmetricKey(size: .bits256)
        var mine = MyRoutine(id: "a", title: "A", who: "mac")
        mine.does = "remind"; mine.sig = Routines.signature(mine, key: old)
        var edited = mine; edited.id = "b"   // changed after signing
        let out = Routines.resigned([mine, edited], from: old, to: new)
        #expect(Routines.isTrusted(out[0], key: new) && !Routines.isTrusted(out[0], key: old))
        #expect(!Routines.isTrusted(out[1], key: new))
    }

    @Test func agentPermissionsFollowTheKeyOnlyWhenReallySigned() throws {
        let name = "hm-trust-\(UUID().uuidString)", d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let old = SymmetricKey(size: .bits256), new = SymmetricKey(size: .bits256)
        let p = AgentPolicy(defaults: d)
        p.signCurrent(old); p.set(.routines, true)
        p.resign(from: old, to: new)
        #expect(p.verify(new) && p.allows(.routines))
        d.set(["messages", "routines"], forKey: "HMAgentPolicy")   // changed outside the app
        let q = AgentPolicy(defaults: d)
        q.resign(from: new, to: old)
        #expect(!q.verify(old))
    }

    @Test func oldCopiesAreSetAsideNeverReplaced() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: "hm-aside-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let f = dir.appending(path: "state-2026-11-10.hmbackup")
        for text in ["first", "second"] {
            try Data(text.utf8).write(to: f)
            #expect(try Backups.setAside([f], in: dir).count == 1)
        }
        let aside = dir.appending(path: "Older copies (old key)")
        #expect(try fm.contentsOfDirectory(atPath: aside.path).sorted() == ["state-2026-11-10 (2).hmbackup", "state-2026-11-10.hmbackup"])
        #expect(try String(contentsOf: aside.appending(path: "state-2026-11-10.hmbackup"), encoding: .utf8) == "first")
    }

    @Test func theApprovalKeyNeverGoesIntoABackup() {
        #expect(Backups.neverInBackups.contains(AppModel.exposedTrustKey))
    }
}
