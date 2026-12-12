import Foundation

/// A Rejection Shield fix is parked for approval while a version is in Prepare for Submission. Once that version has
/// moved on (waiting for review, in review, live), the fix no longer makes sense and must not sit in "Needs your OK".
public enum ShieldExpiry {
    public static let openState = "PREPARE_FOR_SUBMISSION"

    /// The plain reason a parked fix for `versionID` is out of date, or nil while its version is still in Prepare for
    /// Submission (or nothing newer is known). `checks` are the `release.check` events (any order, any apps).
    public static func staleReason(versionID: String, checks: [StoredEvent]) -> String? {
        guard !versionID.isEmpty,
              let newest = checks.filter({ $0.payload[path: "version_id"]?.string == versionID })
                .max(by: { ($0.occurredAt, $0.id) < ($1.occurredAt, $1.id) }),
              let state = newest.payload[path: "state"]?.string, !state.isEmpty, state != openState else { return nil }
        let words = state.replacingOccurrences(of: "_", with: " ").lowercased()
        return "The version is no longer in Prepare for Submission (it is now \(words))"
    }
}
