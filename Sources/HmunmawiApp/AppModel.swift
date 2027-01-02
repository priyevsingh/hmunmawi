import AppKit
import CryptoKit
import Foundation
import HmunmawiCore
import Observation

struct WaitingAction: Identifiable {
    let job: Job
    let title: String
    let detail: String
    let app: String?
    var id: Int64 { job.id }

    init(job: Job, title: String, detail: String, app: String? = nil) {
        self.job = job
        self.title = title
        self.detail = detail
        self.app = app
    }
}

struct AddOnRow: Identifiable {
    let plugin: InstalledPlugin
    var approved: Bool
    var savedSecrets: Set<String>
    var missing: [String]
    var id: String { plugin.manifest.id }
    var manifest: PluginManifest { plugin.manifest }
}

@Observable @MainActor
final class AppModel {
    var card: TodayCard?
    var apps: [AppSummary] = []
    private(set) var events: [StoredEvent] = []
    /// Newest daily snapshot per kind (one per app), built once per refresh so views never scan all events.
    private(set) var snapshotCache: [String: [StoredEvent]] = [:]
    private(set) var overviewFacts: OverviewFacts?
    /// Goes up when the snapshots or the day really changed. Observed on purpose: a screen that got its rows from the
    /// memo below still has to redraw when newer ones arrive (Dec 2026: Today kept showing an earlier visitor count).
    private(set) var snapshotRevision: Int = 0
    /// The local day the screens were last built for, so "today" starts again at midnight even with no new event.
    private(set) var shownDay = ""
    @ObservationIgnored private var visibleSnapshotMemo: (sig: String, map: [String: [StoredEvent]])?

    /// O(1) cached visible snapshots per kind; only re-filters if snapshotRevision, selected project, addOns, or DisconnectedConnections changed.
    func cachedVisibleSnapshots() -> [String: [StoredEvent]] {
        let disconnected = DisconnectedConnections.all()
        let addOnSig = addOns.map { "\($0.id):\($0.approved):\($0.missing.count)" }.joined(separator: ",")
        let projectID = ProjectStore.shared.selectedID ?? "all"
        let sig = "\(snapshotRevision)|\(projectID)|\(ProjectStore.shared.projects.hashValue)|\(disconnected.sorted().joined(separator: ","))|\(addOnSig)"
        if let memo = visibleSnapshotMemo, memo.sig == sig { return memo.map }
        let filtered = visibleSnapshots(snapshotCache).mapValues { rows in
            rows.filter { ProjectStore.shared.shows($0.app) }
        }
        visibleSnapshotMemo = (sig, filtered)
        return filtered
    }

    /// A check where Apple's build or TestFlight request failed sends the version without its build facts; those
    /// come from the newest earlier reading of the same version, so one server error doesn't read as "Parked".
    nonisolated static func keepBuildFacts(_ e: StoredEvent, earlier: [StoredEvent]) -> StoredEvent {
        guard case .object(var p) = e.payload, p["build"] == nil, let version = p["version_id"],
              let prior = earlier.filter({ $0.app == e.app && $0.occurredAt < e.occurredAt
                                         && $0.payload[path: "version_id"] == version && $0.payload[path: "build"] != nil })
                                 .max(by: { $0.occurredAt < $1.occurredAt }),
              case .object(let q) = prior.payload else { return e }
        for k in ["build", "build_processing", "build_uploaded", "testflight_external", "testflight_internal"] where p[k] == nil {
            if let v = q[k] { p[k] = v }
        }
        var out = e
        out.payload = .object(p)
        return out
    }

    /// Drop snapshots from add-ons that are disconnected or not connected; keep core, built-in and sample sources.
    func visibleSnapshots(_ cache: [String: [StoredEvent]]) -> [String: [StoredEvent]] {
        let disconnected = DisconnectedConnections.all()
        let known = Set(addOns.map(\.id)).union(disconnected)
        let connected = Set(addOns.filter { $0.approved && $0.missing.isEmpty && !disconnected.contains($0.id) }.map(\.id))
        return SnapshotVisibility.filterCache(cache, disconnected: disconnected, connectedAddOns: connected, knownAddOns: known)
    }

    /// Synchronously drops any cached items belonging to another project when the active project changes,
    /// before the async refresh finishes repopulating data from the store.
    func handleProjectSwitch() {
        visibleSnapshotMemo = nil
        snapshotRevision &+= 1
        eventsSignature = ""
        insightsProject = .none
        visibleWaitingProject = .none
        visibleWaiting = Self.filterWaiting(
            waiting,
            showsApp: { ProjectStore.shared.shows($0) },
            showsText: { ProjectStore.shared.shows(text: $0) }
        )
        let scopedEvents = events.filter { ProjectStore.shared.shows($0.app) }
        if scopedEvents.count != events.count { events = scopedEvents }
        let scopedCache = snapshotCache.mapValues { rows in
            rows.filter { ProjectStore.shared.shows($0.app) }
        }
        if scopedCache.values.reduce(0, { $0 + $1.count }) != snapshotCache.values.reduce(0, { $0 + $1.count }) {
            snapshotCache = scopedCache
        }
    }

    func seedSnapshotCacheForTesting(_ cache: [String: [StoredEvent]]) {
        snapshotCache = cache
        snapshotRevision &+= 1
        visibleSnapshotMemo = nil
    }

    nonisolated private static func buildSnapshots(_ events: [StoredEvent]) -> [String: [StoredEvent]] {
        let kinds = Set(events.map(\.kind)).filter { kind in
            kind.hasSuffix(".snapshot") || kind.hasPrefix("growth.") || kind.hasPrefix("money.")
                || kind.hasSuffix(".series") || kind.hasSuffix(".changes") || kind.hasSuffix(".items")
                || kind.hasSuffix(".months") || kind.hasPrefix("automation.") || kind.hasPrefix("store.") || kind == "outreach.due" || kind == "outreach.listing" || kind == "outreach.listings" || kind == "plan.step" || kind == "asc.access" || kind == "release.check" || kind == "asc.watch"
        }
        // Lists (many items per app per day) keep the whole day; sections keep only the newest snapshot per app.
        let lists: Set<String> = ["outreach.due", "outreach.listing", "plan.step"]
        var cache: [String: [StoredEvent]] = [:]
        for kind in kinds {
            // Lists keep the newest day as a whole; everything else keeps the newest per app (an app whose
            // snapshot is a day older than another app's mustn't drop off its page).
            let day = lists.contains(kind) ? TodayBuilder.latestSnapshot(events, kind: kind) : events.filter { $0.kind == kind }
            // Custom sections: one per app and section id.
            let group: (StoredEvent) -> String = kind == "section.snapshot"
                ? { ($0.app ?? "") + "|" + ($0.payload[path: "id"]?.string ?? "") }
                : kind == "money.portal" ? { ($0.app ?? "") + "|" + $0.source } : { $0.app ?? "" }
            var chosen = lists.contains(kind) ? day
                : Dictionary(grouping: day, by: group).compactMap { $0.value.max { $0.occurredAt < $1.occurredAt } }
            if kind == "release.snapshot" { chosen = chosen.map { keepBuildFacts($0, earlier: day) } }
            cache[kind] = chosen.sorted { ($0.app ?? "") < ($1.app ?? "") }
        }
        return cache
    }
    struct CheckProgress: Equatable, Sendable {
        var completed: Int
        var total: Int
        var currentName: String
    }

    struct BatchProgress: Equatable, Sendable {
        var completed: Int
        var total: Int
    }

    private(set) var checkProgress: CheckProgress? = nil
    private(set) var batchApproveProgress: BatchProgress? = nil
    var requestedApp: String? = nil

    var audit: [AuditEntry] = []
    /// Alerts a service refuses for now (ntfy's daily limit), by connection.
    private(set) var alertWaits: [String: AlertWait] = [:]
    var waiting: [WaitingAction] = []
    /// Project-scoped subset of `waiting`, recomputed only when `waiting` or the picked project changes.
    /// Safety/dedup callers keep reading global `waiting`; project-facing views read `visibleWaiting`.
    private(set) var visibleWaiting: [WaitingAction] = []
    @ObservationIgnored private var visibleWaitingProject: String?? = .none

    @MainActor
    static func filterWaiting(_ actions: [WaitingAction], showsApp: (String?) -> Bool, showsText: (String) -> Bool) -> [WaitingAction] {
        actions.filter { w in
            if let app = w.app, !app.isEmpty { return showsApp(app) }
            return showsText(w.title + " " + w.detail)
        }
    }
    var status = SystemStatus()
    /// The one health answer every screen, the menu bar and notifications use (see HealthTruth).
    private(set) var truth = HealthTruth.make(connected: 0, brokenConnections: [], badChecks: [], cautionChecks: [], recovering: false, isDemo: true)
    func updateTruth() {
        let t = HealthTruth.make(self, paused: MenuBarSettings.shared.notificationsPaused)
        if t != truth {
            let before = truth
            truth = t
            MacNotifier.shared.healthChanged(from: before, to: t, model: self)
        }
    }
    /// What the insight engine found in the last 60 days, strongest first.
    private(set) var findings: [Finding] = []
    private(set) var ruleStats: [String: RuleStat] = [:]
    /// The latest self-healing result per problem kind, read from the log (survives restarts).
    private(set) var lastHeals: [String: AuditEntry] = [:]

    enum HealState: Equatable { case running, done(String), failed(String) }
    /// While the Keychain was unavailable, log entries were held back; once the key is readable they're written, signed.
    func retryTrustKey() async {
        guard let store = liveStore, await store.pendingAuditCount > 0, let key = Self.trustKey(secrets) else { return }
        await store.setTrustKey(key)
        // The launch could not read the key, so earlier approvals were not tied to their files yet.
        if !TrustFlags.isSet("approvals-bound"), (try? await store.bindApprovalsToFiles()) != nil { TrustFlags.set("approvals-bound") }
    }

    /// Remembers the newest log entry (Keychain), so the next launch can tell if the tail was cut off.
    func saveAuditHead() async {
        guard Self.trustKey(secrets) != nil, let head = try? await liveStore?.auditHead() else { return }
        TrustFlags.setText("audit-head", "\(head.id):\(head.hash)")
    }

    /// Heal scripts and the sandbox switch match what the app signed (see configSignature).
    private(set) var configTrusted = false
    /// Approvals waiting for you after the approval key changed (see ApproveAgain.swift).
    var heldApprovals: [HeldApproval] = []
    var showApproveAgain = false
    static func configSignature(_ c: AppConfig, _ key: SymmetricKey) -> String {
        let fields: [Any] = ["config", c.sandboxAddOns ?? true, (c.healScripts ?? [:]).sorted { $0.key < $1.key }.map { [$0.key, $0.value] }]
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return HMAC<SHA256>.authenticationCode(for: data, using: key).map { String(format: "%02x", $0) }.joined()
    }

    /// Self-healing in progress or finished, by event kind (see AppConfig.healScripts).
    private(set) var heals: [String: HealState] = [:]
    private var healedEvent: [String: Int64] = [:]
    /// A new sale, renewal, refund or review that arrived since the last refresh; the pill shows it for a few seconds.
    private(set) var flash: StoredEvent?
    /// Bumped on every play, including a replay of the same row, so the moment can run again.
    private(set) var flashToken: Int = 0
    /// True when this flash was asked for (a replay, or a missed moment you came back to), not a live arrival.
    private(set) var flashReplays: Bool = false
    private var newestMoment: Millis?
    var addOns: [AddOnRow] = []
    var errorText: String?
    var isDemo = true
    private(set) var config = AppConfig()

    let supportDirectory: URL
    private let runsEngine: Bool
    let secrets = KeychainSecretStore()
    private var secretCatalog: SecretSourceCatalog { SecretSourceCatalog(url: supportDirectory.appending(path: SecretSourceCatalog.fileName)) }
    private var demoStore: Store?
    private(set) var liveStore: Store?
    private var host: PluginHost?
    private var engine: Engine?
    private var morningBusy = false   // the AI line takes a few seconds; a refresh meanwhile mustn't start a second story
    /// Connections whose last checks failed in a row (for the key-watch routine).
    func failingConnections() async -> [String: Int] { await engine?.failing() ?? [:] }
    /// For add-on actions the owner approved (Vercel redeploy).
    var engineForActions: Engine? { engine }
    func succeededConnections() async -> [String: Millis] { await engine?.succeeded() ?? [:] }
    private var loops: [Task<Void, Never>] = []
    private var loadStarted = false
    private var vercelAutoConfigured = false

    var configURL: URL { supportDirectory.appending(path: "config.json") }
    private var currentStore: Store? { isDemo ? demoStore : liveStore }

    init(supportDirectory: URL = AppModel.defaultSupportDirectory(), runsEngine: Bool = true) {
        self.supportDirectory = supportDirectory
        self.runsEngine = runsEngine
        KeychainSecretStore.catalogURL = supportDirectory.appending(path: SecretSourceCatalog.fileName)
    }

    /// Attaches an in-memory or custom live store for unit tests (leaves demo mode and refreshes).
    func attachTestStore(_ store: Store) async {
        liveStore = store
        isDemo = false
        await refresh()
    }

    static func defaultSupportDirectory() -> URL {
        URL.applicationSupportDirectory.appending(path: "Hmunmawi" + (TestProfile.name.map { "-Test-" + $0 } ?? ""), directoryHint: .isDirectory)
    }

    var backupsDirectory: URL { supportDirectory.appending(path: "Backups", directoryHint: .isDirectory) }

    /// Set when a state backup was restored at launch: everything else is fetched again once add-ons are up.
    var refetchAfterRestore = false
    /// Set by any restore: the backup's time, before which re-arriving events must not alert again.
    var restoredFrom: Date?

    /// "Fetch everything again": forgets the add-ons' "already read today" marks (sales backfill, daily reads)
    /// and checks every source now. Safe to repeat: events are deduplicated, nothing is sent twice.
    func fetchEverythingAgain() async {
        // The App Store Connect add-on's "already read" notes (its own folder, and the temp folder older builds used).
        let state = supportDirectory.appending(path: "AddOnState/appstoreconnect")
        for dir in [state, FileManager.default.temporaryDirectory] {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            where ["hm-sales-", "hm-watch-", "hm-mrr-", "cadence-", "sales-day-"].contains(where: f.hasPrefix) && f != "hm-sales-schema" {
                try? FileManager.default.removeItem(at: dir.appending(path: f))
            }
        }
        try? await liveStore?.appendAudit(actor: "owner", action: "backup.refetch", subject: "all sources")
        await engine?.pollEverything()
        await refresh()
    }

    /// The day and time backups were last looked at. Looked at once a day, then hourly: a backup that failed or had no
    /// room is tried again, but not (with its Keychain and iCloud reads) every 20 seconds.
    @ObservationIgnored private var backupLook: (day: String, at: Date)?
    nonisolated static func backupLookDue(_ last: (day: String, at: Date)?, today: String, now: Date) -> Bool {
        guard let last else { return true }
        return last.day != today || now.timeIntervalSince(last.at) >= 3600
    }

    func backUpIfDue() async {
        guard let liveStore, Self.backupLookDue(backupLook, today: Resilience.today(), now: .now) else { return }
        backupLook = (Resilience.today(), .now)
        _ = try? await Resilience.backUpIfDue(store: liveStore, settings: configURL, backups: backupsDirectory)
        await Backups.shared.runIfDue(store: liveStore)
    }

    func catchUpAfterWake() async {
        guard let engine, let liveStore else { return }
        LivePurchases.shared.noteWake()
        try? await liveStore.appendAudit(actor: "app", action: "heal.caught_up", subject: "after sleep")
        // Wi-Fi usually needs a few seconds after a wake; checking at once made every add-on fail and back off.
        try? await Task.sleep(for: .seconds(20))
        await engine.pollEverything()
        await refresh()
        await LivePurchases.shared.catchUpAfterWake()
    }

