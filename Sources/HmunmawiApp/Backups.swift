import AppKit
import CryptoKit
import Foundation
import HmunmawiCore
import Security

/// Backups of what can't be fetched again (everything else comes back with "Fetch everything again"):
/// - a daily **state backup** (a few MB): the irreplaceable database rows (Store.exportState), your own files
///   (rules/settings, projects, offer codes, costs, credits, rivals, routines) and the app's preferences
///   (Next-steps marks, undo memory…). Never passwords or keys: those stay in the Keychain.
///   Checked after writing, readable only by you, kept 30 daily + 12 monthly, and copied encrypted to iCloud Drive.
/// - two **full database copies** (Resilience), local only, for an instant restore.
@MainActor @Observable
final class Backups {
    static let shared = Backups()

    struct Entry: Identifiable, Hashable {
        let url: URL
        let kind: Kind
        let date: Date
        let bytes: Int64
        var verified: Bool
        var id: String { url.path }
        enum Kind: String { case state = "Your data", full = "Full database" }
    }

    private(set) var entries: [Entry] = []
    /// The folder has been read at least once (full copies are checked while it is read, which takes a few seconds).
    private(set) var listed = false
    private(set) var lastResult: String?
    private(set) var iCloudStatus: String?

    nonisolated let support = URL.hmSupport
    nonisolated var folder: URL { support.appending(path: "Backups") }
    /// Health of full copies, remembered per file and date so the tab never re-checks an unchanged file.
    private var checked: [String: (Date, Bool)] = [:]
    nonisolated static let iCloudFolder = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs/Hmunmawi Backups")
    /// Preferences that are never backed up, and never come back from an older backup.
    nonisolated static let neverInBackups = ["HMTrustKeyB64"]
    /// Your own files (no caches such as exchange rates or icons).
    nonisolated static let ownFiles = Resilience.ownFiles

    // MARK: Daily state backup

    /// Once a day (after the full copy): writes, checks, prunes, and copies the state backup to iCloud Drive.
    func runIfDue(store: Store, force: Bool = false) async {
        let target = folder.appending(path: "state-\(Resilience.today()).zip")
        self.store = store
        guard force || !FileManager.default.fileExists(atPath: target.path) else {
            // Today's backup is there but its iCloud copy isn't (offline or locked earlier): copied as soon as it can be.
            await readCloud()
            if keyState == .ready, TestProfile.name == nil, !iCloudCopies().contains(where: { $0.lastPathComponent == target.deletingPathExtension().lastPathComponent + ".hmbackup" }),
               FileManager.default.fileExists(atPath: Self.iCloudFolder.deletingLastPathComponent().path) { await copyToICloud(target) }
            await sayIfLate(store)
            return
        }
        do {
            try await Task.detached(priority: .utility) { [self] in try await make(store: store, to: target) }.value
            let folder = folder
            await Task.detached(priority: .utility) { Self.prune(folder) }.value
            lastResult = "Saved and checked today's backup"
            await copyToICloud(target)
            await sayIfLate(store)
        } catch {
            lastResult = "Couldn't save today's backup: \(plainError(error))"
            AppModel.logStartup("backup: \(lastResult ?? "")")
            try? await store.appendAudit(actor: "app", action: "backup.failed", subject: lastResult)
        }
        reload()
    }

