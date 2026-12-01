import Foundation

/// Shared names and helpers for the App Store "next version" track: a current snapshot per app, a stage-change
/// event when something actually moved, and how often a slim re-read is due.
public enum ReleaseStage {
    public static let snapshotKind = "release.snapshot"
    public static let stageKind = "release.stage"
    public static let currentDedupeSuffix = "-current"

    public static let movingVersionStates: Set<String> = [
        "WAITING_FOR_REVIEW", "IN_REVIEW", "ACCEPTED",
        "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION",
        "PROCESSING_FOR_APP_STORE",
    ]

    public static let webhookEventTypes = [
        "APP_STORE_VERSION_APP_VERSION_STATE_UPDATED",
        "BUILD_UPLOAD_STATE_UPDATED",
        "BUILD_BETA_DETAIL_EXTERNAL_BUILD_STATE_UPDATED",
    ]

    /// A hash of the fields that mean the version actually moved (not the time of the check).
    public static func stateHash(_ payload: JSONValue) -> String {
        let keys = ["version", "version_id", "state", "build", "build_processing", "testflight_internal", "testflight_external"]
        return keys.map { payload[path: $0]?.string ?? "" }.joined(separator: "|")
    }

    public static func snapshotDedupeKey(appID: String) -> String { "release-\(appID)-current" }

    public static func isBuildProcessing(_ state: String?) -> Bool {
        guard let state, !state.isEmpty else { return false }
        return state != "VALID" && state != "FAILED" && state != "INVALID"
    }

    public static func lastWork(_ payload: JSONValue) -> Date? {
        ["build_uploaded", "version_created"].compactMap { payload[path: $0]?.string.flatMap { try? Date($0, strategy: .iso8601) } }.max()
    }

    /// Same rule as the Coming soon track: no build or version change for 30+ days, and not sitting with Apple.
    public static func isParked(_ payload: JSONValue) -> Bool {
        let withApple: Set<String> = [
            "WAITING_FOR_REVIEW", "READY_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE",
            "PENDING_APPLE_RELEASE", "ACCEPTED", "PROCESSING_FOR_DISTRIBUTION", "REJECTED", "METADATA_REJECTED",
        ]
        if withApple.contains(payload[path: "state"]?.string ?? "") { return false }
        guard let last = lastWork(payload) else { return true }
        return Date.now.timeIntervalSince(last) > 30 * 86_400
    }

    public static func isMoving(state: String?, buildProcessing: String?, uploaded: Date?, now: Date = .now) -> Bool {
        if let state, movingVersionStates.contains(state) { return true }
        if isBuildProcessing(buildProcessing) { return true }
        if let uploaded, now.timeIntervalSince(uploaded) < 6 * 3600 { return true }
        return false
    }

    public enum SlimMode: String, Sendable {
        case moving, active, quiet, parked
        public var interval: TimeInterval {
            switch self {
            case .moving: 60
            case .active: 15 * 60
            case .quiet: 60 * 60
            case .parked: 3 * 3600
            }
        }
    }

    public static func slimMode(state: String?, buildProcessing: String?, uploaded: Date?, parked: Bool, now: Date = .now) -> SlimMode {
        if parked { return .parked }
        if isMoving(state: state, buildProcessing: buildProcessing, uploaded: uploaded, now: now) { return .moving }
        if state != nil && state != "READY_FOR_DISTRIBUTION" && state != "READY_FOR_SALE" { return .active }
        return .quiet
    }

    public static func slimDue(lastAt: Date?, mode: SlimMode, tight: Bool, now: Date = .now) -> Bool {
        guard let lastAt else { return true }
        var interval = mode.interval
        if tight { interval = max(interval, mode == .moving ? 120 : 15 * 60) }
        return now.timeIntervalSince(lastAt) >= interval
    }

    /// "Checked 2 minutes ago", or "Couldn't refresh · last checked …" when the last successful read is older than expected.
    public static func checkedCaption(at: Date, moving: Bool, parked: Bool, now: Date = .now) -> String {
        let ago = AgoText.checked(at, now: now)
        let limit: TimeInterval = parked ? 6 * 3600 : (moving ? 10 * 60 : 2 * 3600)
        if now.timeIntervalSince(at) > limit {
            return "Couldn't refresh · last checked \(ago)"
        }
        return "Checked \(ago)"
    }

    /// Groups of App Store version states that can be sent to the phone. Waiting for review is off by default.
    public enum PhoneGroup: String, CaseIterable, Codable, Sendable, Identifiable {
        case waiting, inReview, approved, rejected, live
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .waiting: "Waiting for review (iPhone and iPad too)"
            case .inReview: "Apple is reviewing it"
            case .approved: "Approved, ready to release"
            case .rejected: "Apple sent it back"
            case .live: "Live on the App Store"
            }
        }
        public var ruleID: String { "tpl-release-\(rawValue)" }
        public var states: [String] {
            switch self {
            case .waiting: ["WAITING_FOR_REVIEW"]
            case .inReview: ["IN_REVIEW"]
            case .approved: ["ACCEPTED", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE"]
            case .rejected: ["REJECTED", "METADATA_REJECTED", "INVALID_BINARY", "DEVELOPER_REJECTED"]
            case .live: ["READY_FOR_DISTRIBUTION", "READY_FOR_SALE"]
            }
        }
        public var phoneOnByDefault: Bool { self != .waiting }
        public static func group(for state: String) -> PhoneGroup? {
            allCases.first { $0.states.contains(state) }
        }
    }

    public static func macTitle(app: String, state: String, version: String?) -> String {
        let v = version.map { " \($0)" } ?? ""
        switch state {
        case "WAITING_FOR_REVIEW", "READY_FOR_REVIEW": return "\(app)\(v) is waiting for Apple's review"
        case "IN_REVIEW": return "Apple is reviewing \(app)\(v)"
        case "ACCEPTED", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE": return "\(app)\(v) is approved, ready for you to release"
        case "PROCESSING_FOR_DISTRIBUTION", "PROCESSING_FOR_APP_STORE": return "\(app)\(v) is approved; Apple is preparing it"
        case "REJECTED", "METADATA_REJECTED", "INVALID_BINARY": return "Apple sent \(app)\(v) back"
        case "DEVELOPER_REJECTED": return "\(app)\(v) was pulled back from review"
        case "READY_FOR_DISTRIBUTION", "READY_FOR_SALE": return "\(app)\(v) is live on the App Store"
        default: return "\(app)\(v) updated"
        }
    }
}

/// A tiny "2 minutes ago" helper in the protocol target so release captions can be tested without the app target.
enum AgoText {
    static func checked(_ date: Date, now: Date) -> String {
        let s = now.timeIntervalSince(date)
        if s < 10 { return "just now" }
        if s < 60 { return "\(Int(s)) seconds ago" }
        if s < 3600 {
            let m = max(1, Int((s / 60).rounded()))
            return m == 1 ? "1 minute ago" : "\(m) minutes ago"
        }
        if s < 86_400 {
            let h = max(1, Int((s / 3600).rounded()))
            return h == 1 ? "1 hour ago" : "\(h) hours ago"
        }
        let d = max(1, Int((s / 86_400).rounded()))
        return d == 1 ? "1 day ago" : "\(d) days ago"
    }
}
