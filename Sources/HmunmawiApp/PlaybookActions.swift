import Foundation
import HmunmawiCore

/// Auto or Ask me, per Next step kind. Default is Auto.
/// Store pages, ads and prices stay advice even on Auto.
enum PlaybookMode: String, CaseIterable, Sendable {
    case auto, ask

    static func key(_ kind: Suggestion.Kind) -> String { "HMPlaybookMode.\(kind.rawValue)" }

    static func mode(for kind: Suggestion.Kind) -> PlaybookMode {
        guard let raw = UserDefaults.standard.string(forKey: key(kind)), let mode = PlaybookMode(rawValue: raw) else {
            return .auto
        }
        return mode
    }

    static func set(_ mode: PlaybookMode, for kind: Suggestion.Kind) {
        UserDefaults.standard.set(mode.rawValue, forKey: key(kind))
    }

    /// Kinds Hmunmawi will never execute (advice only), even when the setting is Auto.
    /// Store pages are included: Hmunmawi never drafts or writes in App Store Connect.
    static func isAdviceOnly(_ kind: Suggestion.Kind) -> Bool {
        kind == .ads || kind == .countryPrice || kind == .storePage
    }
}

/// Named waiters. Only set when something real is recorded; never shown as a guess.
enum PlaybookWait: String, Sendable {
    case macJob = "mac_job"
    case claudeSession = "claude_session"
    case claudeWeekly = "claude_weekly"
    case aiCredit = "ai_credit"
    case sitePR = "site_pr"
    case googleLag = "google_lag"
    case ownerApple = "owner_apple"

    var label: String {
        switch self {
        case .macJob: "Waiting on a local Mac job"
        case .claudeSession: "Waiting on the Claude Team session limit"
        case .claudeWeekly: "Waiting on the Claude Team weekly limit"
        case .aiCredit: "Waiting on the cloud AI/credit job"
        case .sitePR: "Waiting on site PR checks"
        case .googleLag: "Waiting on Google data lag"
        case .ownerApple: "Waiting on your yes for Apple"
        }
    }

    func line(until: String?) -> String {
        let t = until?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty { return label }
        switch self {
        case .claudeSession, .claudeWeekly:
            return "\(label) (resets \(t))"
        case .googleLag:
            return "\(label) (data through \(t))"
        default:
            return "\(label) (\(t))"
        }
    }
}

struct PlaybookEvent: Codable, Equatable, Sendable {
    var at: String
    var text: String
    var wait: String?
    var waitLabel: String?
    var until: String?
    var pr: String?

    enum CodingKeys: String, CodingKey {
        case at, text, wait, until, pr
        case waitLabel = "wait_label"
    }
}

enum PlaybookPhase: String, Sendable {
    case suggested, planned, inProgress, verified, measured, advice
}

/// One recorded Next step, built only from the hub ledger or a user-stated Done note — never guessed.
struct PlaybookAction: Equatable, Sendable {
    var id: String
    var kind: String
    var phase: String
    var plannedDate: String?
    var wait: String?
    var waitUntil: String?
    var timeline: String
    var note: String?
    var deferred: String?
    var needsOK: Bool
    var submitted: Bool
    var pr: String?
    var activity: [PlaybookEvent]

    var phaseLabel: String {
        switch phase {
        case "planned":
            if let d = plannedDate, !d.isEmpty { return "Planned for \(PlaybookTimeline.shortDate(d))" }
            return "Planned"
        case "inProgress": return "In progress"
        case "verified": return "Done (verified live)"
        case "measured": return "Measured"
        case "advice": return "Advice only"
        default: return "Suggested"
        }
    }

    var waitLine: String? {
        guard let wait, let w = PlaybookWait(rawValue: wait) else { return deferred }
        return w.line(until: waitUntil ?? deferred)
    }

    /// What has been done, without waiters (the current waiter is `waitLine` only).
    var activityLine: String {
        PlaybookTimeline.activity(events: activity)
    }
}