    /// Builds, checks and zips a state backup. Runs off the main thread (file copies, zip, checks).
    nonisolated func make(store: Store, to target: URL) async throws {
        let fm = FileManager.default
        let support = support, folder = folder
        // Copies a crash left behind earlier (plain data) are removed first.
        for old in (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? [] where old.hasPrefix("hm-state-") {
            try? fm.removeItem(at: fm.temporaryDirectory.appending(path: old))
        }
        let work = fm.temporaryDirectory.appending(path: "hm-state-\(UUID().uuidString)")
        try fm.createDirectory(at: work.appending(path: "files"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        // 1. The database rows nothing else can give back.
        let dbPath = work.appending(path: "state.sqlite").path
        let written = try await store.exportState(to: dbPath)
        // 2. Your files and the app's preferences.
        for name in Self.ownFiles where fm.fileExists(atPath: support.appending(path: name).path) {
            try fm.copyItem(at: support.appending(path: name), to: work.appending(path: "files").appending(path: name))
        }
        if let id = Bundle.main.bundleIdentifier, var prefs = UserDefaults.standard.persistentDomain(forName: id) {
            for k in Self.neverInBackups { prefs[k] = nil }
            let data = try PropertyListSerialization.data(fromPropertyList: prefs, format: .binary, options: 0)
            try data.write(to: work.appending(path: "preferences.plist"))
        }
        try JSONSerialization.data(withJSONObject: ["made": Date.now.formatted(.iso8601), "rows": written,
                                                    "app": Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?"],
                                   options: [.prettyPrinted, .sortedKeys]).write(to: work.appending(path: "manifest.json"))
        // 3. Checked before it counts: the database is healthy and has every row it should.
        guard Resilience.isHealthy(dbPath) else { throw WireError("backup_check", "The backup's database failed its check") }
        let expected = try await store.stateCounts()
        let copy = try Store(path: dbPath)
        let got = try await copy.stateCounts()
        try await copy.settle()
        for side in ["-wal", "-shm"] { try? fm.removeItem(atPath: dbPath + side) }
        guard got == expected || got == written else { throw WireError("backup_check", "The backup is missing rows") }
        // 4. One compressed file, readable only by you.
        try Self.privateFolder(folder)
        let tmpZip = folder.appending(path: ".\(target.lastPathComponent).partial")
        try? fm.removeItem(at: tmpZip)
        try Self.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", work.path, tmpZip.path])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpZip.path)
        _ = try fm.replaceItemAt(target, withItemAt: tmpZip)   // the old one stays until the new one is in place
    }

    /// 30 daily + the first of each month for 12 months; full copies are pruned by Resilience.
    nonisolated static func prune(_ folder: URL) {
        let states = scan(folder).filter { $0.kind == .state }
        let keep = Resilience.keepStateNames(states.map { $0.url.deletingPathExtension().lastPathComponent })
        for e in states where !keep.contains(e.url.deletingPathExtension().lastPathComponent) { try? FileManager.default.removeItem(at: e.url) }
    }


    // MARK: Listing

    /// Re-reads the folder off the main thread; full copies are checked once per file version.
    func reload() {
        let folder = folder, known = checked
        Task {
            let (list, results) = await Task.detached(priority: .utility) { () -> ([Entry], [String: (Date, Bool)]) in
                var results = known
                let list = Self.scan(folder).map { e -> Entry in
                    guard e.kind == .full else { return e }
                    var e = e
                    if let c = known[e.url.path], c.0 == e.date { e.verified = c.1 }
                    else { e.verified = Resilience.isHealthy(e.url.path); results[e.url.path] = (e.date, e.verified) }
                    return e
                }
                return (list, results)
            }.value
            checked = results
            entries = list
            listed = true
        }
    }

    /// The backups in the folder, newest first (full copies not yet checked: `verified` false until reload checks them).
    nonisolated static func scan(_ folder: URL) -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        return files.compactMap { u in
            let name = u.lastPathComponent
            let kind: Entry.Kind
            if name.hasPrefix("state-") && name.hasSuffix(".zip") { kind = .state }
            else if (name.hasPrefix("hmunmawi-") || name.hasPrefix("pre-upgrade-") || name.hasPrefix("pre-restore-")) && name.hasSuffix(".sqlite") { kind = .full }
            else { return nil }
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return Entry(url: u, kind: kind, date: v?.contentModificationDate ?? .distantPast, bytes: Int64(v?.fileSize ?? 0),
                         verified: kind == .state)
        }.sorted { $0.date > $1.date }
    }

    // MARK: Encrypted copy in iCloud Drive

    /// The key that encrypts the iCloud copies. It stays on this Mac, saved with the other keys; the recovery code (the
    /// same key, as text) opens the copies on another Mac.
    nonisolated static var vault: BackupKeyVault { BackupKeyVault(store: KeychainSecretStore(), old: OldBackupKeyItem()) }

    /// Whether this copy of the app can read the key. `locked`: an earlier, differently signed copy saved it.
    private(set) var keyState: BackupKeyVault.State = .ready
    private(set) var newestCopy: Date?

    /// A new key is made only when none exists. Any other trouble throws, so a copy is never sealed with a key that
    /// wasn't saved. Never shows a password box.
    nonisolated static func key() throws -> SymmetricKey {
        if TestProfile.name != nil { throw WireError("test_profile", "Backups are off in a test profile.") }
        if let k = vault.key() { return k }
        guard vault.state() == .missing else {
            throw WireError("backup_locked", "The backup key was saved by an earlier copy of Hmunmawi and is locked. Press “Unlock old key” in Settings → Backups")
        }
        // A Mac without the key while iCloud already holds copies (a new Mac, or after a disk loss): a new key would
        // seal new copies differently from the old ones. Ask for the recovery code instead.
        guard cloudCopies().isEmpty else {
            throw WireError("need_code", "Your iCloud copies were made with your backup key: enter your recovery code under Settings → Backups → iCloud Drive (Bring back) to use it on this Mac")
        }
        let new = SymmetricKey(size: .bits256)
        try vault.save(new)
        return new
    }

    /// The recovery code to keep in a password manager (read off the main thread), or why there is none.
    func recoveryCode() async -> Result<String, WireError> {
        await Task.detached(priority: .userInitiated) {
            do { return .success(BackupSeal.code(try Self.key())) } catch { return .failure(WireError("keychain", plainError(error))) }
        }.value
    }

    /// "Unlock old key": macOS asks once for the login password in its own box. The key counts only when it opens the
    /// newest copy; then it is saved so this copy of the app reads it from now on. The old item stays as it is.
    func unlockOldKey() async throws {
        if TestProfile.name != nil { throw WireError("test_profile", "Backups are off in a test profile.") }
        try await Task.detached(priority: .userInitiated) {
            guard let k = Self.vault.unlock() else {
                throw WireError("refused", "macOS didn't hand over the old key. Try again, or start with a new key: your old copies are kept.")
            }
            if let newest = Self.cloudCopies().first {
                do { _ = try BackupSeal.open(try Data(contentsOf: newest), with: k) }
                catch let e as WireError where e.code == "bad_code" {
                    throw WireError("other_key", "That key doesn't open your newest copy (\(newest.deletingPathExtension().lastPathComponent)), so it wasn't used.")
                }
            }
            try Self.vault.save(k)
        }.value
        await afterKeyChange("backup.key_unlocked")
    }

    /// "Start with a new key": the copies made so far move to their own folder (never deleted; they open with the old
    /// recovery code only), then new copies use the new key.
    func startWithNewKey() async throws {
        if TestProfile.name != nil { throw WireError("test_profile", "Backups are off in a test profile.") }
        try await Task.detached(priority: .userInitiated) {
            let moved = try Self.setAside(Self.cloudCopies(), in: Self.iCloudFolder)
            do { try Self.vault.save(SymmetricKey(size: .bits256)) }
            catch {
                for (from, to) in moved { try? FileManager.default.moveItem(at: to, to: from) }
                throw error
            }
        }.value
        await afterKeyChange("backup.key_new")
    }

    /// Moves copies into "Older copies (old key)". Nothing is ever replaced or deleted there.
    nonisolated static func setAside(_ files: [URL], in folder: URL) throws -> [(from: URL, to: URL)] {
        guard !files.isEmpty else { return [] }
        let fm = FileManager.default
        let aside = folder.appending(path: "Older copies (old key)", directoryHint: .isDirectory)
        try fm.createDirectory(at: aside, withIntermediateDirectories: true)
        var moved: [(from: URL, to: URL)] = []
        do {
            for f in files {
                let base = f.deletingPathExtension().lastPathComponent
                var to = aside.appending(path: f.lastPathComponent), n = 2
                while fm.fileExists(atPath: to.path) { to = aside.appending(path: "\(base) (\(n)).hmbackup"); n += 1 }
                try fm.moveItem(at: f, to: to)
                moved.append((f, to))
            }
        } catch {
            for (from, to) in moved { try? fm.moveItem(at: to, to: from) }
            throw error
        }
        return moved
    }

    /// A key is in place again: note it, ask for the (new) recovery code to be saved, and copy the newest backup at once.
    private func afterKeyChange(_ action: String) async {
        UserDefaults.standard.set(false, forKey: "HMRecoveryCodeSaved")
        try? await store?.appendAudit(actor: "owner", action: action, subject: "iCloud backups")
        if let newest = Self.scan(folder).first(where: { $0.kind == .state && !$0.url.lastPathComponent.contains("-before-restore") && !$0.url.lastPathComponent.contains("-icloud") }) {
            await copyToICloud(newest.url)
        }
    }

    func copyToICloud(_ file: URL) async {
        let folder = folder
        let problem = await Task.detached(priority: .utility) { Self.sealToICloud(file, folder: folder) }.value
        iCloudStatus = problem ?? "Encrypted copy in iCloud Drive ✓"
        if let problem {
            AppModel.logStartup("backup: \(problem)")
            try? await store?.appendAudit(actor: "app", action: "backup.icloud_failed", subject: problem)
        }
        await readCloud()
    }

    /// The database, for the activity log (set when a backup runs).
    @ObservationIgnored private var store: Store?

    /// How the iCloud side stands: the key, and when the newest copy was made.
    func readCloud() async {
        let (state, newest) = await Task.detached(priority: .utility) { () -> (BackupKeyVault.State, Date?) in
            // A test profile never has a real key; `HMUNMAWI_BACKUP_KEY=locked` shows the locked screen there.
            (TestProfile.name != nil ? (TestProfile.testOnlyEnv("HMUNMAWI_BACKUP_KEY") == "locked" ? .locked : .ready) : Self.vault.state(), Self.cloudCopies().compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max())
        }.value
        keyState = state; newestCopy = newest
    }

    /// The newest copy is 3 days old or more: in the log once a day, and among Today's worries once a week.
    private func sayIfLate(_ store: Store) async {
        guard TestProfile.name == nil, let days = BackupSeal.daysLate(newest: newestCopy) else { return }
        let since = newestCopy!.formatted(.dateTime.day().month(.abbreviated))
        let title = "No backup has reached iCloud Drive since \(since)"
        if UserDefaults.standard.string(forKey: "HMBackupLateLogged") != Resilience.today() {
            UserDefaults.standard.set(Resilience.today(), forKey: "HMBackupLateLogged")
            try? await store.appendAudit(actor: "app", action: "backup.icloud_late", subject: "\(days) days", detail: .object(["note": .string(title)]))
        }
        let c = Calendar(identifier: .iso8601).dateComponents([.yearForWeekOfYear, .weekOfYear], from: .now)
        _ = try? await store.ingest(Event(source: "story", kind: "story.worry", app: nil,
                                          payload: .object(["title": .string(title), "evidence": .string("Settings → Backups shows why and how to fix it"),
                                                            "family": .string("backup"), "detector": .string("backup")]),
                                          occurredAt: Millis(Date.now.timeIntervalSince1970 * 1000),
                                          dedupeKey: "story-backup-late-\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"), rules: [])
    }

    /// Nil: copied. Otherwise what stopped it, in plain words.
    nonisolated static func sealToICloud(_ file: URL, folder: URL) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.iCloudFolder.deletingLastPathComponent().path) else {
            return "iCloud Drive is off on this Mac, so backups stay on this Mac only."
        }
        do {
            try fm.createDirectory(at: Self.iCloudFolder, withIntermediateDirectories: true)
            let combined = try BackupSeal.seal(try Data(contentsOf: file), with: try key())
            let target = Self.iCloudFolder.appending(path: file.deletingPathExtension().lastPathComponent + ".hmbackup")
            try combined.write(to: target, options: .atomic)
            // Same 30 + 12 rule in iCloud, on iCloud's own names (never on what this Mac has: a new or wiped Mac
            // must not erase the history it may need to bring back).
            let copies = ((try? fm.contentsOfDirectory(at: Self.iCloudFolder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "hmbackup" && $0.lastPathComponent.hasPrefix("state-") }
            let keep = Resilience.keepStateNames(copies.map { $0.deletingPathExtension().lastPathComponent })
            for u in copies where !keep.contains(u.deletingPathExtension().lastPathComponent) { try? fm.removeItem(at: u) }
            return nil
        } catch {
            return "Couldn't copy to iCloud Drive: \(plainError(error))"
        }
    }

    // MARK: Restore

    /// Saves the current state first (so a restore can itself be undone), marks the chosen backup, and restarts.
    func restore(_ entry: Entry, store: Store) async {
        do {
            let stamp = Resilience.today() + "-" + String(Int(Date.now.timeIntervalSince1970))
            try await store.backUp(to: folder.appending(path: "pre-restore-\(stamp).sqlite").path)
            let safety = folder.appending(path: "state-\(stamp)-before-restore.zip")
            try await Task.detached(priority: .userInitiated) { [self] in try await make(store: store, to: safety) }.value
            let marker = ["path": entry.url.path, "kind": entry.kind == .state ? "state" : "full"]
            try JSONSerialization.data(withJSONObject: marker).write(to: Resilience.pendingRestoreFile(support), options: .atomic)
            try? await store.appendAudit(actor: "owner", action: "backup.restore_requested", subject: entry.url.lastPathComponent)
            Self.relaunch()
        } catch {
            lastResult = "Couldn't restore: \(plainError(error)). Nothing was changed."
        }
    }

    func noteRestoreFailed(_ why: String) { lastResult = "Couldn't restore: \(why)" }

    /// Runs at launch, before the database opens (the work is in Resilience.applyPendingRestore, tested there).
    nonisolated static func applyPending(support: URL) -> (file: String, state: Bool, madeAt: Date, kept: Int)? {
        guard let r = Resilience.applyPendingRestore(support: support) else { return nil }
        if var prefs = r.preferences, let id = Bundle.main.bundleIdentifier {
            for k in neverInBackups { prefs[k] = nil }
            UserDefaults.standard.setPersistentDomain(prefs, forName: id)
        }
        return (r.file, r.state, r.madeAt, r.kept)
    }

    /// After a restore: what came back, and how many newer rows the database it replaced gave to it.
    func noteRestored(_ file: String, kept: Int) {
        lastResult = "Restored \(file)" + (kept > 0 ? "; kept \(kept) newer sale\(kept == 1 ? "" : "s"), review\(kept == 1 ? "" : "s") or daily figure\(kept == 1 ? "" : "s") recorded after it" : "")
    }

    /// Set while the app restarts itself, so it doesn't ask "Quit Hmunmawi?" first.
    private(set) static var restarting = false
    static func relaunch() {
        restarting = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Starts again only once this copy has fully quit, so the restore never swaps a database still open here.
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open -n \"$0\"",
                       Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)]
        try? p.run()
        NSApplication.shared.terminate(nil)
    }

    // MARK: iCloud copies (another Mac, or this one after a disk loss)

    func iCloudCopies() -> [URL] { Self.cloudCopies() }
    nonisolated static func cloudCopies() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: iCloudFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "hmbackup" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Decrypts an iCloud copy into the local list (with this Mac's key, or a recovery code from another Mac).
    func bringBack(_ file: URL, recoveryCode code: String?) async throws {
        let folder = folder
        try await Task.detached(priority: .userInitiated) {
            let k = if let code, !code.isEmpty { try BackupSeal.key(code: code) } else { try Self.key() }
            let plain = try BackupSeal.open(try Data(contentsOf: file), with: k)
            // The code opened it and this copy of the app has no key it can read: keep it, so new copies use the same key.
            if code?.isEmpty == false, TestProfile.name == nil, Self.vault.key() == nil { try Self.vault.save(k) }
            try Self.privateFolder(folder)
            // Never over this Mac's own backup of the same day.
            var target = folder.appending(path: file.deletingPathExtension().lastPathComponent + ".zip")
            if FileManager.default.fileExists(atPath: target.path) {
                target = folder.appending(path: file.deletingPathExtension().lastPathComponent + "-icloud.zip")
            }
            try Self.writePrivately(plain, to: target)
        }.value
        await readCloud()
        reload()
    }

    /// The backups folder, reachable only by you (0700), so nothing inside is ever readable by others, even briefly.
    nonisolated static func privateFolder(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    /// Created 0600 from the start, then moved into place.
    nonisolated static func writePrivately(_ data: Data, to target: URL) throws {
        let tmp = target.deletingLastPathComponent().appending(path: ".\(target.lastPathComponent).partial")
        try? FileManager.default.removeItem(at: tmp)
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw WireError("write", "Couldn't write \(target.lastPathComponent)")
        }
        _ = try FileManager.default.replaceItemAt(target, withItemAt: tmp)
    }

    /// Backs up now, even if today's backup exists (replaces today's).
    func backUpNow(store: Store) async {
        await runIfDue(store: store, force: true)   // today's stays until the new one is checked and swapped in
    }

    // MARK: Helpers

    nonisolated static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw WireError("tool_failed", "\(URL(fileURLWithPath: tool).lastPathComponent) failed") }
    }
}
