import Foundation

/// What can be said about one day's crashes: which open Sentry issues line up with that day.
public enum CrashDay {
    /// Open crash issues of `app` that Sentry saw on `day` ("2026-12-11"), most frequent first. An issue lines up when its
    /// first-seen..last-seen days include the day (just the first-seen day when the last one isn't known). App Hangs are
    /// not crashes and Cron/uptime issues are not app problems, so they are left out.
    public static func likelyIssues(_ issues: [SentryIssues.Issue], app: String, day: String, limit: Int = 3) -> [SentryIssues.Issue] {
        issues.filter { i in
            guard i.project == app, !SentryIssues.isHangTitle(i.title), SentryIssues.kind(i) == .crash,
                  let first = i.firstSeen.map({ String($0.prefix(10)) }) else { return false }
            let last = i.lastSeen.map { String($0.prefix(10)) } ?? first
            return first <= day && day <= last
        }
        .sorted { ($0.count, $1.id) > ($1.count, $0.id) }
        .prefix(limit).map { $0 }
    }
}