enum PlaybookTimeline {
    /// What was done, without waiters. Empty records stay "No activity recorded yet".
    static func activity(events: [PlaybookEvent]) -> String {
        var parts: [String] = []
        for ev in events {
            var bit = ev.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if isWaiterOnly(bit) { continue }
            if let pr = ev.pr, !pr.isEmpty, !bit.contains("#\(pr)") {
                bit = bit.isEmpty ? "PR #\(pr)" : "\(bit) · PR #\(pr)"
            }
            if !bit.isEmpty { parts.append(bit) }
        }
        return parts.joined(separator: " · ")
    }

    static func isWaiterOnly(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("Waiting on ")
            || t.hasPrefix("Claude Team weekly limit")
            || t.hasPrefix("Claude Team session")
            || t.hasPrefix("Claude Team limit")
    }

    /// One honest activity line. Waiters are not included; the current waiter is shown separately.
    static func line(phase: String?, plannedDate: String?, events: [PlaybookEvent]) -> String {
        var parts: [String] = []
        if phase == "planned", let d = plannedDate, !d.isEmpty {
            parts.append("Planned for \(shortDate(d))")
        }
        let done = activity(events: events)
        if !done.isEmpty { parts.append(done) }
        if phase == "verified" { parts.append("Done (verified live)") }
        return parts.isEmpty ? "No activity recorded yet" : parts.joined(separator: " · ")
    }