    func load() async {
        watchForReturn()
        // The dashboard and Settings both call this at launch; only the first one starts things.
        guard !loadStarted else { return }
        loadStarted = true
        // Public builds: boot out and remove any user LaunchAgent whose program is gone
        // (including a leftover keychain-watch from an older owner/build copy).
        Task.detached(priority: .utility) { [weak self] in
            let cleaned = StaleLaunchAgents.cleanUserAgentsIfNeeded()
            if !cleaned.isEmpty {
                Self.logStartup("removed stale LaunchAgents with missing programs: \(cleaned.joined(separator: ", "))")
            }
            if let outcome = await LoginAgentRepair.repairIfNeeded() {
                Self.logStartup("repaired login agent (\(outcome.reason)): \(outcome.repaired ? "enabled" : "needs approval")")
                await self?.recordLoginAgentRepair(outcome)
            }
        }
        do {
            let addOnsDir = supportDirectory.appending(path: "Add-ons", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: addOnsDir, withIntermediateDirectories: true)
            // The data and log folders are yours only (everything inside inherits the protection).
            for dir in [supportDirectory, URL.libraryDirectory.appending(path: "Logs/Hmunmawi")] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            }
            Self.stage("start")
            let livePath = supportDirectory.appending(path: "hmunmawi.sqlite").path
            // No database yet = a brand-new install: it gets the starter routines switched on (see Routines.seedIfNeeded).
            let freshInstall = !FileManager.default.fileExists(atPath: livePath)
            let demoPath = supportDirectory.appending(path: "demo.sqlite").path
            let backups = backupsDirectory
            if Resilience.needsUpgrade(databaseAt: livePath) { busyNote = "Upgrading database…" }
            // Opening is done off the main thread, so the window never freezes while it runs: check the database
            // (a damaged one is restored from the newest healthy backup), keep a copy before any upgrade, then open.
            let livePathURL = supportDirectory
            let (startup, live, demo, upgradeBackup, restored) = try await Task.detached(priority: .userInitiated) {
                // Quick check at launch; the full one runs after the window is up (see below), and if it ever
                // finds damage, the next launch does the full check and restores from a backup.
                let restored = Backups.applyPending(support: livePathURL)
                let full = UserDefaults.standard.bool(forKey: "HMFullCheckNextLaunch")
                let startup = try Resilience.prepare(databaseAt: livePath, backups: backups, full: full)
                if full { UserDefaults.standard.set(false, forKey: "HMFullCheckNextLaunch") }
                let upgradeBackup = try? Resilience.backUpBeforeUpgrade(databaseAt: livePath, backups: backups)
                return (startup, try Store(path: livePath), try Store(path: demoPath), upgradeBackup ?? nil, restored)
            }.value
            Self.stage("database opened")
            busyNote = nil
            try await DemoData.seedIfEmpty(demo)
            // The key first, so even these early entries are signed (an unsigned one after signed ones reads as tampering).
            let trustStart = await startTrust(live, restored: restored != nil)
            await live.setRequireSignedApprovals(true)   // no key (Keychain silent): approvals are not trusted, never waved through
            if let upgradeBackup { try? await live.appendAudit(actor: "app", action: "heal.upgrade_backup", subject: upgradeBackup) }
            if let restored {
                try? await live.appendAudit(actor: "owner", action: "backup.restored", subject: restored.file,
                                            detail: .object(["kept_newer_rows": .number(Double(restored.kept))]))
                Backups.shared.noteRestored(restored.file, kept: restored.kept)
                refetchAfterRestore = restored.state   // a state backup holds only what can't be fetched: fetch the rest
                restoredFrom = restored.madeAt
            }
            switch startup {
            case .healthy: break
            case .restored(let file):
                try? await live.appendAudit(actor: "app", action: "heal.restored", subject: file)
            case .startedFresh(let aside):
                try? await live.appendAudit(actor: "app", action: "heal.fresh_start", subject: aside)
            case .restoredState(let file, let madeAt):
                // Only what can't be fetched came back: fetch the rest, quietly for events before the backup.
                try? await live.appendAudit(actor: "app", action: "heal.restored_state", subject: file)
                refetchAfterRestore = true
                restoredFrom = madeAt
            }
            // A restore chosen in Settings that couldn't be applied: say why (nothing was changed).
            let failedNote = Resilience.restoreFailedFile(supportDirectory)
            if let why = try? String(contentsOf: failedNote, encoding: .utf8) {
                try? FileManager.default.removeItem(at: failedNote)
                try? await live.appendAudit(actor: "app", action: "backup.restore_failed", subject: why)
                Self.logStartup("restore failed: \(why)")
                Backups.shared.noteRestoreFailed(why)
            }
            Self.stage("before daily backup")
            _ = try? await Resilience.backUpIfDue(store: live, settings: configURL, backups: backupsDirectory)
            Self.stage("before settings load")
            QuotaLedger.shared.load()
            config = try AppConfig.load(from: configURL)
            Routines.shared.seedIfNeeded(freshInstall: freshInstall)
            Routines.shared.start(model: self)
            KeepAwake.shared.start()
            // The weekly digest & sales alert rules switch on once you connect iMessage or ntfy (never silently on Launch #2 without either).
            let hasIMessage = config.plugins["imessage"]?.isEmpty == false
            let hasNtfy = config.plugins["ntfy"]?.isEmpty == false
            if !UserDefaults.standard.bool(forKey: "HMOfficialSalesAlertAdded"), hasIMessage || hasNtfy {
                if !config.rules.contains(where: { $0.id == "tpl-official-sales-day" }) {
                    var actions = [RuleAction]()
                    if hasIMessage { actions.append(RuleAction(action: "notify", resource: "imessage")) }
                    if hasNtfy { actions.append(RuleAction(action: "notify", resource: "ntfy")) }
                    let r = Rule(id: "tpl-official-sales-day", name: "Official daily sales report", when: OfficialSalesReport.kind,
                                 actions: actions, priority: 2, cooldownSeconds: 20 * 3600, approval: .auto, dryRun: false, enabled: true)
                    config.rules.append(r)
                    try? config.save(to: configURL)
                }
                UserDefaults.standard.set(true, forKey: "HMOfficialSalesAlertAdded")
            }
            if !UserDefaults.standard.bool(forKey: "HMStageAlertRulesAdded"), hasIMessage || hasNtfy {
                let have = Set(config.rules.map(\.id))
                for r in StageAlertPrefs.rules(imessage: hasIMessage, ntfy: hasNtfy) where !have.contains(r.id) {
                    config.rules.append(r)
                }
                try? config.save(to: configURL)
                UserDefaults.standard.set(true, forKey: "HMStageAlertRulesAdded")
            }
            // A failed App Store webhook sync or daily check also goes to iMessage and ntfy (added once; deleting it is respected).
            if !UserDefaults.standard.bool(forKey: AscWebhookAlert.defaultsKey), hasIMessage || hasNtfy {
                if !config.rules.contains(where: { $0.id == AscWebhookAlert.ruleID }) {
                    config.rules.append(AscWebhookAlert.rule(imessage: hasIMessage, ntfy: hasNtfy))
                    try? config.save(to: configURL)
                }
                UserDefaults.standard.set(true, forKey: AscWebhookAlert.defaultsKey)
            }
            if !UserDefaults.standard.bool(forKey: "HMWeeklyDigestAdded"), hasIMessage {
                if !config.rules.contains(where: { $0.id == "tpl-weekly-digest" }) {
                    var r = RuleTemplates.notify("tpl-weekly-digest", "story.weekly", "imessage")
                    r.name = "The weekly digest"
                    config.rules.append(r)
                    try? config.save(to: configURL)
                }
                UserDefaults.standard.set(true, forKey: "HMWeeklyDigestAdded")
                // The first one is the next scheduled time, never a late one for a week that's already gone.
                if let slot = WeeklySchedule.dueSlot(now: .now, weekday: Self.digestWeekday, hour: Self.digestHour) {
                    UserDefaults.standard.set(slot.localDay, forKey: "HMWeeklyDigestSent")
                }
            }
            // A different signing identity than last launch (development build -> release build, new certificate):
            // macOS forgets the privacy grants, so say exactly which to switch on again (Settings -> Permissions).
            if let now = SigningIdentity.current() {
                let prev = UserDefaults.standard.string(forKey: "HMSigningIdentity")
                if let note = SigningIdentity.changeNote(previous: prev, current: now) {
                    Permissions.shared.identityChangeNote = note
                    UserDefaults.standard.set(note, forKey: "HMSigningChangeNote")
                    try? await live.appendAudit(actor: "app", action: "app.signing_changed", subject: now, detail: .object(["note": .string(note)]))
                }
                UserDefaults.standard.set(now, forKey: "HMSigningIdentity")
            }
            // Keys saved by an older Hmunmawi (older Keychain name) come across first, then file-backed ones.
            LegacySecretMigrator.migrateKeychain(into: secrets)
            if TestProfile.name == nil { _ = Backups.vault.key() }   // the backup key moves in with the other keys, when it may be read
            // File-backed ones are imported in the background once the window is up (see `startSecretRebind`): a key
            // file in a protected folder can make macOS show a permission prompt, and that must never freeze launch.
            // Trust settings are signed with a key only Hmunmawi keeps (Keychain): agent permissions and add-on
            // approvals changed outside the app don't count. Today's are trusted once, when this is first on.
            let trust = trustStart.key
            if let trust {
                if !TrustFlags.isSet("trust-signed", legacyDefaultsKey: "HMTrustSigned") {
                    _ = try? await live.signUnsignedApprovals()
                    AgentPolicy.shared.signCurrent(trust)
                    TrustFlags.set("trust-signed")
                }
                // Approvals made up to 1.9.26 are tied to the add-on's exact files once; after that the earlier form
                // no longer counts for an add-on you added.
                if !TrustFlags.isSet("approvals-bound"), (try? await live.bindApprovalsToFiles()) != nil {
                    TrustFlags.set("approvals-bound")
                }
            }
            if !AgentPolicy.shared.verify(trust) {
                try? await live.appendAudit(actor: "app", action: "trust.agent_policy_changed",
                                            subject: trust == nil ? "Keychain unavailable" : "changed outside Hmunmawi",
                                            detail: .object(["note": .string("Agents may do nothing without your OK until you set their permissions again in Settings → Rules.")]))
            }
            if trust == nil { try? await live.appendAudit(actor: "app", action: "trust.keychain_unavailable", subject: "approvals not checked this session") }
            // The two settings that can run your own scripts or switch the add-on sandbox off are signed too; changed
            // in config.json outside the app, they're not used (sandbox stays on, no heal scripts) until set in the app.
            if let trust, !TrustFlags.isSet("config-signed", legacyDefaultsKey: "HMConfigTrustSigned") {
                UserDefaults.standard.set(Self.configSignature(config, trust), forKey: "HMConfigTrustSig")
                TrustFlags.set("config-signed")
            }
            configTrusted = trust.map { UserDefaults.standard.string(forKey: "HMConfigTrustSig") == Self.configSignature(config, $0) } ?? false
            if !configTrusted, config.sandboxAddOns == false || !(config.healScripts ?? [:]).isEmpty {
                try? await live.appendAudit(actor: "app", action: "trust.config_changed", subject: "heal scripts / sandbox",
                                            detail: .object(["note": .string("Changed outside Hmunmawi: the sandbox stays on and no heal script runs until you set them in the app.")]))
            }
            // The activity log is checked once per launch: any entry changed, removed or re-ordered outside the app
            // is named (security audit, Nov 2026). From the first signed entry on, unsigned rewrites show up too.
            if trust != nil {
                let signedBefore = TrustFlags.isSet("audit-signed", legacyDefaultsKey: "HMAuditSigned")
                // Named once per break, not again at every launch.
                if let broken = try? await live.firstBrokenAuditEntry(requireSigned: signedBefore),
                   TrustFlags.text("audit-broken-at") != String(broken) {
                    TrustFlags.setText("audit-broken-at", String(broken))
                    try? await live.appendAudit(actor: "app", action: "trust.audit_log_changed", subject: "entry \(broken)",
                                                detail: .object(["note": .string("The activity log doesn't match its signatures at or after this entry: it was changed outside Hmunmawi, or the Keychain was unavailable when it was written.")]))
                }
                // The newest entry as of last time must still be there (cutting off the tail leaves a valid chain).
                if let saved = TrustFlags.text("audit-head"), let sep = saved.firstIndex(of: ":"),
                   let id = Int64(saved[..<sep]),
                   (try? await live.auditEntryExists(id: id, hash: String(saved[saved.index(after: sep)...]))) == false {
                    try? await live.appendAudit(actor: "app", action: "trust.audit_log_changed", subject: "newest entries removed",
                                                detail: .object(["note": .string("Entries written after the last check are missing from the activity log.")]))
                }
                await saveAuditHead()
                TrustFlags.set("audit-signed")
            }
            AgentBridge.shared.start(model: self)
            StudioModel.shared.startIfOn()
            OfferCodes.shared.importPendingPortalFile()
            Money.shared.loadCache()                       // so the saved currency has its rate before anything is drawn
            Money.shared.setTarget(config.displayCurrency)
            Task { await Money.shared.load() }

            Self.stage("before add-ons")
            let host = PluginHost(store: live, gate: NetworkGate(secrets: secrets),
                                  logsDirectory: URL.libraryDirectory.appending(path: "Logs/Hmunmawi"),
                                  mac: AppMacAbilities())
            await host.setStagingDirectory(supportDirectory.appending(path: "AddOnRun", directoryHint: .isDirectory))
            let bundledAddOns = Bundle.main.resourceURL?.appending(path: "Add-ons")
            await host.discover(in: [bundledAddOns, addOnsDir].compactMap { $0 }, bundled: bundledAddOns)
            for plugin in await host.plugins {
                await host.setSettings(config.settingsJSON(for: plugin.manifest.id), for: plugin.manifest.id)
            }
            await host.setSandbox(configTrusted ? (config.sandboxAddOns ?? true) : true)
            await live.setQuietHours(config.quietHours ?? .standard)
            Self.stage("before engine")
            let engine = Engine(store: live, host: host, rules: config.rules, stamps: TestProfile.name == nil ? .standard : .memory())

            demoStore = demo
            liveStore = live
            await Fixtures.seedNoHub(live)
            self.host = host
            self.engine = engine
            // After any restore (full or "Your data"), before the first check: events from before the backup were
            // already alerted on once, so they're stored quietly when they come back.
            if let made = restoredFrom {
                let ids = Set(await host.plugins.filter { $0.manifest.poll != nil }.map(\.manifest.id))
                await engine.quietBefore(Millis(made.timeIntervalSince1970 * 1000), addOns: ids)
                restoredFrom = nil
            }
            if runsEngine {
                loops.append(Task.detached { await engine.run() })
                loops.append(Task { [weak self] in
                    var ticks = 0
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(20))
                        await self?.localFeeds(ticks)
                        ticks += 1
                        // A window on screen refreshes every 20 s; with none showing (closed, hidden or covered),
                        // every 5 minutes, which still feeds story, status and fix-script alerts. Screens catch up
                        // the moment the app comes forward (MainView refreshes on activation).
                        if Self.windowOnScreen() || ticks % 15 == 0 { await self?.refresh() }
                        // Measured Claude API spend for "Costs a month": every 30 minutes, whether or not a screen shows it.
                        if ticks % 90 == 1 { await Credits.shared.refreshLive(); await AIAccounts.shared.refreshAll() }
                        await self?.backUpIfDue()
                    }
                })
                // After the Mac wakes, every add-on checks in at once instead of waiting for its timer.
                loops.append(Task { [weak self] in
                    for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification) {
                        await self?.catchUpAfterWake()
                    }
                })
            }
            await refreshAddOns()
            await findHeldApprovals()
            showApproveAgain = !heldApprovals.isEmpty
            startSecretRebind()
            startLivePurchases()
            ProjectStore.shared.onChange = { [weak self] in
                guard let self else { return }
                self.handleProjectSwitch()
                Task { await self.refresh() }
            }
            Self.stage("before first refresh")
            await refresh()
            Self.stage("ready")
            if refetchAfterRestore { refetchAfterRestore = false; Task { [weak self] in await self?.fetchEverythingAgain() } }
            Diagnostics.shared.start(store: live)
            // The complete database check, in the background after launch.
            Task.detached(priority: .background) { [weak self] in
                guard Resilience.health(livePath) == .damaged else { return }
                UserDefaults.standard.set(true, forKey: "HMFullCheckNextLaunch")
                Self.logStartup("background check: database damage found; restoring at next launch")
                await MainActor.run { self?.startError = "The database check found damage. Quit and reopen Hmunmawi to restore it from the latest backup." }
            }
        } catch {
            busyNote = nil
            startError = (error as? SQLiteError).map { "Hmunmawi couldn't start. \($0.plain)" } ?? "Hmunmawi couldn't start: \(error)"
            errorText = startError
            Self.logStartup(startError ?? "")
        }
    }

    /// A startup that failed, shown across the window (never only on one card) with a Retry.
    var startError: String?

    /// Tries starting again after a failure (e.g. once a locked or busy database is free).
    func retryStart() async {
        startError = nil; errorText = nil; loadStarted = false
        await load()
    }

    /// Each startup stage with the time since launch, in app.log (finds a slow or stuck step).
    @ObservationIgnored static let launchClock = ContinuousClock.now
    static func stage(_ name: String) {
        let ms = (ContinuousClock.now - launchClock).components
        logStartup(String(format: "startup %@ +%.0f ms", name, Double(ms.seconds) * 1000 + Double(ms.attoseconds) / 1e15))
    }

    /// Startup problems go to ~/Library/Logs/Hmunmawi/app.log too, so they can be found later.
    nonisolated static func logStartup(_ text: String) {
        let dir = URL.libraryDirectory.appending(path: "Logs/Hmunmawi")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "app.log")
        let line = "\(Date.now.formatted(.iso8601)) \(text)\n"
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: file, atomically: true, encoding: .utf8) }
    }

    @ObservationIgnored private var eventsSignature = ""
    /// What the earnings by month were last added up from (see refreshOnce).
    @ObservationIgnored private var monthsSignature = ""

    /// Daily figures can arrive from two places (a native connection and a script feed, e.g. your own scripts): keep one
    /// per app per day, the newest, so nothing is counted twice.
    /// Every metric in the last 60 days, across all projects (for judging changes). Worked out off the main thread.
    func historyMetrics() async -> [Metric] {
        let rows = Self.oneSourcePerDay(insightWindow.rows)
        return await Task.detached(priority: .utility) { MetricExtractor.extract(rows) }.value
    }

    nonisolated static func oneSourcePerDay(_ events: [StoredEvent]) -> [StoredEvent] { DailyEvents.oneSourcePerDay(events) }

    /// One refresh at a time: a call while one runs asks for one more pass afterwards (never two at once, which
    /// could update the in-memory window twice).
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var refreshAgain = false
    /// The last 9 days of events in memory; each refresh fetches only what's new (see EventWindow).
    @ObservationIgnored private var window = EventWindow(days: 9)
    /// 60 days for insights, lean: loaded once, then only new rows are read.
    @ObservationIgnored private var insightWindow = EventWindow(days: 60, lean: true)
    @ObservationIgnored private var insightsProject: String?? = .none
    /// Monthly recurring revenue per app and in total, with its 30/90-day projection (nil until the first report).
    private(set) var mrr: MRRSummary?
    /// Per app: trials, cancels, failed payments, refunds and renewal by plan (Apple's Subscription Event report).
    private(set) var subTruth: [String: SubscriptionTruth] = [:]
    /// Countries whose subscribers pay well under the app's usual amount each (a Playbook tip).
    private(set) var countryFlags: [CountryValue] = []
    @ObservationIgnored private var windowStore: ObjectIdentifier?
    /// True once insights have been worked out at least once (digests wait for it, so they're never empty).
    @ObservationIgnored private var insightsReady = false
    /// The last weekly digest text (what agents read; worked out once a week, never on every refresh).
    @ObservationIgnored private(set) var lastDigestText: String?
    /// The newest stored event id the screens have seen (changes whenever anything new is stored). Observed, so
    /// views keyed on it (Payday) redraw and reload when it moves.
    private(set) var windowLastID: Int64 = 0

    @ObservationIgnored private var lastRefreshAt: Date = .distantPast

    func refreshIfStale(minInterval: TimeInterval) async {
        guard Date.now.timeIntervalSince(lastRefreshAt) >= minInterval else { return }
        await refresh()
    }

    func refresh() async {
        if refreshing { refreshAgain = true; return }
        refreshing = true
        defer { refreshing = false }
        repeat {
            refreshAgain = false
            await refreshOnce()
        } while refreshAgain
        lastRefreshAt = .now
        if !isDemo && runsEngine && !TestProfile.runningUnitTests {
            Task { await Outreach.syncFromOrigin() }
            Task { await PlaybookActionStore.shared.refreshFromHub() }
        }
    }

    /// What App Store Connect showed about versions not on the App Store yet (see ReleaseEvidence). Kept between starts.
    @ObservationIgnored private(set) var releaseEvidence = ReleaseEvidence()
    @ObservationIgnored private var evidenceStore: ObjectIdentifier?
    @ObservationIgnored private var unreleasedMark = ""
    private static let evidenceKey = "HMReleaseEvidence"

    /// Crash figures and open problems without builds no customer could have; every screen, alert and page reads the
    /// result. The work happens off the main thread.
    private func withoutUnreleased(_ rows: [StoredEvent], store: Store, now: Millis) async -> [StoredEvent] {
        let keeps = store === liveStore && !TestProfile.runningUnitTests
        var start = releaseEvidence, older: [StoredEvent] = []
        if evidenceStore != ObjectIdentifier(store) {
            start = (keeps ? UserDefaults.standard.data(forKey: Self.evidenceKey) : nil)
                .flatMap { try? JSONDecoder().decode(ReleaseEvidence.self, from: $0) } ?? ReleaseEvidence()
            // Older than the in-memory days: a version list is only stored when it changes.
            do {
                older = try await store.events(kind: "versions.snapshot", since: 0)
                    + store.events(kind: ReleaseStage.stageKind, since: now - 60 * TodayBuilder.day)
                evidenceStore = ObjectIdentifier(store)
            } catch { older = [] }   // tried again on the next refresh
        }
        let before = start, extra = older
        let (evidence, result) = await Task.detached(priority: .userInitiated) {
            var e = before
            e.absorb(extra)
            e.absorb(rows)
            return (e, e.scoped(rows, now: now))
        }.value
        if evidence != releaseEvidence {
            releaseEvidence = evidence
            if keeps, let d = try? JSONEncoder().encode(evidence) { UserDefaults.standard.set(d, forKey: Self.evidenceKey) }
        }
        unreleasedMark = result.mark
        return result.events
    }

    /// Rows read straight from the store, with the same rule as the screens.
    func withoutUnreleased(_ rows: [StoredEvent]) -> [StoredEvent] {
        releaseEvidence.scoped(rows, now: Millis(Date.now.timeIntervalSince1970 * 1000)).events
    }

    private func refreshOnce() async {
        guard let store = currentStore else { return }
        do {
            let nowMs = Millis(Date.now.timeIntervalSince1970 * 1000)
            if windowStore != ObjectIdentifier(store) { window.reset(); insightWindow.reset(); windowStore = ObjectIdentifier(store) }
            Doing.step("reading new events")
            defer { Doing.step("drawing") }
            var w = window
            try await w.update(from: store, now: nowMs)
            window = w
            if w.lastID != windowLastID { windowLastID = w.lastID }
            let recent = await withoutUnreleased(w.rows, store: store, now: nowMs)
            // X numbers come from one source at a time: X's official API once it is connected and has read, else your X file.
            let xOfficial = addOns.contains { $0.id == XSourceChoice.official && $0.approved && $0.missing.isEmpty }
                && !DisconnectedConnections.contains(XSourceChoice.official)
            let window8 = recent.filter { $0.occurredAt > nowMs - 8 * TodayBuilder.day }
            let xReadings = window8.filter { $0.source == XSourceChoice.official }
            let xActive = xOfficial && !xReadings.isEmpty
            XSafariReader.shared.apiActive = xActive
            await engine?.setCovered(xActive ? [XSourceChoice.file] : [])
            let xState = "\(xActive)|\(xReadings.contains { !XSourceChoice.isOld($0, now: nowMs) })"
            let all: [StoredEvent] = Self.oneSourcePerDay(XSourceChoice.apply(window8, connected: xOfficial, now: nowMs).reversed())
            let salesRowsForProjects = (try? await store.events(kind: "revenue.daily", since: Millis(Date.now.addingTimeInterval(-15 * 86_400).timeIntervalSince1970 * 1000))) ?? []
            let nativeForProjects = NativeApps.snapshots(events: all + salesRowsForProjects, short: { ComingSoon.shortName($0) })
            ProjectStore.shared.suggest(from: all + nativeForProjects)
            // The selected project only (all projects when none is picked).
            let fresh = all.filter { ProjectStore.shared.shows($0.app) }
            // Every 20 s this runs; when no event came in, nothing the screens draw from is replaced, so SwiftUI
            // has nothing to redraw and an open window stays at ~0% CPU.
            // The window's newest id is part of it: a re-count of an older day replaces a row without changing the
            // count or the first/last ids.
            // Which launchd jobs are failing right now: when one recovers on its own, the card is rebuilt (its
            // old failure stops being Today's worry) even though no new event came in.
            if MacAutomations.shared.lastRead == nil || Date.now.timeIntervalSince(MacAutomations.shared.lastRead!) > 300 {
                await MacAutomations.shared.refresh()
            }
            let jobStates = HealthCheck.macJobStates(), jobsReadAt = HealthCheck.macReadAt()
            let routineList = MyRoutines.read(), routineIDs = MyRoutines.ids(routineList), pausedIDs = MyRoutines.pausedIDs(routineList)
            // Self-healing: a failure or "needs a look" whose job is gone gets a stored closing note, so every reader
            // (menu bar, portal, hm, rules) agrees, not only the screens that run the check. Idempotent.
            for r in JobFailures.retirements(all, states: jobStates, readAt: jobsReadAt, routines: routineIDs, paused: pausedIDs) {
                var payload: [String: JSONValue] = [:]
                if let l = r.label { payload["label"] = .string(l) }
                if let id = r.routine { payload["routine"] = .string(id) }
                let ev = Event(source: "hmunmawi", kind: JobFailures.retiredKind, app: r.app, payload: .object(payload),
                               occurredAt: nowMs, dedupeKey: r.dedupeKey)
                _ = try? await store.ingest(ev, rules: [])
            }
            let failingJobs = jobStates.filter { $0.value == "failed" }.keys.sorted().joined(separator: ",")
            let webhookAt = LivePurchases.shared.ascWebhookReport?.at.timeIntervalSince1970 ?? 0
            let day = Date.now.localDay
            let signature = "\(day)|\(ProjectStore.shared.projects.hashValue)|\(failingJobs)|\(routineIDs.sorted().joined(separator: ","))|\(pausedIDs.sorted().joined(separator: ","))|\(ProjectStore.shared.selectedID ?? "all")|\(fresh.count)|\(fresh.first?.id ?? 0)|\(fresh.last?.id ?? 0)|\(w.lastID)|\(w.epoch)|\(String(describing: store === liveStore))|\((try? await store.cardJobsFingerprint()) ?? "")|\(webhookAt)|\(xState)|\(unreleasedMark)"
            // Insights look back 60 days, so late reports for older days (a sales backfill) count too: the window
            // is brought up to date on every refresh, and insights re-run only when it changed.
            Doing.step("working out insights")
            var iw = insightWindow
            let insightsChanged = try await iw.update(from: store, now: nowMs)
            insightWindow = iw
            if insightsChanged || signature != eventsSignature || insightsProject != ProjectStore.shared.selectedID {
                insightsProject = ProjectStore.shared.selectedID
                let mrrRows = iw.rows.filter { $0.kind == "subscription.mrr" && ProjectStore.shared.shows($0.app) }
                mrr = await Task.detached(priority: .utility) { MRRSummary(mrrRows) }.value
                // Apple's subscription events go back up to a year (renewal by plan), beyond the insight window.
                let subRows = ((try? await store.events(kind: "subscription.events", since: 0)) ?? []).filter { ProjectStore.shared.shows($0.app) }
                let dailyRows = iw.rows.filter { $0.kind == "revenue.daily" && ProjectStore.shared.shows($0.app) }
                (subTruth, countryFlags) = await Task.detached(priority: .utility) {
                    (SubscriptionTruth.make(subRows), CountryValue.flags(mrr: mrrRows, daily: dailyRows, subs: subRows))
                }.value
                let evidence = releaseEvidence, insightRows = iw.rows
                let released = await Task.detached(priority: .utility) { evidence.scoped(insightRows, now: nowMs).events }.value
                let history: [StoredEvent] = Self.oneSourcePerDay(released).filter { ProjectStore.shared.shows($0.app) }
                findings = await Task.detached(priority: .utility) { InsightEngine.run(MetricExtractor.extract(history)) }.value
                insightsReady = true
            }
            if signature != eventsSignature {
            eventsSignature = signature
            Doing.step("preparing the pages")
            // The picked project only, like every other number on screen (all projects when none is picked).
            let scoped = recent.filter { ProjectStore.shared.shows($0.app) }
            // A Mac job that failed and has since run fine again isn't Today's worry (Health already says so).
            card = try await store.today(recent: JobFailures.withoutRecovered(scoped, states: jobStates, readAt: jobsReadAt, routines: routineIDs, paused: pausedIDs))
            apps = await store.appSummaries(recent: scoped)
            // Sorting and grouping happen off the main thread; the screen only receives the finished lookup.
            var cache = await Task.detached(priority: .userInitiated) { Self.buildSnapshots(fresh) }.value
            // Apps the script feed doesn't describe get their page from Hmunmawi's own add-on data (see NativeApps).
            // Two weeks of daily sales are read for it, because the in-memory window is shorter (reusing the 15-day query above).
            let native = NativeApps.snapshots(events: fresh + salesRowsForProjects, short: { ComingSoon.shortName($0) })
            if !native.isEmpty { cache["app.snapshot"] = (cache["app.snapshot"] ?? []) + native }
            events = fresh
            let visible = visibleSnapshots(cache)
            if visible != snapshotCache || day != shownDay {
                snapshotCache = visible
                snapshotRevision &+= 1
                visibleSnapshotMemo = nil
            }
            shownDay = day
            overviewFacts = OverviewFacts(model: self)
            APPName.known = (cache["app.snapshot"] ?? []).compactMap(\.app)
            WorldWatch.developerSites = ProjectStore.shared.projects.flatMap(\.members).filter { $0.contains(".") && !$0.contains(" ") }
            await postStoryEvents()
            await checkRatingDrops()
            syncPluginQuotas()
            await checkQuotas()
            PublicRatings.runIfDue(model: self)
            ruleStats = (try? await liveStore?.ruleStats()) ?? [:]
            lastHeals = (try? await liveStore?.latestHeals()) ?? [:]
            noticeNewMoment(in: fresh)
            healIfNeeded(fresh)
            }
            await postMorningStory()
            await postWeeklyDigest()
            let rules = config.rules + DemoData.rules
            Doing.step("checking what waits for you")
            var actions: [WaitingAction] = []
            var retiredStoreReviews: [Job] = []
            var duplicateShield: [Job] = []
            var seenShield: Set<String> = []
            for job in try await store.jobs(in: .waitingApproval) {
                if job.kind == "playbook.asc-review" {
                    retiredStoreReviews.append(job)
                    continue
                }
                if job.kind == "agent.request",
                   job.payload[path: "command"]?.string == "shield-fix" {
                    let vid = job.payload[path: "args.version_id"]?.string ?? ""
                    let item = job.payload[path: "args.item"]?.string ?? ""
                    let key = "\(vid)|\(item)"
                    if !vid.isEmpty, !item.isEmpty, seenShield.contains(key) {
                        duplicateShield.append(job)
                        continue
                    }
                    if !vid.isEmpty, !item.isEmpty { seenShield.insert(key) }
                }
                let event: StoredEvent? = if let id = job.eventID { try await store.event(id) } else { nil }
                let ruleName = rules.first { $0.id == job.ruleID }?.name
                let jobApp = event?.app ?? job.payload[path: "app"]?.string
                actions.append(WaitingAction(job: job, title: JobText.title(job),
                                             detail: JobText.detail(job, event: event, ruleName: ruleName),
                                             app: jobApp))
            }
            if !isDemo {
                for job in retiredStoreReviews + duplicateShield {
                    try? await store.skip(job.id, by: "playbook")
                }
            }
            // Assigned only when something differs: every assignment redraws the screens that read it, and this
            // runs every 20 s.
            // Sample data is never something to approve: its made-up jobs are not shown as waiting for you.
            if isDemo { actions = [] }
            let waitingChanged = actions.map({ "\($0.id)|\($0.job.updatedAt)|\($0.title)|\($0.detail)|\($0.app ?? "")" }) != waiting.map({ "\($0.id)|\($0.job.updatedAt)|\($0.title)|\($0.detail)|\($0.app ?? "")" })
                || actions.map(\.job.payload) != waiting.map(\.job.payload)
            if waitingChanged {
                waiting = actions
            }
            let currentProject = ProjectStore.shared.selectedID
            if waitingChanged || visibleWaitingProject != .some(currentProject) {
                visibleWaitingProject = .some(currentProject)
                let scopedWaiting = Self.filterWaiting(
                    waiting,
                    showsApp: { ProjectStore.shared.shows($0) },
                    showsText: { ProjectStore.shared.shows(text: $0) }
                )
                if scopedWaiting.map(\.id) != visibleWaiting.map(\.id)
                    || scopedWaiting.map(\.job.updatedAt) != visibleWaiting.map(\.job.updatedAt)
                    || scopedWaiting.map(\.title) != visibleWaiting.map(\.title)
                    || scopedWaiting.map(\.detail) != visibleWaiting.map(\.detail) {
                    visibleWaiting = scopedWaiting
                }
            }
            // Exchange rates older than a day are fetched again here (a failed fetch no longer keeps them silently).
            Task { await Money.shared.refreshIfStale() }
            if !isDemo {
                Task { await DealListings.shared.pollOpenPRsIfDue() }
            }
            // Under 1 GB free, saving can fail: say so instead of failing quietly.
            let free = (try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage ?? Int64.max
            let low = free < 1_000_000_000
            if low != lowDisk { lowDisk = low }
            // Computed once per refresh; screens read these instead of recomputing them on every draw.
            Doing.step("checking health")
            await Permissions.shared.refreshIfStale(from: self)
            let checks = HealthCheck.checks(self, permissions: Permissions.shared.snapshot), trend = HealthCheck.crashTrend(self)
            if checks.map(\.signature) != healthChecks.map(\.signature) { healthChecks = checks }
            if trend.map(\.1) != crashTrend.map(\.1) || trend.map(\.0) != crashTrend.map(\.0) { crashTrend = trend }
            // Daily proceeds by month and app for the "Earned by month" chart, from the store (older than the
            // events kept in memory). One source per day: the App Store Connect connection wins over a script feed.
            // Read again only when something changed: this runs every 20 s, and a year of sales is thousands of rows.
            if let store = liveStore, monthsSignature != signature {
                Doing.step("adding up earnings by month")
                let since = Millis(Date.now.addingTimeInterval(-400 * 86_400).timeIntervalSince1970 * 1000)
                let read = try? await store.events(kind: "revenue.daily", since: since)
                if read != nil { monthsSignature = signature }   // a failed read is tried again next time
                let rows = read ?? []
                let history = snapshots("money.portal").first?.payload[path: "history_from"]?.string
                // The one dedupe rule (DailyEvents.oneSourcePerDay): Apple's rows first, complete over partial, newest;
                // apps keyed on their normalised short name, then shown by their pretty name. Run off @MainActor.
                let (rawByMonth, partial) = await Task.detached(priority: .utility) { () -> ([String: [String: Double]], Set<String>) in
                    var m: [String: [String: Double]] = [:]
                    for e in Self.oneSourcePerDay(rows) {
                        guard let day = e.payload[path: "day"]?.string, day.count >= 7, let v = e.payload[path: "proceeds_usd"]?.number else { continue }
                        m[String(day.prefix(7)), default: [:]][e.app ?? "App", default: 0] += v
                    }
                    let p = MonthCoverage.partialMonths(
                        knownDays: rows.compactMap { $0.payload[path: "day"]?.string },
                        partialDays: rows.filter { $0.payload[path: "partial"] == .bool(true) }.compactMap { $0.payload[path: "day"]?.string },
                        historyFrom: history)
                    return (m, p)
                }.value
                var byMonth: [String: [String: Double]] = [:]
                for (ym, appsMap) in rawByMonth {
                    for (rawApp, v) in appsMap {
                        byMonth[ym, default: [:]][APPName.pretty(rawApp), default: 0] += v
                    }
                }
                if partial != partialMonths { partialMonths = partial }
                if historyFrom != history { historyFrom = history }
                if byMonth != dailyProceeds { dailyProceeds = byMonth }
            }
            // Fatal freezes for the Stability card: read-only, every 3 hours, tracked only (no events, no alerts).
            if !isDemo {
                FreezeWatch.shared.load(from: supportDirectory)
                let secrets = self.secrets
                FreezeWatch.shared.refreshIfDue(enabled: addOns.contains { $0.id == "sentry" && $0.approved },
                                                settings: config.settingsJSON(for: "sentry"),
                                                token: { try secrets.secret(plugin: "sentry", name: "authToken") })
            }
            Doing.step("reading the log")
            let newAudit = try await store.recentAudit(limit: 100)
            if newAudit.first?.id != audit.first?.id || newAudit.count != audit.count || newAudit.last?.id != audit.last?.id { audit = newAudit }
            if let liveStore {
                let backupsDir = backupsDirectory
                let fetchedBackup = await Task.detached(priority: .utility) { SystemStatus.latestBackup(in: backupsDir) }.value
                let waits = try await liveStore.alertWaits()
                if waits != alertWaits { alertWaits = waits }
                let s = SystemStatus.make(audit: try await liveStore.recentAudit(limit: 400),
                                          addOns: addOns, backups: backupsDirectory, lastBackup: .some(fetchedBackup), waits: waits)
                if String(describing: s) != String(describing: status) { status = s }
            }
            updateTruth()
            // After the status above, so state.json never says one refresh less than the window.
            AgentBridge.shared.publishState()
            MacNotifier.shared.consider(events: events, model: self)
            if !isDemo, !TestProfile.runningUnitTests {
                Task { await PayoutBook.shared.autoFillIfDue() }
                Task { await ReviewDrafter.draftPendingReviews(model: self) }
                Task { await ShieldPrep.prepareIfNeeded(model: self) }
            }
            // Settings → Publish → "Publish again after each refresh". Quiet on failure; the tab shows the last time.
            if UserDefaults.standard.bool(forKey: PortalPublisher.autoKey), !isDemo, !TestProfile.runningUnitTests {
                if (try? PortalPublisher.publish(self)) != nil { PortalUpload.afterPublish(manual: false) }
            }
        } catch {
            errorText = "Couldn't refresh: \(plainError(error))"
            Self.logStartup("refresh failed: \(error)")
        }
    }

    /// Runs the configured fix once for each new problem event (a day at most), measuring free disk space
    /// before and after, and logs the result so the status pill lists it under "Healed automatically".
    private func healIfNeeded(_ events: [StoredEvent]) {
        let dayAgo = Millis(Date.now.timeIntervalSince1970 * 1000) - TodayBuilder.day
        for (kind, script) in configTrusted ? (config.healScripts ?? [:]) : [:] {
            guard let latest = events.filter({ $0.kind == kind && $0.occurredAt > dayAgo }).max(by: { $0.occurredAt < $1.occurredAt }),
                  healedEvent[kind] != latest.id, heals[kind] != .running else { continue }
            // Each warning is healed once, remembered across restarts.
            let remembered = "HMHealed.\(kind)"
            if Int64(UserDefaults.standard.integer(forKey: remembered)) == latest.id {
                healedEvent[kind] = latest.id
                continue
            }
            healedEvent[kind] = latest.id
            UserDefaults.standard.set(Int(latest.id), forKey: remembered)
            let path = (script as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else {
                heals[kind] = .failed("Fix script not found"); continue
            }
            guard Self.healScriptUnchanged(kind, script) else {
                heals[kind] = .failed("The fix script changed outside the app; allow it again in Settings"); continue
            }
            heals[kind] = .running
            let store = liveStore
            Task { [weak self] in
                let before = Self.freeGB()
                let ok = await Task.detached(priority: .utility) { () -> Bool in
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/bin/bash")
                    p.arguments = [path]
                    p.standardInput = FileHandle.nullDevice
                    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                    do { try p.run() } catch { return false }
                    return await Self.finished(p, within: 1800)
                }.value
                let after = Self.freeGB()
                let freed = max(0, after - before)
                let text = !ok ? "The fix didn't finish; it will try again"
                    : kind != "disk.low" ? "Ran your fix script"
                    : freed >= 0.5 ? "Freed \(freed.formatted(.number.precision(.fractionLength(0...1)))) GB · now \(Int(after)) GB free"
                    : "Space is fine now · \(Int(after)) GB free"
                self?.heals[kind] = ok ? .done(text) : .failed(text)
                try? await store?.appendAudit(actor: "app", action: "heal.\(kind)", subject: text)
            }
        }
    }

    /// Waits for a script, at most this long: one that hangs is stopped and counts as not finished.
    nonisolated static func finished(_ p: Process, within seconds: Double) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while p.isRunning, Date.now < end { try? await Task.sleep(for: .milliseconds(200)) }
        guard p.isRunning else { return p.terminationStatus == 0 }
        p.terminate()
        try? await Task.sleep(for: .seconds(2))
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        return false
    }

    nonisolated static func freeGB() -> Double {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000
    }

    private func noticeNewMoment(in events: [StoredEvent]) {
        let newest = TickerItems.recent(events).first
        defer { newestMoment = max(newestMoment ?? 0, newest?.occurredAt ?? 0) }
        guard let newest, let seen = newestMoment, newest.occurredAt > seen else { return }
        // Not looking (window hidden or another app in front): keep it and play it when you come back.
        // The menu bar "H" pulses either way; the window's animation is kept to replay.
        if !Self.windowInFront() { missedMoment = newest }
        showFlash(newest, replay: false)
    }

    /// A sale or renewal that arrived while Hmunmawi wasn't in front; played once when you bring it back (12 h at most).
    private var missedMoment: StoredEvent?
    private var replayObserver: NSObjectProtocol?
    func watchForReturn() {
        guard replayObserver == nil else { return }
        replayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.refreshReleaseIfDue(reason: "focus")
                guard let m = self.missedMoment else { return }
                self.missedMoment = nil
                guard PaymentMoment.shouldReplayMissed(event: m) else { return }
                try? await Task.sleep(for: .milliseconds(600))   // let the window come forward first
                self.showFlash(m, replay: true)
            }
        }
    }
    static func windowInFront() -> Bool {
        NSApp.isActive && NSApp.windows.contains { $0.isVisible && $0.isKeyWindow && $0.title.hasPrefix("Hmunmawi") }
    }

    /// Plays the on-screen moment for `event`. A replay uses that row's real data: no new entry, no notification, no stats change.
    func showFlash(_ newest: StoredEvent, replay: Bool = false) {
        flashReplays = replay
        flashToken += 1
        let token = flashToken
        flash = newest
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.flashToken == token { self?.flash = nil; self?.flashReplays = false }
        }
    }

    /// Newest payment in the current project that can play a moment (for "Replay last purchase animation").
    func lastReplayableMoment() -> StoredEvent? {
        PaymentMoment.lastReplayable(events, shown: { ProjectStore.shared.shows($0) })
    }

    /// Replays the moment for an existing row. Does not write the store, notify, or change counts.
    func replaySaleMoment(_ event: StoredEvent) {
        guard PaymentMoment.canPlay(event) else { return }
        WindowOpener.show(page: "today")
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            showFlash(event, replay: true)
        }
    }

    /// The "text me about refunds" rule starts off on a new install (no iMessage yet); the first time iMessage is
    /// connected it is switched on once. Your own later choice is never overridden.
    private func enableRefundTextIfIMessageReady(_ rows: [AddOnRow]) {
        let flag = "HMRefundTextAutoEnabled"
        guard !UserDefaults.standard.bool(forKey: flag),
              rows.contains(where: { $0.id == "imessage" && $0.approved && $0.missing.isEmpty }),
              let i = config.rules.firstIndex(where: { $0.id == "refund-alert" }) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        guard !config.rules[i].enabled else { return }
        config.rules[i].enabled = true
        try? config.save(to: configURL)
        Task { await engine?.setRules(config.rules) }
    }

    /// Connections whose saved key file couldn't be imported (macOS refused it, or it is gone), by add-on id.
    private(set) var secretsNeedingAttention: [String] = []
    private var secretRebindDone = false

    /// Imports keys from their saved files into the Keychain off the main thread. A slow or refused read only delays
    /// this task; after `Self.secretRebindPatience` the affected connections are flagged as needing attention, and when
    /// the pass ends the add-ons check in at once with what was imported.
    func startSecretRebind(reader: SecretReadPass = SecretReadPass(), patience: Duration = secretRebindPatience) {
        secretRebindDone = false
        let store = secrets, catalog = secretCatalog
        Task.detached(priority: .utility) { [weak self] in
            let report = SecretRebinder.rebindPass(store: store, catalog: catalog, pass: reader)
            await self?.finishSecretRebind(report)
        }
        Task { [weak self] in
            try? await Task.sleep(for: patience)
            guard let self, !self.secretRebindDone else { return }
            Self.logStartup("secret rebind still waiting (a permission prompt may be open); starting without it")
            try? await self.liveStore?.appendAudit(actor: "app", action: "secrets.read_slow", subject: "key files",
                                                   detail: .object(["note": .string("Reading saved key files is taking long, possibly because macOS is asking for permission. Connections that need them are marked until it finishes.")]))
            await self.refreshAddOns()
        }
    }

    static let secretRebindPatience: Duration = .seconds(20)

    private func finishSecretRebind(_ report: SecretRebindReport) async {
        secretRebindDone = true
        secretsNeedingAttention = report.addOnIDs
        if !report.needsAttention.isEmpty {
            let refused = !report.refusedPaths.isEmpty
            Self.logStartup("secret rebind: \(report.rebound) imported, \(report.needsAttention.count) need attention\(refused ? " (macOS refused \(report.refusedPaths.count) file(s))" : "")")
            try? await liveStore?.appendAudit(actor: "app", action: refused ? "secrets.read_denied" : "secrets.read_failed",
                                              subject: report.addOnIDs.joined(separator: ", "),
                                              detail: .object(["note": .string(refused
                                                ? "macOS didn't let Hmunmawi read a saved key file. Allow it under System Settings → Privacy & Security → Files & Folders (or Full Disk Access) → Hmunmawi, or choose the key again in Settings."
                                                : "A saved key file couldn't be read. Choose the key again in Settings.")]))
        }
        await refreshAddOns()
        if report.rebound > 0 {
            AISettings.shared.refreshKeyState()
            await engine?.pollEverything()
        }
        await refresh()
    }

    func refreshAddOns(_ pass: Int = 0) async {
        guard let host else { return }
        var rows: [AddOnRow] = []
        for plugin in await host.plugins {
            let id = plugin.manifest.id
            var saved = Set<String>()
            var missing: [String] = []
            for setting in plugin.manifest.settings {
                let isSecret = setting.type.hasPrefix("secret")
                let hasValue: Bool
                if isSecret {
                    // peekSecret never reads a key file: this runs on the main thread, where a protected folder's prompt would freeze the app.
                    if let s = try? secrets.peekSecret(plugin: id, name: setting.key), !s.isEmpty {
                        hasValue = true
                    } else {
                        hasValue = secrets.secretItemExists(plugin: id, name: setting.key)
                    }
                } else {
                    hasValue = config.plugins[id]?[setting.key]?.isEmpty == false
                }
                if isSecret && hasValue { saved.insert(setting.key) }
                if setting.required == true && !hasValue { missing.append(setting.label) }
            }
            rows.append(AddOnRow(plugin: plugin, approved: (try? await host.isApproved(id)) ?? false,
                                 savedSecrets: saved, missing: missing))
        }
        // Connections you approved before whose code changed (e.g. after an update) and need your OK again.
        let ever = (try? await liveStore?.everApprovedPlugins()) ?? []
        // Ones you chose to keep off ("Keep off") don't ask again; Allow still works any time.
        let keptOff = Self.keptOff
        // Connections that ship inside the app carry on after an app update when their settings are still complete.
        // An add-on you added never does: changed, it waits for your OK (banner and Settings → Connections).
        var rebound = false
        if pass < 3 {
            for r in rows where !r.approved && r.missing.isEmpty && !keptOff.contains(r.id) {
                if await host.keepBundledApproval(r.id) { rebound = true }
            }
        }
        if rebound {
            await refreshAddOns(pass + 1)
            return
        }
        addOns = rows
        if !snapshotCache.isEmpty { snapshotCache = visibleSnapshots(snapshotCache) }
        // First time this version sees an approved connection: remember what it may do now, for later comparison.
        // (A record from before key limits were kept is completed the same way.)
        for r in rows where r.approved && Self.approvedPermissions(r.id)?.secretHosts == nil { Self.recordApproved(r.id, ApprovedPermissions(r.manifest)) }
        changedAddOns = rows.filter { !$0.approved && ever.contains($0.id) && !keptOff.contains($0.id) }.map(\.manifest.name).sorted()
        let wasDemo = isDemo
        isDemo = !Fixtures.noHub && !rows.contains { $0.approved && $0.missing.isEmpty }
        LastSeen.demo = isDemo
        enableRefundTextIfIMessageReady(rows)
        if wasDemo != isDemo { await refresh() }
        updateTruth()
        if !vercelAutoConfigured, rows.contains(where: { $0.id == "vercel" && $0.approved && !$0.missing.isEmpty }) {
            Task { await autoConfigureVercelIfNeeded() }
        }
    }

    func secretForAutoFill(plugin: String, name: String) -> String? {
        try? secrets.peekSecret(plugin: plugin, name: name)
    }

    /// Automatically fills missing Vercel configuration (project IDs, team ID, site names, GitHub repos, and CLI/Keychain
    /// tokens) when Vercel is already approved and missing required fields, so the user doesn't have to fill them by hand.
    func autoConfigureVercelIfNeeded() async {
        guard TestProfile.name == nil, !Fixtures.noHub, !vercelAutoConfigured, !DisconnectedConnections.contains("vercel"),
              let row = addOns.first(where: { $0.id == "vercel" }),
              row.approved, !row.missing.isEmpty else { return }
        vercelAutoConfigured = true

        let existing = config.plugins["vercel"] ?? [:]
        let peekedToken = try? secrets.peekSecret(plugin: "vercel", name: "apiToken")
        let hasSavedGH = row.savedSecrets.contains("githubToken")
        let members = ProjectStore.shared.projects.flatMap(\.members)

        let res = await VercelDetector.autoDetect(
            currentValues: existing,
            apiToken: peekedToken,
            hasSavedGitHubToken: hasSavedGH,
            knownMembers: members
        )

        var toSave = res.values
        if let tok = res.foundAPIToken, !row.savedSecrets.contains("apiToken") {
            toSave["apiToken"] = tok
            if let ref = res.apiTokenSource { recordSecretSource(plugin: "vercel", name: "apiToken", ref: ref) }
        }
        if let gh = res.foundGitHubToken, !hasSavedGH {
            toSave["githubToken"] = gh
            if let ref = res.githubTokenSource { recordSecretSource(plugin: "vercel", name: "githubToken", ref: ref) }
        }

        let hasProject = !(toSave["project"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasProject || res.foundAPIToken != nil || res.foundGitHubToken != nil else { return }
        await save(toSave, for: row)
    }

    /// Settings > General > Alerts: quiet hours (alerts wait; urgent rules still go out).
    var quietHours: QuietHours { config.quietHours ?? .standard }
    func setQuietHours(_ q: QuietHours) {
        config.quietHours = q
        try? config.save(to: configURL)
        Task { await liveStore?.setQuietHours(q) }
    }

    /// Settings > General > Connections run in a sandbox (applies from each one's next start).
    var sandboxAddOns: Bool { configTrusted ? (config.sandboxAddOns ?? true) : true }
    func setSandboxAddOns(_ on: Bool) {
        config.sandboxAddOns = on
        // Heal scripts that appeared outside the app are dropped, never signed along with this switch.
        if !configTrusted { config.healScripts = nil }
        try? config.save(to: configURL)
        // Set here, so it's yours: signed (heal scripts as they are now come along with it).
        if let trust = Self.trustKey(secrets) {
            UserDefaults.standard.set(Self.configSignature(config, trust), forKey: "HMConfigTrustSig")
            configTrusted = true
        }
        Task { [host] in await host?.setSandbox(on) }
    }

    /// Fix scripts (config.json "healScripts") that were added outside the app and wait for your OK before they run.
    /// Bumped when a fix script is pinned, so Settings redraws (the pins live in preferences, which SwiftUI doesn't watch).
    private(set) var healPins = 0
    var healScriptsWaiting: [String: String] {
        _ = healPins
        let all = config.healScripts ?? [:]
        return configTrusted ? all.filter { !Self.healScriptUnchanged($0.key, $0.value) } : all
    }
    /// The script's contents as of your OK (SHA-256): a script rewritten later waits for a new OK instead of running.
    nonisolated static func healHash(_ path: String) -> String? {
        guard let d = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath) else { return nil }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }
    static func pinHealScript(_ kind: String, _ path: String?) {
        UserDefaults.standard.set(path.flatMap(healHash), forKey: "HMHealHash.\(kind)")
    }
    static func healScriptUnchanged(_ kind: String, _ path: String) -> Bool {
        guard let want = UserDefaults.standard.string(forKey: "HMHealHash.\(kind)") else { return false }
        return healHash(path) == want
    }
    /// Settings > General > "Allow": signs the fix scripts as they are now, so self-healing runs them.
    func allowHealScripts() {
        guard let trust = Self.trustKey(secrets) else { return }
        UserDefaults.standard.set(Self.configSignature(config, trust), forKey: "HMConfigTrustSig")
        configTrusted = true
        for (k, v) in config.healScripts ?? [:] { Self.pinHealScript(k, v) }
        healPins += 1
        Task { [liveStore] in try? await liveStore?.appendAudit(actor: "owner", action: "trust.heal_allowed", subject: (config.healScripts ?? [:]).keys.sorted().joined(separator: ", ")) }
    }

    /// Fix scripts that run (signed by you), by problem kind.
    var healScriptsActive: [String: String] { configTrusted ? (config.healScripts ?? [:]) : [:] }
    /// Settings > General > Self-healing: add (path) or remove (nil) the fix for one kind of problem. Set here, so it's
    /// yours and signed at once; scripts that appeared outside the app are dropped, never signed along with it.
    func setHealScript(_ kind: String, _ path: String?) {
        var scripts = configTrusted ? (config.healScripts ?? [:]) : [:]
        scripts[kind] = path.map { ($0 as NSString).abbreviatingWithTildeInPath }
        config.healScripts = scripts.isEmpty ? nil : scripts
        try? config.save(to: configURL)
        if let trust = Self.trustKey(secrets) {
            UserDefaults.standard.set(Self.configSignature(config, trust), forKey: "HMConfigTrustSig")
            configTrusted = true
        }
        UserDefaults.standard.removeObject(forKey: "HMHealed.\(kind)")
        Self.pinHealScript(kind, path)
        healPins += 1
        Task { [liveStore] in try? await liveStore?.appendAudit(actor: "owner", action: path == nil ? "trust.heal_removed" : "trust.heal_set", subject: kind) }
    }

    /// Settings > General > Show money in. nil goes back to the Mac's currency.
    func setDisplayCurrency(_ code: String?) {
        config.displayCurrency = code
        try? config.save(to: configURL)
        Money.shared.setTarget(code)
    }

    /// Every new purchase recorded since Hmunmawi started keeping score (for milestone moments). Read at most
    /// every 30 minutes; the database read is cheap but there's no reason to repeat it on every refresh.
    func lifetimePurchases() async -> Int? {
        // The cache belongs to one database (switching between demo and live must not show the other's count).
        if let (at, n, s) = purchaseCountCache, s == currentStore.map(ObjectIdentifier.init),
           Date.now.timeIntervalSince(at) < 1800 { return n }
        // Counted by the database on an index (it used to load every event ever recorded to count one kind).
        guard let store = currentStore, let n = try? await store.countEvents(kind: "revenue.purchase") else { return nil }
        purchaseCountCache = (.now, n, ObjectIdentifier(store))
        return n
    }
    @ObservationIgnored private var purchaseCountCache: (Date, Int, ObjectIdentifier?)?

    /// Past purchases, newest first, read on demand from the local database (up to a year back).
    func purchaseHistory(limit: Int) async -> [StoredEvent] {
        guard let store = currentStore else { return [] }
        let since = Millis(Date.now.timeIntervalSince1970 * 1000) - 365 * TodayBuilder.day
        // Page by page, newest first, until `limit` pass the project filter (it used to load a whole year of
        // every kind). Same kinds, same filter, same order.
        var out: [StoredEvent] = [], cursor: (occurredAt: Millis, id: Int64)? = nil
        while out.count < limit {
            guard let page = try? await store.recentEvents(kinds: TickerItems.kinds, since: since, before: cursor, limit: 200),
                  let last = page.last else { break }
            out += page.filter { ProjectStore.shared.shows($0.app) }.prefix(limit - out.count)
            if page.count < 200 { break }
            cursor = (last.occurredAt, last.id)
        }
        return out
    }

    /// The story engine speaks through events, so rules can act on it: each top win and worry once a day,
    /// and one morning digest after 8 am. The store's dedupe keys keep each to once.
    /// A fall in an app's star rating over about a week becomes a `rating.drop` event (rules can alert on it) and a worry
    /// on Today. One per app and week for the same fall. Off in Settings → General → Alerts.
    private func checkRatingDrops() async {
        let d = UserDefaults.standard
        guard !isDemo, let liveStore, (d.object(forKey: "HMRatingDropOn") as? Bool) ?? true else { return }
        let threshold = max(0.1, d.double(forKey: "HMRatingDropBy") > 0 ? d.double(forKey: "HMRatingDropBy") : 0.2)
        let since = Millis(Date.now.addingTimeInterval(-21 * 86_400).timeIntervalSince1970 * 1000)
        // Each source on its own: a feed's series and Hmunmawi's own reading of the public listing count ratings over different
        // sets of storefronts, so mixing them in one comparison could show a fall that never happened.
        let feedRows = (try? await liveStore.events(kind: "app.snapshot", since: since)) ?? []
        let ownRows = (try? await liveStore.events(kind: "rating.snapshot", since: since)) ?? []
        let sources = [feedRows, ownRows]
        let week = Calendar(identifier: .iso8601).dateComponents([.yearForWeekOfYear, .weekOfYear], from: .now)
        let weekKey = "\(week.yearForWeekOfYear ?? 0)w\(week.weekOfYear ?? 0)"
        let now = Millis(Date.now.timeIntervalSince1970 * 1000)
        for rows in sources { for (app, snaps) in Dictionary(grouping: rows, by: { $0.app ?? "" }) where !app.isEmpty && ProjectStore.shared.shows(app) {
            guard let f = RatingDrop.detect(app: ComingSoon.shortName(app), snapshots: snaps, threshold: threshold) else { continue }
            let key = "\(app)-\(f.from)-\(f.to)-\(weekKey)"
            let drop = Event(source: "app", kind: "rating.drop", app: app,
                             payload: .object(["title": .string(f.title), "from": .number(f.from), "to": .number(f.to), "days": .number(Double(f.days)),
                                               "new_ratings": .number(Double(f.newRatings))]),
                             occurredAt: now, dedupeKey: "ratingdrop-\(key)")
            _ = try? await liveStore.ingest(drop, rules: await rules(for: drop))
            let worry = Event(source: "story", kind: "story.worry", app: app,
                              payload: .object(["title": .string(f.title), "evidence": .string("Average rating \(String(format: "%.1f", f.to)), was \(String(format: "%.1f", f.from))"),
                                                "family": .string("rating drop"), "detector": .string("rating-drop")]),
                              occurredAt: now, dedupeKey: "story-ratingdrop-\(key)")
            _ = try? await liveStore.ingest(worry, rules: await rules(for: worry))
        } }
    }

    /// Readings that connections work out themselves (no response headers) arrive as `quota.snapshot` events and go into
    /// the ledger, so they show beside the others and use the same 80% warning. The newest one counts; one older than
    /// 2 hours or past its reset is dropped (a stale number would look like a fresh one).
    func syncPluginQuotas(now: Date = .now) {
        guard let e = snapshots("quota.snapshot").max(by: { $0.occurredAt < $1.occurredAt }),
              e.payload[path: "service"]?.string == "cloudflare-workers" else { return }
        let read = Date(timeIntervalSince1970: (e.payload[path: "read_ms"]?.number ?? Double(e.occurredAt)) / 1000)
        guard now.timeIntervalSince(read) < 7200 else { return }
        if let note = e.payload[path: "problem"]?.string {
            QuotaLedger.shared.set(host: QuotaReading.cloudflareWorkersHost, used: nil, limit: nil, window: nil, resetsAt: nil, note: String(note.prefix(200)), seen: read)
            return
        }
        guard let used = e.payload[path: "used"]?.number, let limit = e.payload[path: "limit"]?.number, limit > 0, used >= 0 else { return }
        let resets = e.payload[path: "resets_ms"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) }
        if let resets, resets < now { return }
        QuotaLedger.shared.set(host: QuotaReading.cloudflareWorkersHost, used: Int(used), limit: Int(limit), window: "day", resetsAt: resets, note: nil, seen: read)
    }

    /// A service whose own request limit is nearly used up becomes a `quota.high` event (once per service per hour) and a
    /// worry on Today. The warning level is in Settings → General → Alerts (default 80%).
    private func checkQuotas() async {
        let d = UserDefaults.standard
        guard !isDemo, let liveStore else { return }
        let warn = Double(d.object(forKey: "HMQuotaWarnAt") as? Int ?? 80)
        let hour = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false)).prefix(13)
        let now = Millis(Date.now.timeIntervalSince1970 * 1000)
        for q in QuotaLedger.shared.readings() {
            guard let used = q.usedPercent, used >= warn, Date.now.timeIntervalSince(q.seen) < 7200 else { continue }
            let title = "\(q.service): \(Int(used.rounded()))% of the request limit used (\(q.detail()))"
            let event = Event(source: "app", kind: "quota.high", app: nil,
                              payload: .object(["title": .string(title), "service": .string(q.service), "used_percent": .number(used)]),
                              occurredAt: now, dedupeKey: "quota-\(q.host)-\(hour)")
            _ = try? await liveStore.ingest(event, rules: await rules(for: event))
            let worry = Event(source: "story", kind: "story.worry", app: nil,
                              payload: .object(["title": .string(title), "evidence": .string("Reported by the service itself"), "family": .string("request limit"), "detector": .string("quota")]),
                              occurredAt: now, dedupeKey: "story-quota-\(q.host)-\(hour)")
            _ = try? await liveStore.ingest(worry, rules: await rules(for: worry))
        }
    }

    private func postStoryEvents() async {
        guard !isDemo, let liveStore else { return }
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())   // your day, not UTC's
        let now = Millis(Date.now.timeIntervalSince1970 * 1000)
        for lane in [Finding.Lane.win, .worry] {
            for f in findings.filter({ $0.lane == lane }).prefix(3) {
                let event = Event(source: "story", kind: lane == .win ? "story.win" : "story.worry", app: f.app,
                                  payload: .object(["title": .string(f.title), "evidence": .string(f.evidence),
                                                    "family": .string(f.family ?? ""), "detector": .string(f.detector.rawValue)]),
                                  occurredAt: now, dedupeKey: "story-\(f.id)-\(day)")
                _ = try? await liveStore.ingest(event, rules: await rules(for: event))
            }
        }
        // Problems the data declares itself (urgent and important) are worries too, e.g. "rating-below-floor".
        for item in AttentionItem.all(self).filter({ $0.severityRank <= 1 }) {
            let event = Event(source: "story", kind: "story.worry", app: item.app.isEmpty ? nil : item.app,
                              payload: .object(["title": .string("\(item.app): \(item.outcome ?? item.title)"),
                                                "evidence": .string(item.feedFigure ?? item.severityText),
                                                "family": .string(item.id + " " + item.title.lowercased()), "detector": .string("declared")]),
                              occurredAt: now, dedupeKey: "story-declared-\(item.id)-\(day)")
            _ = try? await liveStore.ingest(event, rules: await rules(for: event))
        }
    }

    /// The morning story: once a day after 8 am, checked on every refresh (it used to run only when new data came
    /// in, so a quiet morning had none). Only once insights have been worked out, so it never goes out empty.
    private func postMorningStory(now: Date = .now) async {
        guard !isDemo, insightsReady, let liveStore, Calendar.current.component(.hour, from: now) >= 8 else { return }
        let day = now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        guard UserDefaults.standard.string(forKey: "HMMorningStorySent") != day else { return }
        guard Routines.builtInOn(.morningStory) else { return }   // switched off in Your routines
        let win = findings.first { $0.lane == .win }?.title
        let worry = findings.first { $0.lane == .worry }?.title
        let next = AttentionItem.all(self).first { $0.action != nil }?.action
        guard !morningBusy else { return }
        morningBusy = true; defer { morningBusy = false }
        // Optional (Your routines → Morning story): one line from your AI, a summary only you see.
        let aiLine = await Routines.shared.morningLine()
        let text = ["Today's story", win.map { "Win: \($0)" }, worry.map { "Worry: \($0)" }, next.map { "Next: \($0)" }, aiLine]
            .compactMap { $0 }.joined(separator: "\n")
        let event = Event(source: "story", kind: "story.digest", payload: .object(["text": .string(text)]),
                          occurredAt: Millis(now.timeIntervalSince1970 * 1000), dedupeKey: "story-digest-\(day)")
        if (try? await liveStore.ingest(event, rules: await rules(for: event))) != nil { UserDefaults.standard.set(day, forKey: "HMMorningStorySent") }
    }

    /// The signing key for trust settings, kept in the Keychain only (made at launch, see `startTrust`).
    /// nil when the Keychain doesn't answer: no approval is trusted that session (add-ons stay off until it answers), agents get nothing.
    nonisolated static func trustKey(_ secrets: KeychainSecretStore) -> SymmetricKey? { TrustKeeper.key(secrets) }

    // MARK: Weekly digest

    /// The daily subscription (MRR) rows of the 60-day window, with every field the MRR notes read.
    func mrrRows() -> [StoredEvent] { insightWindow.rows.filter { $0.kind == "subscription.mrr" } }

    /// How many people pay right now, for the picked project or one app: Apple's newest report plus the live changes since
    /// (`PayingNow`). nil before the first report. Every "now" on screen comes from here; charts, the weekly digest, share
    /// cards and exports keep Apple's figure and name its day.
    func payingNow(app: String? = nil) -> PayingNow? {
        guard let mrr else { return nil }
        let key = app.map(ComingSoon.shortName) ?? ""
        let signature = "\(ProjectStore.shared.selectedID ?? "all")|\(events.count)|\(events.first?.id ?? 0)|\(mrr.total.latest?.day ?? "")|\(eventsSignature)"
        if payingMemo.signature != signature { payingMemo = (signature, [:]) }
        if let known = payingMemo.values[key] { return known }
        let entry = app == nil ? mrr.total : mrr.apps[app!] ?? mrr.apps.first { ComingSoon.shortName($0.key) == key }?.value
        guard let latest = entry?.latest else { return nil }
        let own = app == nil ? events : events.filter { ComingSoon.shortName($0.app ?? "") == key }
        let value = PayingNow.make(reported: latest.active, reportDay: latest.day, events: own, now: .now)
        payingMemo.values[key] = value
        return value
    }
    /// Several cards ask on every redraw; worked out again only when an event or a report came in.
    @ObservationIgnored private var payingMemo: (signature: String, values: [String: PayingNow]) = ("", [:])

    /// Apple's daily proceeds rows, one per app and day, from the 60-day window (the 9-day `events` list can't hold the 14
    /// report days the Money card adds up).
    func revenueDailyRows() -> [StoredEvent] { Self.oneSourcePerDay(insightWindow.rows.filter { $0.kind == "revenue.daily" }) }

    /// When the weekly digest goes out (Settings > General): weekday 1 = Sunday … 7 = Saturday, and the hour.
    static var digestWeekday: Int { (UserDefaults.standard.object(forKey: "HMDigestWeekday") as? Int) ?? 2 }
    static var digestHour: Int { (UserDefaults.standard.object(forKey: "HMDigestHour") as? Int) ?? 9 }

    /// The week's numbers in a few lines (under 900 characters, for iMessage). All projects; nil before any data.
    /// The week's numbers (digest and shareable card). `apps`: nil = all apps; else only these app names.
    func weeklyStats(weeksBack: Int = 0, apps: ((String?) -> Bool)? = nil) -> WeeklyStats? {
        let keep = apps ?? { _ in true }
        let daily = Self.oneSourcePerDay(insightWindow.rows.filter { $0.kind == "revenue.daily" && keep($0.app) })
        let mrr = MRRSummary(insightWindow.rows.filter { $0.kind == "subscription.mrr" && keep($0.app) })?.total.points ?? []
        return WeeklyStats.make(daily: daily, mrr: mrr, weeksBack: weeksBack)
    }

    func weeklyDigestText(now: Date = .now, allFindings: [Finding]) -> String? {
        let m = Money.shared
        func money(_ usd: Double) -> String {
            let local = m.convert(usd, from: "USD").map { m.format($0, from: m.target, decimals: 0) } ?? Money.text(usd, "USD", decimals: 0)
            return local + (m.target == "USD" ? "" : " (" + Money.text(usd, "USD", decimals: 0) + ")")
        }
        func change(_ a: Double, _ b: Double) -> String {
            guard b > 0 else { return "" }
            let p = Int(((a - b) / b * 100).rounded())
            return p == 0 ? ", same as the week before" : ", \(p > 0 ? "up" : "down") \(abs(p))% on the week before"
        }
        // The same numbers as the shareable card (WeeklyStats): Apple's last 7 reported days vs the 7 before, all apps.
        guard let w = weeklyStats() else { return nil }
        let span = [w.days.first, w.days.last].compactMap { $0 }.compactMap { try? Date($0 + "T12:00:00Z", strategy: .iso8601) }
            .map { $0.formatted(.dateTime.day().month(.abbreviated)) }.joined(separator: "–")
        var lines = ["Your week (\(span))"]
        lines.append("Earned \(money(w.earnedUSD))\(change(w.earnedUSD, w.earnedBeforeUSD))")
        if let sales = w.salesUSD { lines.append("Sales \(money(sales)) billed by customers\(w.salesBeforeUSD.map { change(sales, $0) } ?? "")") }
        if w.partial {
            let left = w.notConverted.sorted { $0.key < $1.key }.map { Money.text($0.value, $0.key, decimals: 0) }.joined(separator: ", ")
            lines.append("Partial: " + (left.isEmpty ? "some days were not fully read." : "\(left) paid in currencies with no exchange rate is not counted."))
        }
        if let mrr = w.mrrUSD {
            let d = w.mrrWeekAgoUSD.map { mrr - $0 }
            lines.append("MRR \(money(mrr)) a month, \(w.paying ?? 0) paying\(w.payingDay.flatMap(MoneyWindow.asOfText).map { " \($0)" } ?? "")" + (d.map { abs($0) < 0.5 ? ", steady" : ", \($0 > 0 ? "+" : "−")\(Money.text(abs($0), "USD", decimals: 0)) in 7 days" } ?? ""))
        }
        lines.append("Downloads \(Int(safe: w.downloads))\(change(w.downloads, w.downloadsBefore))")
        if let w = allFindings.first(where: { $0.lane == .win }) { lines.append("Win: " + String(w.title.prefix(140))) }
        if let w = allFindings.first(where: { $0.lane == .worry }) { lines.append("Worry: " + String(w.title.prefix(140))) }
        if !waiting.isEmpty { lines.append("\(waiting.count) action\(waiting.count == 1 ? "" : "s") wait for your OK") }
        return String(lines.joined(separator: "\n").prefix(900))
    }

    /// Once a week at the chosen time: the digest goes through the rules (the "weekly digest" rule texts it). If the
    /// app wasn't running then, it goes out later that day or the next, until 24 hours have passed; then that week
    /// is skipped rather than sent days late. The store's key keeps it to once a week.
    func postWeeklyDigest(now: Date = .now) async {
        guard !isDemo, let liveStore else { return }
        guard let slot = WeeklySchedule.dueSlot(now: now, weekday: Self.digestWeekday, hour: Self.digestHour) else { return }
        let key = slot.localDay
        // Stored before 4 Nov 2026 as the UTC day: either form means this week's digest went out.
        let sentKey = UserDefaults.standard.string(forKey: "HMWeeklyDigestSent")
        guard insightsReady, sentKey != key, sentKey != slot.formatted(.iso8601.year().month().day()) else { return }
        guard Routines.builtInOn(.weeklyDigest) else { return }   // switched off in Your routines
        // Insights across every app (once a week, off the main thread).
        let rows = Self.oneSourcePerDay(insightWindow.rows)
        let all = await Task.detached(priority: .utility) { InsightEngine.run(MetricExtractor.extract(rows)) }.value
        guard let plain = weeklyDigestText(now: now, allFindings: all) else { return }
        let text: String
        if AISettings.shared.polishWeeklyDigest, let polished = await WeeklyStory.polishDigest(facts: WeeklyStory.facts(self)) {
            text = polished
        } else {
            text = plain
        }
        lastDigestText = text
        let event = Event(source: "story", kind: "story.weekly", payload: .object(["text": .string(text)]),
                          occurredAt: Millis(now.timeIntervalSince1970 * 1000), dedupeKey: "story-weekly-\(key)")
        if (try? await liveStore.ingest(event, rules: await rules(for: event))) != nil { UserDefaults.standard.set(key, forKey: "HMWeeklyDigestSent") }
    }

    /// Saves the rules and hands them to the running engine at once.
    func setRules(_ rules: [Rule]) async {
        config.rules = rules
        try? config.save(to: configURL)
        await engine?.setRules(rules)
        await refresh()
    }

    func value(_ key: String, for id: String) -> String { config.plugins[id]?[key] ?? "" }

    func recordSecretSource(plugin: String, name: String, ref: SecretSourceRef) {
        secretCatalog.record(plugin: plugin, name: name, ref: ref)
    }

    /// Add-ons you decided not to re-approve after their code changed: off, and no longer in the banner.
    static var keptOff: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "HMKeptOffAddOns") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "HMKeptOffAddOns") }
    }
    static func approvedPermissions(_ id: String) -> ApprovedPermissions? {
        UserDefaults.standard.data(forKey: "HMApprovedPerms-\(id)").flatMap { try? JSONDecoder().decode(ApprovedPermissions.self, from: $0) }
    }
    static func recordApproved(_ id: String, _ p: ApprovedPermissions) {
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: "HMApprovedPerms-\(id)") }
    }

    func keepOff(_ id: String) async { Self.keptOff.insert(id); await refreshAddOns() }

    func allow(_ id: String) async {
        Self.keptOff.remove(id)
        guard let host else { return }
        // Remember what is being allowed, so a later change can be described ("now also reports ...").
        if let m = addOns.first(where: { $0.id == id })?.manifest { Self.recordApproved(id, ApprovedPermissions(m)) }
        do { try await host.approve(id, by: "you") } catch { errorText = "Couldn't approve it: \(plainError(error))" }
        await refreshAddOns()
        await checkNowIfReady(id)
    }

    /// Returns waiting `set-key` jobs superseded when the given fields are saved for `connection`.
    static func supersededSetKeyJobs(waiting: [WaitingAction], connection: String, savedFields: Set<String>) -> [Job] {
        guard !savedFields.isEmpty else { return [] }
        return waiting.compactMap { action in
            let p = action.job.payload
            guard action.job.kind == "agent.request",
                  p[path: "command"]?.string == "set-key",
                  p[path: "args.connection"]?.string == connection,
                  let field = p[path: "args.field"]?.string,
                  savedFields.contains(field) else { return nil }
            return action.job
        }
    }

    /// Plain values go to config.json; secrets go to the Keychain. Empty secret fields keep the saved value.
    func save(_ values: [String: String], for row: AddOnRow) async {
        guard let host else { return }
        var savedNonEmpty: Set<String> = []
        do {
            var plain = config.plugins[row.id] ?? [:]
            // Only the fields given change: saving one field (an agent's set-key) must not blank the others.
            for setting in row.manifest.settings where values[setting.key] != nil {
                let value = (values[setting.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if setting.type.hasPrefix("secret") {
                    if !value.isEmpty {
                        try secrets.replaceSecret(value, plugin: row.id, name: setting.key)
                        SecretSourceDefaults.rememberTypedKey(value, plugin: row.id, name: setting.key, catalog: secretCatalog)
                        savedNonEmpty.insert(setting.key)
                    }
                } else {
                    plain[setting.key] = value
                    if !value.isEmpty { savedNonEmpty.insert(setting.key) }
                }
            }
            config.plugins[row.id] = plain
            if !savedNonEmpty.isEmpty { DisconnectedConnections.clear(row.id) }   // you saved something again: connected
            try config.save(to: configURL)
            await host.setSettings(config.settingsJSON(for: row.id), for: row.id)
            await host.restart(row.id)
            try await liveStore?.appendAudit(actor: "you", action: "plugin.settings_saved", subject: "plugin:\(row.id)")
            for stale in Self.supersededSetKeyJobs(waiting: waiting, connection: row.id, savedFields: savedNonEmpty) {
                await skip(stale)
            }
        } catch {
            errorText = "Couldn't save: \(plainError(error))"
        }
        await refreshAddOns()
        Task { await checkNowIfReady(row.id) }
    }

    /// Local sources the app reads itself: the X file a bot or Mac job writes (every 20 s, only when it
    /// changed) and Apple's notification history (every 5 minutes). Live purchases from a worker collect
    /// on their own timer.
    func localFeeds(_ tick: Int) async {
        var events: [Event] = []
        // X numbers come from the X connection, which reads the same file (free); here only the plan line is read.
        await XFileFeed.shared.readPlan()
        if tick % 15 == 0 { Task { await XSafariReader.shared.readIfDue() } }   // your own X page through Safari, every 6 h when on
        if tick % 15 == 0 {
            // Real ntfy sends by the App Store alerts relay count as checks of the ntfy row (read-only).
            if let liveStore, addOns.contains(where: { $0.id == "ntfy" && $0.approved }) { await NtfyRelayWatch.check(store: liveStore) }
            OfferCodes.shared.merge(self)                       // App Store Connect facts (custom codes, expiry)
            events += OfferCodes.shared.statusEvents(self)      // deduped per day
                await ExpiryWatch.shared.checkWeb()
            events += ExpiryWatch.shared.statusEvents(self)
                await UsageWatch.shared.refresh()
            events += UsageWatch.shared.statusEvents()
            if !isDemo {
                Task {
                    await Outreach.refreshHighlights(model: self)
                    if tick == 0, let liveStore {
                        let since = Millis(Date.now.addingTimeInterval(-60 * 86_400).timeIntervalSince1970 * 1000)
                        let recentMail = Outreach.mail((try? await liveStore.events(kind: "mail.seen", since: since)) ?? [])
                        Outreach.purgeSelfAuthoredThreads(items: Outreach.items(), mail: recentMail)
                    }
                    _ = await ReleaseSubscribers.shared.checkNewReleases(model: self)
                }
            }
            }
        if tick % 15 == 0, UserDefaults.standard.string(forKey: "HMLiveMode") == "history" { events += await AppleHistory.shared.check() }
        await ingestLocal(events)
    }

    /// The rules an event of the app's own feeds goes through: the engine's, so the quiet stretch after a restore
    /// (events from before the backup alert no more) applies to these too, not only to add-ons' events.
    /// The rules that apply to an event (for routines, which raise events like everything else).
    func rulesFor(_ e: Event) async -> [Rule] { await rules(for: e) }

    private func rules(for e: Event) async -> [Rule] {
        if let engine { return await engine.rulesFor(e) }
        return config.rules
    }

    func ingestLocal(_ events: [Event]) async {
        guard let liveStore, !events.isEmpty else { return }
        for e in events { _ = try? await liveStore.ingest(e, rules: await rules(for: e)) }
        if events.contains(where: { $0.kind == "asc.webhook" }) {
            await refreshReleaseIfDue(reason: "webhook", debounce: 15)
        }
    }

    func startLivePurchases() {
        LivePurchases.shared.onEvents = { [weak self] in await self?.ingestLocal($0) }
        LivePurchases.shared.onHealed = { [weak self] subject in
            try? await self?.liveStore?.appendAudit(actor: "app", action: "heal.asc.webhooks", subject: subject)
            await self?.refresh()
        }
        LivePurchases.shared.applyAscEvents = { [weak self] events in
            guard let self, let liveStore else { throw AscWebhookStream.StreamError.applyFailed }
            for e in events {
                _ = try await liveStore.ingest(e, rules: await self.rules(for: e))
            }
            if events.contains(where: { $0.kind == "asc.webhook" }) {
                await self.refreshReleaseIfDue(reason: "webhook", debounce: 15)
            }
        }
        // Names an App Store version id ("Pulse Diary 4.1.7") from the add-on's release snapshots, when it knows it.
        LivePurchases.shared.versionName = { [weak self] id in
            guard let self else { return nil }
            for s in self.snapshots("release.snapshot") where s.payload[path: "version_id"]?.string == id {
                return [s.app.map(ComingSoon.shortName), s.payload[path: "version"]?.string].compactMap { $0 }.joined(separator: " ")
            }
            return nil
        }
        Task { await LivePurchases.shared.upgradeHooksToEventRelayIfNeeded() }
        LivePurchases.shared.start()
    }

    /// Run now / Pause / Resume on a Mac job, written to the activity log.
    func recordJobAction(_ what: String, label: String) async {
        try? await liveStore?.appendAudit(actor: "you", action: "job.\(what.split(separator: ":").first ?? "action")", subject: label)
        await refresh()
    }

    /// Right after a connection is allowed or its keys are saved, it checks once, so the result shows in
    /// seconds instead of at its next scheduled check (which can be hours away).
    private var lastReleaseRefresh = Date.distantPast

    func setStageRuleEnabled(_ id: String, enabled: Bool) async {
        guard let i = config.rules.firstIndex(where: { $0.id == id }) else { return }
        config.rules[i].enabled = enabled
        try? config.save(to: configURL)
    }


    /// Re-reads the launch track (a slim App Store Connect check). Debounced so focus and a burst of webhooks don't stack.
    /// `preempt` is for an action you just took (tidy, submit): a check already running is stopped so the new state is read.
    func refreshReleaseIfDue(reason: String, debounce: TimeInterval = 45, preempt: Bool = false) async {
        guard Date.now.timeIntervalSince(lastReleaseRefresh) >= debounce else { return }
        guard let engine else { return }
        if !preempt, await engine.isPolling("appstoreconnect") { return }
        lastReleaseRefresh = Date.now
        await engine.poll("appstoreconnect", preempt: preempt)
        await refresh()
    }

    func checkNowIfReady(_ id: String) async {
        guard let row = addOns.first(where: { $0.id == id }), row.approved, row.missing.isEmpty,
              row.manifest.poll != nil, let engine else { return }
        await engine.poll(id, preempt: true)
        lastReleaseRefresh = Date.now
        await refresh()
    }

    /// Checks a connection now without sending anything: a messaging connection with its own check (ntfy) only
    /// sees whether its server answers; one without a check falls back to `test` (a real test alert).
    /// Menu bar → Check all (and ⇧⌘R): every connected source that reads data checks now concurrently (max 4 at once).
    func checkAll() async {
        guard let engine, checkProgress == nil else { return }
        let ready = addOns.filter { $0.approved && $0.missing.isEmpty && $0.manifest.poll != nil && !DisconnectedConnections.contains($0.id) }
        await pollRows(ready, engine: engine)
    }

    /// Toolbar Refresh (⌘R): refreshes the UI immediately, and polls any connected source not checked in the last 5 minutes.
    func refreshSmart() async {
        await refresh()
        guard let engine, !isDemo, checkProgress == nil else { return }
        let cutoff = Date.now.addingTimeInterval(-300)
        let lastSeenByName = Dictionary(uniqueKeysWithValues: status.connections.compactMap { c in c.lastSeen.map { (c.name, $0) } })
        let stale = addOns.filter { row in
            guard row.approved, row.missing.isEmpty, row.manifest.poll != nil, !DisconnectedConnections.contains(row.id) else { return false }
            guard let seen = lastSeenByName[row.manifest.name] else { return true }
            return seen < cutoff
        }
        guard !stale.isEmpty else { return }
        await pollRows(stale, engine: engine)
    }

    private func pollRows(_ rows: [AddOnRow], engine: Engine) async {
        guard !rows.isEmpty else { await refresh(); return }
        let total = rows.count
        var completed = 0
        checkProgress = CheckProgress(completed: 0, total: total, currentName: rows[0].manifest.name)
        defer { checkProgress = nil }

        await withTaskGroup(of: String.self) { group in
            var next = 0
            let limit = min(4, total)
            while next < limit {
                let row = rows[next]
                next += 1
                group.addTask {
                    await engine.poll(row.id, preempt: true)
                    return row.manifest.name
                }
            }
            for await finishedName in group {
                completed += 1
                let nextName = next < total ? rows[next].manifest.name : finishedName
                checkProgress = CheckProgress(completed: completed, total: total, currentName: nextName)
                if next < total {
                    let row = rows[next]
                    next += 1
                    group.addTask {
                        await engine.poll(row.id, preempt: true)
                        return row.manifest.name
                    }
                }
            }
        }
        await refresh()
    }

    func check(_ row: AddOnRow) async {
        guard let engine else { return }
        if row.manifest.poll != nil {
            await engine.poll(row.id, preempt: true)
            await refresh()
        } else {
            await test(row)
        }
    }

    /// Sends a test alert, or fetches now for add-ons that read data.
    func test(_ row: AddOnRow) async {
        guard let engine, let liveStore else { return }
        if row.manifest.actions.contains("notify") {
            _ = try? await liveStore.enqueue(kind: "notify", resource: row.id, priority: 1, maxAttempts: 1,
                                             payload: .object(["params": .object([
                                                 "title": .string("Hmunmawi"),
                                                 "message": .string("Test alert. If you can read this, it works.")])]))
            await engine.runNextJob()
        } else {
            await engine.poll(row.id, preempt: true)
        }
        await refresh()
    }

    private(set) var approving: Set<Int64> = []
    private(set) var skipping: Set<Int64> = []
    private(set) var jobErrors: [Int64: String] = [:]

    func isWaitingApproving(_ id: Int64) -> Bool { approving.contains(id) }
    func isWaitingSkipping(_ id: Int64) -> Bool { skipping.contains(id) }
    func isWaitingBusy(_ id: Int64) -> Bool { approving.contains(id) || skipping.contains(id) }

    private func setJobError(_ message: String, for id: Int64) {
        jobErrors[id] = message
        errorText = message
    }
    /// True when one of Hmunmawi's windows is actually visible on screen (not closed, minimised or fully covered).
    static func windowOnScreen() -> Bool {
        NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) && $0.canBecomeMain }
    }

    /// Health checks and the crash-free trend, as of the last refresh (see refreshOnce).
    var healthChecks: [HealthCheck.Check] = []
    var crashTrend: [(Date, Double)] = []
    /// "2026-11" -> app -> US dollars of proceeds from Apple's daily sales reports (see refresh).
    private(set) var dailyProceeds: [String: [String: Double]] = [:]
    /// Months ("2026-11") whose daily-report total is not complete yet, and how far back every daily report was read.
    private(set) var partialMonths: Set<String> = []
    private(set) var historyFrom: String?

    /// Approved connections that changed and wait for your OK again (shown as a banner, never a silent switch
    /// to sample data).
    var changedAddOns: [String] = []
    /// Less than 1 GB free on the disk holding Hmunmawi's data.
    var lowDisk = false

    /// A short note while the app does something slow at launch (e.g. "Upgrading database…").
    var busyNote: String?
    /// `sendAgain`: you saw that this email may already have gone out and chose to send it again.
    func approve(_ initialJob: Job, sendAgain: Bool = false) async {
        // One approval per item: a double click (or owner and agent at once) must not run it twice. Checked and
        // claimed before any await, so the main actor can't interleave two runs.
        guard !approving.contains(initialJob.id), !skipping.contains(initialJob.id) else { return }
        // A Short is decided on the Studio page, next to exactly what is uploaded; a card only opens it.
        if let short = Self.studioShort(initialJob) {
            guard StudioPrefs.isOn else { setJobError("Studio is off. Switch it on in Settings → Studio, or press Skip.", for: initialJob.id); return }
            StudioModel.shared.reveal(short); return
        }
        jobErrors.removeValue(forKey: initialJob.id)
        approving.insert(initialJob.id); defer { approving.remove(initialJob.id) }
        // Always read the latest waiting payload from the store (or refreshed waiting list) by ID so a SwiftUI closure
        // holding a pre-edit Job value never sends stale draft text.
        guard let currentStore, let job = try? await currentStore.job(initialJob.id), job.state == .waitingApproval else {
            // Handled elsewhere in the meantime (another window, an agent): never run from an old copy of the card.
            setJobError("This was already handled, so nothing was done.", for: initialJob.id)
            await refresh()
            return
        }
        if job.maySent, !sendAgain {
            setJobError("Open Log → Needs OK. \(Job.maySentNote)", for: job.id)
            return
        }
        // An agent's request you approved: the app runs it itself, then marks it done.
        if job.kind == "agent.request", case .object(let p) = job.payload {
            var args: [String: String] = [:]
            if case .object(let o)? = p["args"] { for (k, v) in o { if let t = v.string { args[k] = t } } }
            // The pending secret is kept under this request's own token, so another request for the same field
            // can't swap in a different value (older requests used "<connection>.<field>").
            let pendingName = p["pending"]?.string ?? "\(args["connection"] ?? "").\(args["field"] ?? "")"
            if p["command"]?.string == "set-key" {
                args["value"] = (try? secrets.secret(plugin: "agent-pending", name: pendingName)) ?? nil
                secrets.deleteSecret(plugin: "agent-pending", name: pendingName)
            }
            if p["command"]?.string == "outreach-send", await !startSend(job, again: sendAgain) { return }
            let answer = await AgentBridge.shared.handle(p["command"]?.string ?? "", args, agent: p["agent"]?.string ?? "an agent",
                                                         reason: "", approved: true)
            let ok = await settleAgentRequest(job, answer: answer)
            if ok, p["command"]?.string == "set-key", let conn = args["connection"], let fld = args["field"] {
                for stale in Self.supersededSetKeyJobs(waiting: waiting, connection: conn, savedFields: [fld]) {
                    await skip(stale)
                }
            }
            return
        }
        // Outbound outreach email approved by the owner: send via SMTP or Zoho Safari, then update outreach & offer code.
        if job.kind == "outreach.send", case .object(let p) = job.payload {
            let entryID = p["entry"]?.string ?? ""
            let subject = p["subject"]?.string ?? ""
            let body = p["body"]?.string ?? ""
            let inReplyTo = p["in_reply_to"]?.string
            let items = Outreach.items()
            let item = items.first(where: { $0.id == entryID })
            // Pin recipient strictly from stored outreach entry (never from reply bodies or payload tampering if entry exists).
            let recipient = item.flatMap(Outreach.pinnedRecipient(for:)) ?? (p["to"]?.string ?? "")
            guard let itemForCheck = item, Outreach.pinnedRecipient(for: itemForCheck) != nil else {
                setJobError("Outreach entry or stored contact email is missing; nothing was sent.", for: job.id)
                return
            }
            if let block = Outreach.sendBlock(for: itemForCheck, side: Outreach.side(), unreadable: Outreach.sideUnreadable,
                                              inReview: Outreach.inReview(itemForCheck, model: self)) {
                setJobError(block, for: job.id)
                return
            }
            guard await startSend(job, again: sendAgain) else { return }
            let sendRes = await MailSender.send(to: recipient, subject: subject, body: body, inReplyTo: inReplyTo)
            if !sendRes.ok {
                await sendFailed(job, sendRes)
                return
            }
            await finishSentMail(job, via: sendRes.via, note: sendRes.note)
            return
        }
        // Customer release update batch approved by the owner: send individually with per-recipient checkpointing.
        if job.kind == "release.notify" {
            let res = await ReleaseSubscribers.shared.sendBatchJob(job, model: self)
            if !res.ok {
                setJobError(res.note, for: job.id)
                return
            }
            await act { try await $0.resolveApproved(job.id, ok: true, by: "you", detail: .object([
                "ok": .bool(true), "sent": .number(Double(res.sent)), "skipped": .number(Double(res.skipped)),
                "failed": .number(Double(res.failed)), "note": .string(String(res.note.prefix(500)))])) }
            if res.failed > 0 {
                setJobError(res.note, for: job.id)
            }
            return
        }
        // Deal directory GitHub PR approved by the owner.
        if job.kind == "deal.pr" {
            let res = await DealListings.shared.executeApprovedPRJob(job, model: self)
            if !res.ok {
                setJobError(res.note, for: job.id)
                return
            }
            await act { try await $0.resolveApproved(job.id, ok: true, by: "you", detail: .object([
                "ok": .bool(true), "pr_url": .string(res.prURL ?? ""), "note": .string(String(res.note.prefix(500)))])) }
            return
        }
        // Deal directory email pitch approved by the owner.
        if job.kind == "deal.email" {
            guard await startSend(job, again: sendAgain) else { return }
            let res = await DealListings.shared.executeApprovedEmailJob(job)
            if !res.ok {
                await sendFailed(job, res)
                return
            }
            await finishSentMail(job, via: res.via, note: res.note)
            return
        }
        // Next step Ask-me start: run the step. Never used to submit to Apple.
        if job.kind == "playbook.act" {
            await PlaybookRunner.runApprovedAsk(job, model: self)
            await act { try await $0.resolveApproved(job.id, ok: true, by: "you", detail: .object([
                "ok": .bool(true), "note": .string("Started this Next step.")])) }
            return
        }
        // Retired store-review jobs: skip only. Hmunmawi never writes to or submits in App Store Connect.
        if job.kind == "playbook.asc-review" {
            await skip(job)
            return
        }
        // Proactive review reply approved by the owner: post publicly on App Store Connect.
        if job.kind == "review.reply", case .object(let p) = job.payload {
            let rid = p["review_id"]?.string ?? ""
            let reply = p["reply"]?.string ?? ""
            guard !rid.isEmpty, !reply.isEmpty else {
                setJobError("Review reply is missing review_id or reply text.", for: job.id)
                return
            }
            if let problem = Wording.rules.problem(reply) {
                setJobError("Blocked by Words I never use: \(problem)", for: job.id)
                return
            }
            let r = await shieldFix(.object(["fix": .string("review_reply"), "review_id": .string(rid), "text": .string(reply)]), by: "you")
            await act { try await $0.resolveApproved(job.id, ok: r.ok, by: "you", detail: .object([
                "ok": .bool(r.ok), "message": .string(String(r.message.prefix(500)))])) }
            if !r.ok { setJobError("Couldn't post review reply: \(r.message)", for: job.id) }
            return
        }
        await act { try await $0.approve(job.id, by: "you") }
    }

    /// Notes on the waiting card that this email is being handed over, before it is: a quit or crash mid-send can then
    /// never offer a plain Send again. No note, no send.
    private func startSend(_ job: Job, again: Bool) async -> Bool {
        do { try await currentStore?.startSend(job.id, again: again); return true }
        catch {
            setJobError("Hmunmawi couldn't note that this is being sent, so nothing was sent. Try again.", for: job.id)
            return false
        }
    }

    /// Not sent: the card offers Send again. Not sure: the note stays, and the card says to look in Sent first.
    private func sendFailed(_ job: Job, _ r: MailSendResult) async {
        if !r.maySent { try? await currentStore?.clearSend(job.id) }
        setJobError(r.note, for: job.id)
        await refresh()
    }

    /// Closes an agent's request with its answer. An email that may have gone out keeps its marked card instead, so the
    /// same email can't come back as a new, unmarked request without you seeing this one.
    @discardableResult
    func settleAgentRequest(_ job: Job, answer: [String: Any]) async -> Bool {
        let ok = answer["ok"] as? Bool ?? false
        let message = (answer["result"] as? String) ?? (answer["error"] as? String) ?? ""
        if !ok, answer["may_have_sent"] as? Bool == true {
            setJobError(message, for: job.id)
            await refresh()
            return false
        }
        await act { try await $0.resolveApproved(job.id, ok: ok, by: "you", detail: .object([
            "ok": .bool(ok), "approved_by": .string("you"), "result": .string(String(message.prefix(500)))])) }
        if !ok { setJobError("The agent's request ran but didn't work: \(message)", for: job.id) }
        return ok
    }

    /// You looked in your Sent folder and it did go out: finish the card without sending anything.
    func confirmSent(_ initialJob: Job) async {
        guard !approving.contains(initialJob.id), !skipping.contains(initialJob.id) else { return }
        approving.insert(initialJob.id); defer { approving.remove(initialJob.id) }
        guard let job = try? await currentStore?.job(initialJob.id), job.maySent else { return }
        jobErrors.removeValue(forKey: job.id)
        await finishSentMail(job, via: "confirmed by you", note: "You found it in your Sent folder.")
    }

    /// The bookkeeping after an email went out: the outreach entry, its offer code, the activity log, and the card.
    private func finishSentMail(_ job: Job, via: String, note: String) async {
        if job.kind == "outreach.send", case .object(let p) = job.payload {
            let entryID = p["entry"]?.string ?? "", kind = p["kind"]?.string ?? "follow-up"
            let item = Outreach.items().first { $0.id == entryID }
            if kind == "follow-up", let item {
                _ = await Outreach.apply(item, status: nil, followUp: nil, markFollowedUp: true)
            }
            Outreach.changeSide { side in
                if kind == "thank" {
                    side.extras[entryID, default: OutreachExtra()].thankedOn = Date.now.localDay
                }
                if ["answer", "check in"].contains(kind), var th = side.threads?[entryID] {
                    th.checkedIn = true
                    side.threads?[entryID] = th
                }
                if let sid = p["suggestion_id"]?.string, let idx = side.suggestions.firstIndex(where: { $0.id == sid }) {
                    side.suggestions[idx].state = "done"
                }
            }
            if let code = p["offer_code"]?.string, !code.isEmpty {
                _ = OfferCodes.shared.markShared(code: code, by: "outreach", campaign: item?.outlet ?? "")
            }
            try? await liveStore?.appendAudit(
                actor: "you", action: "outreach.sent", subject: "\(item?.outlet ?? entryID) · \(kind)",
                detail: .object(["via": .string(via), "to": .string(item.flatMap(Outreach.pinnedRecipient(for:)) ?? ""),
                                 "subject": .string(String((p["subject"]?.string ?? "").prefix(200)))]))
        }
        // An agent's outreach email you confirmed: the same marks a clean send leaves (see "outreach-send").
        if job.kind == "agent.request", case .object(let p) = job.payload, p["command"]?.string == "outreach-send", let args = p["args"] {
            func arg(_ k: String) -> String { args[path: k]?.string ?? "" }
            let outlet = InputRule.name.clean(arg("outlet")), app = InputRule.name.clean(arg("app"))
            let item = Outreach.items().first { $0.outlet.caseInsensitiveCompare(outlet) == .orderedSame && $0.app.caseInsensitiveCompare(app) == .orderedSame }
            if ["", "follow-up"].contains(arg("kind")), let item {
                _ = await Outreach.apply(item, status: nil, followUp: nil, markFollowedUp: true)
            }
            if !arg("code").isEmpty { _ = OfferCodes.shared.markShared(code: arg("code"), by: "agent:\(p["agent"]?.string ?? "an agent")", campaign: outlet) }
        }
        if job.kind == "deal.email" { DealListings.shared.noteEmailSent(job, via: via) }
        await act { try await $0.resolveApproved(job.id, ok: true, by: "you", detail: .object([
            "ok": .bool(true), "via": .string(via), "note": .string(String(note.prefix(500)))])) }
    }

    /// Saves edits to a waiting `review.reply` draft before posting.
    func updateReviewReplyDraft(_ job: Job, reply: String) async {
        guard job.kind == "review.reply", case .object(var p) = job.payload else { return }
        p["reply"] = .string(String(reply.prefix(5000)))
        await act { try await $0.updateWaitingPayload(job.id, payload: .object(p)) }
    }

    /// Saves edits to a waiting `deal.email` pitch draft before sending.
    func updateDealEmailDraft(_ job: Job, subject: String, body: String) async {
        guard job.kind == "deal.email", case .object(var p) = job.payload else { return }
        p["subject"] = .string(String(subject.prefix(300)))
        p["body"] = .string(String(body.prefix(10_000)))
        await act { try await $0.updateWaitingPayload(job.id, payload: .object(p)) }
    }

    /// Critical actions that are NEVER approved by "Approve all non-critical" and always wait for individual owner review.
    nonisolated static func isCriticalWaiting(_ job: Job) -> Bool {
        if job.kind == "outreach.send" || job.kind == "review.reply" || job.kind == "release.notify" || job.kind == "deal.pr" || job.kind == "deal.email" || job.kind == "playbook.act" { return true }
        if job.kind == "asc.fix" {
            let fix = job.payload[path: "params.fix"]?.string ?? job.payload[path: "fix"]?.string ?? ""
            if fix == "submit" || fix == "review_reply" { return true }
        }
        if job.kind == "agent.request" {
            let cmd = job.payload[path: "command"]?.string ?? ""
            if ["deploy-redeploy", "python-repair", "outreach-send", "release-notify-draft", "review-reply", "set-key", "publish",
                "remove-connection", "routine-remove", "change-remove", "plan-remove", "studio-generate", "studio-publish"].contains(cmd) {
                return true
            }
            if cmd == "shield-fix",
               (job.payload[path: "args.item"]?.string ?? "").trimmingCharacters(in: .whitespaces).lowercased() == "submit" {
                return true
            }
            if ["routine-add", "routine-set"].contains(cmd),
               (job.payload[path: "args.does"]?.string ?? "") == "run-script" {
                return true
            }
        }
        return false
    }

    /// Approves all currently waiting non-critical items, explicitly skipping all alwaysAsk critical actions.
    func approveAllNonCritical() async {
        let targets = visibleWaiting.filter { !Self.isCriticalWaiting($0.job) }.map(\.job)
        guard !targets.isEmpty else { return }
        batchApproveProgress = BatchProgress(completed: 0, total: targets.count)
        defer { batchApproveProgress = nil }
        for (index, job) in targets.enumerated() {
            await approve(job)
            batchApproveProgress = BatchProgress(completed: index + 1, total: targets.count)
        }
    }

    /// Approves a grouped batch of waiting items (e.g. a multi-field connection setup card).
    func approveBatch(_ jobs: [Job]) async {
        for job in jobs { await approve(job) }
    }

    /// Skips a grouped batch of waiting items.
    func skipBatch(_ jobs: [Job]) async {
        for job in jobs { await skip(job) }
    }

    /// Saves edits to a waiting `outreach.send` draft before sending.
    func updateOutreachDraft(_ job: Job, subject: String, body: String) async {
        guard job.kind == "outreach.send", case .object(var p) = job.payload else { return }
        p["subject"] = .string(String(subject.prefix(300)))
        p["body"] = .string(String(body.prefix(10_000)))
        await act { try await $0.updateWaitingPayload(job.id, payload: .object(p)) }
    }

    /// Saves edits to a waiting `release.notify` draft (shared text, target subset, and per-recipient overrides).
    func updateReleaseNotifyDraft(
        _ job: Job,
        subject: String,
        body: String,
        targetEmails: [String]? = nil,
        targetLabel: String? = nil,
        overrides: [String: ReleaseSubscribersStore.RecipientOverride]? = nil,
        recipientCount: Int? = nil
    ) async {
        guard job.kind == "release.notify", case .object(var p) = job.payload else { return }
        p["subject"] = .string(String(subject.prefix(ReleaseSubscribersStore.maxOverrideSubjectChars)))
        p["body"] = .string(String(body.prefix(ReleaseSubscribersStore.maxOverrideBodyChars)))
        if let targetEmails {
            let cleaned = Array(Set(targetEmails.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })).sorted()
            if cleaned.isEmpty {
                p["target_emails"] = nil
                p["target_label"] = nil
            } else {
                p["target_emails"] = .array(cleaned.map(JSONValue.string))
                if cleaned.count == 1, let label = targetLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    p["target_label"] = .string(label)
                } else {
                    p["target_label"] = nil
                }
                p["recipient_count"] = .number(Double(cleaned.count))
            }
        }
        if let overrides {
            let encoded = ReleaseSubscribersStore.encodeOverrides(overrides)
            if case .object(let map) = encoded, !map.isEmpty {
                p["recipient_overrides"] = encoded
            } else {
                p["recipient_overrides"] = nil
            }
        }
        if let recipientCount {
            p["recipient_count"] = .number(Double(max(0, recipientCount)))
        }
        await act { try await $0.updateWaitingPayload(job.id, payload: .object(p)) }
    }

    /// Parks an agent's request in "Waiting for your OK". Secrets are never stored in the request.
    func parkAgentRequest(command: String, args: [String: String], agent: String, reason: String, summary: String) async -> Int64? {
        guard let liveStore else { return nil }
        var safe = args
        if command == "set-key" { safe["value"] = nil }
        let pending = UUID().uuidString
        var fields: [String: JSONValue] = ["command": .string(command), "agent": .string(agent), "reason": .string(reason),
                                           "summary": .string(summary), "args": .object(safe.mapValues(JSONValue.string))]
        if command == "set-key", let v = args["value"] {
            // Kept in the Keychain under this request's own token until you decide; removed if you skip.
            try? secrets.setSecret(v, plugin: "agent-pending", name: pending)
            fields["pending"] = .string(pending)
        }
        let payload: JSONValue = .object(fields)
        let id = try? await liveStore.enqueue(kind: "agent.request", resource: "agent", priority: 3, maxAttempts: 1,
                                              payload: payload, needsApproval: true)
        try? await liveStore.appendAudit(actor: "agent:\(agent)", action: "agent.waiting", subject: summary)
        await refresh()
        return id
    }

    /// Immediately marks CPP analytics as requested locally so UI updates without waiting an hour for the next poll.
    func markCppAnalyticsRequested(app: String, appID: String) async {
        guard !isDemo, let liveStore else { return }
        let existing = snapshot("cpp_analytics.snapshot", app: app)?.payload
        var obj: [String: JSONValue] = [
            "app_id": .string(appID),
            "state": .string("pending_first_report"),
            "synced_days": existing?[path: "synced_days"] ?? .number(0),
            "pending_days": existing?[path: "pending_days"] ?? .number(0),
            "pages": existing?[path: "pages"] ?? .array([]),
        ]
        if let d = existing?[path: "default_page"] { obj["default_page"] = d }
        if let l = existing?[path: "latest_date"] { obj["latest_date"] = l }
        let ev = Event(source: "appstoreconnect", kind: "cpp_analytics.snapshot", app: app, payload: .object(obj),
                       occurredAt: Millis(Date.now.timeIntervalSince1970 * 1000), dedupeKey: "appstoreconnect:cpp-analytics-\(appID)")
        _ = try? await liveStore.ingest(ev, rules: [])
        await refresh()
    }

    /// Records a login-agent self-heal in the signed audit log so the owner can confirm recovery.
    private func recordLoginAgentRepair(_ outcome: LoginAgentRepair.Outcome) async {
        try? await liveStore?.appendAudit(
            actor: "app",
            action: "heal.login_agent",
            subject: outcome.repaired ? "repaired" : "needs_approval",
            detail: .object(["reason": .string(outcome.reason), "repaired": .bool(outcome.repaired)])
        )
    }

    /// Runs one Rejection Shield fix through the App Store Connect add-on. Returns a plain result line and the
    /// undo payload. Failures come back as a readable message, never silently.
    func shieldFix(_ params: JSONValue, by: String = "you") async -> (ok: Bool, message: String, undo: JSONValue?) {
        guard let engine else { return (false, "The app is still starting; try again in a moment.", nil) }
        do {
            let r = try await engine.perform("asc.fix", resource: "appstoreconnect", params: params)
            try? await liveStore?.appendAudit(actor: by, action: "shield.fix", subject: params[path: "fix"]?.string, detail: params)
            return (true, r[path: "done"]?.string ?? "Done", r[path: "undo"].flatMap { $0 == .null ? nil : $0 })
        } catch {
            return (false, plainError(error), nil)
        }
    }

    /// A read through the same path (e.g. listing old builds before asking you), returning the raw result.
    func shieldFixRaw(_ params: JSONValue) async -> Result<JSONValue, WireError> {
        guard let engine else { return .failure(WireError("starting", "The app is still starting")) }
        do { return .success(try await engine.perform("asc.fix", resource: "appstoreconnect", params: params)) }
        catch { return .failure((error as? WireError) ?? WireError("failed", "\(error)")) }
    }

    /// Daily proceeds (USD) per day since a date, summed across apps, from the App Store sales reports.
    func dailyProceeds(since: Date) async -> [String: Double] {
        guard let liveStore else { return [:] }
        let list = (try? await liveStore.events(kind: "revenue.daily", since: Millis(since.timeIntervalSince1970 * 1000))) ?? []
        var out: [String: Double] = [:]
        // Two senders (the App Store Connect add-on and the script feed) report the same day; count each day once.
        for e in Self.oneSourcePerDay(list) { if let d = e.payload[path: "day"]?.string, let v = e.payload[path: "proceeds_usd"]?.number { out[d, default: 0] += v } }
        return out
    }

    /// Apple's official finance reports: month "YYYY-MM" -> amount owed per currency (newest report wins).
    /// Records this fiscal month's payday forecast once, from day 15 (mid-month: enough days to judge, early enough
    /// to be a real forecast). Kept for good, to compare with Apple's finance report when it arrives.
    func recordForecast(month: String, usd: Double) async {
        guard !isDemo, let liveStore, usd > 0 else { return }
        let e = Event(source: "hmunmawi", kind: "finance.forecast", payload: .object(["month": .string(month), "forecast_usd": .number((usd * 100).rounded() / 100)]),
                      occurredAt: Millis(Date.now.timeIntervalSince1970 * 1000), dedupeKey: "forecast-\(month)")
        _ = try? await liveStore.ingest(e, rules: [])
    }

    /// Recorded forecasts by fiscal month (USD).
    func recordedForecasts() async -> [String: Double] {
        guard let liveStore else { return [:] }
        let list = (try? await liveStore.events(kind: "finance.forecast", since: 0)) ?? []
        var out: [String: Double] = [:]
        for e in list { if let m = e.payload[path: "month"]?.string, let f = e.payload[path: "forecast_usd"]?.number { out[m] = f } }
        return out
    }

    func financeMonths(days: Int = 120) async -> [String: [String: Double]] {
        guard let liveStore else { return [:] }
        let list = (try? await liveStore.events(kind: "finance.month", since: Millis(Date.now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970 * 1000))) ?? []
        var out: [String: [String: Double]] = [:]
        for e in list {
            // Only reports asked for by Apple's fiscal period number carry "report_date"; the earlier ones (asked by
            // calendar name) are another month's report under a wrong name, so they're left out.
            guard e.payload[path: "report_date"]?.string != nil,
                  let m = e.payload[path: "month"]?.string, case .object(let t)? = e.payload[path: "totals"] else { continue }
            out[m] = t.compactMapValues(\.number)
        }
        return out
    }

    /// Mail rows from a mail source (Apple Mail, IMAP) become `mail.seen` events, the same kind the outreach reply watch
    /// already reads. Returns how many were new (the same message twice is dropped by its key).
    func ingestMail(_ rows: [MailRow]) async -> Int {
        guard !isDemo, let liveStore else { return 0 }
        let iso = ISO8601DateFormatter(), now = Millis(Date.now.timeIntervalSince1970 * 1000)
        var added = 0
        for r in rows {
            var p: [String: JSONValue] = ["id": .string(r.id), "from": .string(String(r.from.prefix(300))), "subject": .string(String(r.subject.prefix(300))),
                                          "folder": .string(r.folder), "seen_at": .string(iso.string(from: .now))]
            if let ms = r.sentMs { p["sent_ms"] = .number(Double(ms)) }
            if let m = r.messageID { p["message_id"] = .string(String(m.prefix(300))) }
            if let m = r.inReplyTo { p["in_reply_to"] = .string(String(m.prefix(300))) }
            if let t = r.text, !t.isEmpty { p["text"] = .string(String(t.prefix(MailBodyText.maxCleanChars))) }
            let dedupe = r.text?.isEmpty == false ? "mail-seen-text-\(r.id)" : "mail-seen-\(r.id)"
            let event = Event(source: "mail", kind: "mail.seen", app: nil, payload: .object(p), occurredAt: min(now, r.sentMs ?? now),
                              dedupeKey: dedupe)
            if let result = try? await liveStore.ingest(event, rules: await rules(for: event)), !result.duplicate { added += 1 }
        }
        return added
    }

    func recordAgent(agent: String, command: String) async {
        guard command != "status" else { return }
        try? await liveStore?.appendAudit(actor: "agent:\(agent)", action: "agent.\(command)", subject: command)
    }

    /// Pauses or resumes a connection without deleting its saved Keychain credentials.
    func setConnectionPaused(_ row: AddOnRow, paused: Bool) async {
        if paused {
            DisconnectedConnections.mark(row.id)
            try? await liveStore?.appendAudit(actor: "app", action: "plugin.paused", subject: "plugin:\(row.id)")
            await refreshAddOns()
            updateTruth()
        } else {
            DisconnectedConnections.clear(row.id)
            try? await liveStore?.appendAudit(actor: "app", action: "plugin.resumed", subject: "plugin:\(row.id)")
            await refreshAddOns()
            if row.missing.isEmpty && row.manifest.poll != nil {
                await check(row)
            } else {
                updateTruth()
            }
        }
    }

    /// Forgets a connection's saved keys (the add-on stays installed, asking for keys again).
    func forget(_ row: AddOnRow) async {
        let names = row.manifest.settings.filter { $0.type.hasPrefix("secret") }.map(\.key)
        // Mark first: the key recovery runs in the background and would otherwise re-import a key from its file.
        DisconnectedConnections.mark(row.id)
        // Keychain and file work off the main thread: on 29 Nov 2026 each Disconnect froze the window for 0.3-0.5 s.
        let store = secrets, catalog = secretCatalog, id = row.id
        let left: [String] = await Task.detached(priority: .userInitiated) {
            for n in names {
                store.deleteSecret(plugin: id, name: n)
                SecretSourceDefaults.removeTypedKey(plugin: id, name: n)
                catalog.remove(plugin: id, name: n)
            }
            // A Keychain item made by a differently signed copy cannot be deleted without a prompt; the delete is silent,
            // so check instead of logging a removal that did not happen (29 Nov 2026: App Store Connect said "removed").
            return names.filter { store.secretItemExists(plugin: id, name: $0) }
        }.value
        if left.isEmpty {
            try? await liveStore?.appendAudit(actor: "app", action: "plugin.keys_removed", subject: "plugin:\(row.id)")
        } else {
            DisconnectedConnections.clear(row.id)   // still connected: do not pretend otherwise
            errorText = "Couldn't remove all of \(row.manifest.name)'s keys: macOS kept \(left.count) that another copy of the app saved. Remove them in Keychain Access (search Hmunmawi), then press Disconnect again."
            try? await liveStore?.appendAudit(actor: "app", action: "plugin.keys_remove_failed", subject: "plugin:\(row.id)",
                                              detail: .object(["kept": .number(Double(left.count))]))
        }
        await refreshAddOns()
    }
    func skip(_ job: Job) async {
        guard !approving.contains(job.id), !skipping.contains(job.id) else { return }
        jobErrors.removeValue(forKey: job.id)
        skipping.insert(job.id); defer { skipping.remove(job.id) }
        if job.kind == "agent.request", case .object(let p) = job.payload, p["command"]?.string == "set-key",
           case .object(let a)? = p["args"] {
            // Only this request's own secret (skipping one request never deletes another's).
            secrets.deleteSecret(plugin: "agent-pending", name: p["pending"]?.string ?? "\(a["connection"]?.string ?? "").\(a["field"]?.string ?? "")")
        }
        await act { try await $0.skip(job.id, by: "you") }
    }

    /// The Short a waiting card is about, when it is one of the two that only the Studio page can decide ("" without an id).
    nonisolated static func studioShort(_ job: Job) -> String? {
        guard job.kind == "agent.request", ["studio-generate", "studio-publish"].contains(job.payload[path: "command"]?.string ?? "") else { return nil }
        return job.payload[path: "args.id"]?.string ?? ""
    }

    /// The app itself closes a request that no longer applies (recorded as skipped by "hmunmawi", not by you).
    func expire(_ job: Job) async {
        guard !approving.contains(job.id), !skipping.contains(job.id) else { return }
        skipping.insert(job.id); defer { skipping.remove(job.id) }
        await act { try await $0.skip(job.id, by: "hmunmawi") }
    }

    private func act(_ body: (Store) async throws -> Void) async {
        guard let store = currentStore else { return }
        do { try await body(store) } catch { errorText = "\(error)" }
        await refresh()
    }
}