    static func shortDate(_ day: String) -> String {
        let d = day.trimmingCharacters(in: .whitespacesAndNewlines)
        guard d.count >= 10, let date = try? Date(d.prefix(10) + "T12:00:00Z", strategy: .iso8601) else { return d }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// Local date and time when the stamp parses; otherwise nil (never invent a clock).
    static func shortDateTime(_ iso: String) -> String? {
        let raw = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let withZ = raw.hasSuffix("Z") || raw.contains("+") ? raw : raw + "Z"
        guard let date = try? Date(withZ, strategy: .iso8601) else { return nil }
        return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    static func flag(_ value: JSONValue?) -> Bool {
        if case .bool(let v) = value { return v }
        return false
    }

    static func parse(_ value: JSONValue) -> PlaybookAction? {
        guard let id = value[path: "id"]?.string else { return nil }
        let events: [PlaybookEvent] = (value[path: "activity"]?.array ?? []).compactMap { ev in
            guard let text = ev[path: "text"]?.string else { return nil }
            return PlaybookEvent(at: ev[path: "at"]?.string ?? "", text: text,
                                 wait: ev[path: "wait"]?.string, waitLabel: ev[path: "wait_label"]?.string,
                                 until: ev[path: "until"]?.string, pr: ev[path: "pr"]?.string)
        }
        let phase = value[path: "phase"]?.string ?? "suggested"
        let planned = value[path: "planned_date"]?.string
        let recorded = value[path: "timeline"]?.string
        let timeline = (recorded?.isEmpty == false) ? recorded! : line(phase: phase, plannedDate: planned, events: events)
        return PlaybookAction(
            id: id, kind: value[path: "kind"]?.string ?? "", phase: phase, plannedDate: planned,
            wait: value[path: "wait"]?.string, waitUntil: value[path: "wait_until"]?.string ?? value[path: "deferred"]?.string,
            timeline: timeline, note: value[path: "note"]?.string, deferred: value[path: "deferred"]?.string,
            needsOK: flag(value[path: "needs_ok"]), submitted: flag(value[path: "submitted"]),
            pr: value[path: "pr"]?.string, activity: events)
    }
}

/// Calls the hub Next steps runner and remembers the last honest status per suggestion.
@Observable @MainActor
final class PlaybookActionStore {
    static let shared = PlaybookActionStore()
    private(set) var actions: [String: PlaybookAction] = [:]
    private var started: Set<String> = []
    private var lastRefreshed: Date?
    nonisolated static let refreshCooldown: TimeInterval = 300

    nonisolated static func refreshDue(last: Date?, now: Date = .now, cooldown: TimeInterval = refreshCooldown) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= cooldown
    }

    func action(for id: String) -> PlaybookAction? { actions[id] }

    func apply(_ action: PlaybookAction) { actions[action.id] = action }

    func recordManual(id: String, kind: Suggestion.Kind, choice: String, date: String?, note: String) {
        var events: [PlaybookEvent] = []
        var phase = "planned"
        var planned = date
        switch choice {
        case "live":
            // Honest: the owner said it's live, but Hmunmawi has not verified it. Never show "Done (verified live)".
            phase = "inProgress"
            events.append(PlaybookEvent(at: ISO8601DateFormatter().string(from: .now),
                                        text: "You said this is already live; Hmunmawi has not verified it yet",
                                        wait: PlaybookWait.googleLag.rawValue, waitLabel: nil, until: nil, pr: nil))
        case "scheduled":
            phase = "planned"
            planned = date
            let when = date ?? "a later date"
            events.append(PlaybookEvent(at: ISO8601DateFormatter().string(from: .now),
                                        text: "You scheduled this for \(when)", wait: nil, waitLabel: nil, until: nil, pr: nil))
        default:
            phase = "planned"
            events.append(PlaybookEvent(at: ISO8601DateFormatter().string(from: .now),
                                        text: note.isEmpty ? "You did this outside Hmunmawi" : "You did this outside Hmunmawi: \(note)",
                                        wait: nil, waitLabel: nil, until: nil, pr: nil))
        }
        let timeline = PlaybookTimeline.line(phase: phase, plannedDate: planned, events: events)
        actions[id] = PlaybookAction(id: id, kind: kind.rawValue, phase: phase, plannedDate: planned,
                                     wait: events.first?.wait, waitUntil: nil, timeline: timeline,
                                     note: note.isEmpty ? nil : note, deferred: nil, needsOK: false,
                                     submitted: false, pr: nil, activity: events)
    }

    func refreshFromHub(force: Bool = false) async {
        guard force || Self.refreshDue(last: lastRefreshed) else { return }
        lastRefreshed = .now
        guard let result = await PlaybookRunner.status() else {
            downgradeStoreAdvice()
            return
        }
        for item in result {
            actions[item.id] = item
        }
        downgradeStoreAdvice()
    }

    /// Store-page steps stay suggestions. Never leave a leftover Needs-your-OK draft state in the UI.
    func downgradeStoreAdvice() {
        for (id, action) in actions where action.kind == Suggestion.Kind.storePage.rawValue {
            if action.phase == PlaybookPhase.advice.rawValue, !action.needsOK, (action.wait ?? "").isEmpty {
                continue
            }
            var a = action
            a.phase = PlaybookPhase.advice.rawValue
            a.needsOK = false
            a.submitted = false
            a.wait = nil
            a.waitUntil = nil
            actions[id] = a
        }
    }

    /// Start work for Auto steps that have not been started. Store pages are advice only and are not started.
    func startIfNeeded(_ suggestion: Suggestion, model: AppModel) async -> PlaybookAction? {
        if PlaybookMode.isAdviceOnly(suggestion.kind) { return nil }
        if PlaybookMode.mode(for: suggestion.kind) != .auto { return nil }
        if started.contains(suggestion.id) { return actions[suggestion.id] }
        if let existing = actions[suggestion.id], ["planned", "inProgress", "verified", "measured"].contains(existing.phase) {
            return existing
        }
        started.insert(suggestion.id)
        let result = await PlaybookRunner.run(suggestion, mode: .auto, dryRun: false)
        if let result { actions[suggestion.id] = result }
        return result
    }
}

enum PlaybookRunner {
    private static var root: URL? { Outreach.hubRoot }

    private static func python() -> (URL, URL)? {
        guard let root else { return nil }
        let script = root.appending(path: "scripts/playbook_act.py")
        guard FileManager.default.fileExists(atPath: script.path) else { return nil }
        let exe = Outreach.tool.flatMap { ArgLine.split($0).first }.flatMap { ScriptRunner.executable($0) }
            ?? ScriptRunner.executable("/usr/bin/python3")
        guard let exe else { return nil }
        return (exe, script)
    }

    static func status() async -> [PlaybookAction]? {
        guard let (exe, script) = python(), let root else { return nil }
        let r = await ScriptRunner.run(exe, args: [script.path, "status"], folder: root.path, routine: "playbook", timeout: 30)
        guard r.exit == 0, let line = r.output.split(separator: "\n").last.map(String.init),
              let value = try? JSONValue.parse(line) else { return nil }
        return (value[path: "actions"]?.array ?? []).compactMap(PlaybookTimeline.parse)
    }

    static func run(_ suggestion: Suggestion, mode: PlaybookMode, dryRun: Bool) async -> PlaybookAction? {
        guard let (exe, script) = python(), let root else { return nil }
        var args = [script.path, "run", "--kind", suggestion.kind.rawValue, "--id", suggestion.id, "--mode", mode.rawValue]
        if dryRun { args.append("--dry-run") }
        if suggestion.kind == .pageTitle, let page = suggestion.id.split(separator: "|").last {
            args += ["--page", String(page)]
        }
        if suggestion.kind == .storePage {
            if let app = suggestion.app { args += ["--app-name", app] }
            let parts = suggestion.id.split(separator: "|")
            if parts.count >= 3 { args += ["--country", String(parts[2])] }
        }
        let r = await ScriptRunner.run(exe, args: args, folder: root.path, routine: "playbook", timeout: 60)
        guard let line = r.output.split(separator: "\n").last.map(String.init),
              let value = try? JSONValue.parse(line) else { return nil }
        return PlaybookTimeline.parse(value)
    }

    /// Parks a planned App Store change in Log → Needs your OK. Approving records your yes; nothing is written to or submitted to Apple.
    @MainActor static func enqueueAppleReview(_ action: PlaybookAction, suggestion: Suggestion, model: AppModel) async {
        // Store steps are advice only. Never enqueue a Needs your OK App Store job.
        return

        guard !model.isDemo, let store = model.liveStore else { return }
        let fallback = "Local English-only plan only. It has not been written to App Store Connect. Hmunmawi will not submit it."
        let payload: JSONValue = .object([
            "suggestion_id": .string(suggestion.id),
            "app": .string(suggestion.app ?? ""),
            "kind": .string(suggestion.kind.rawValue),
            "note": .string(action.note ?? fallback),
            "submit": .bool(false),
        ])
        _ = try? await store.enqueue(kind: "playbook.asc-review", resource: "appstoreconnect", priority: 3,
                                     maxAttempts: 1, payload: payload, needsApproval: true)
        await model.refresh()
    }

    /// Ask-me approval: start the step. Never used for Apple submission.
    @MainActor static func runApprovedAsk(_ job: Job, model: AppModel) async {
        let kind = Suggestion.Kind(rawValue: job.payload[path: "kind"]?.string ?? "") ?? .pageTitle
        let s = Suggestion(id: job.payload[path: "suggestion_id"]?.string ?? "", kind: kind,
                           app: job.payload[path: "app"]?.string, title: job.payload[path: "title"]?.string ?? "",
                           why: "", action: job.payload[path: "action"]?.string ?? "", score: 0, metric: nil, higherIsBetter: true)
        let result = await run(s, mode: .auto, dryRun: false)
        if let result { PlaybookActionStore.shared.apply(result) }
    }

    @MainActor static func enqueueAsk(_ suggestion: Suggestion, model: AppModel) async {
        guard !model.isDemo, let store = model.liveStore else { return }
        let payload: JSONValue = .object([
            "suggestion_id": .string(suggestion.id),
            "kind": .string(suggestion.kind.rawValue),
            "title": .string(suggestion.title),
            "action": .string(suggestion.action),
        ])
        _ = try? await store.enqueue(kind: "playbook.act", resource: "playbook", priority: 4,
                                     maxAttempts: 1, payload: payload, needsApproval: true)
        await model.refresh()
    }
}

extension Suggestion.Kind {
    var settingsTitle: String {
        switch self {
        case .searchGap: "Search gaps"
        case .pageTitle: "Page titles"
        case .channel: "Channel that is pulling"
        case .storePage: "Store pages"
        case .retention: "Retention"
        case .ads: "Paid ads"
        case .countryPrice: "Country prices"
        }
    }
}