/// "Done once" marks for the trust checks (first signing, signed log seen, last tamper notice). Kept in the Keychain
/// beside the trust key, not in preferences: any program can `defaults delete` a preference and so make the app sign
/// whatever is on disk again (security re-check, Nov 2026). An old preference that says "done" is carried over once.
enum TrustFlags {
    private static let store = KeychainSecretStore()

    static func isSet(_ name: String, legacyDefaultsKey: String? = nil) -> Bool {
        // Fail closed: a Keychain that can't be read (locked, or the mark belongs to a differently signed copy) counts
        // as "already done". Treating it as "never done" would make the app sign whatever is on disk again, which is
        // exactly what these marks exist to stop.
        let answer: String?
        do { answer = try store.secret(plugin: "hmunmawi", name: "flag-\(name)") } catch { return true }
        if answer == "1" { return true }
        if let k = legacyDefaultsKey, UserDefaults.standard.bool(forKey: k) { set(name); return true }
        return false
    }
    static func set(_ name: String) { try? store.setSecret("1", plugin: "hmunmawi", name: "flag-\(name)") }

    static func text(_ name: String) -> String? { (try? store.secret(plugin: "hmunmawi", name: "flag-\(name)")) ?? nil }
    static func setText(_ name: String, _ value: String) { try? store.setSecret(value, plugin: "hmunmawi", name: "flag-\(name)") }
}
