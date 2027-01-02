import Foundation
import HmunmawiProtocol

/// The Sentry add-on's pure rules: which open issues are a problem of an app people use, or a website that is down.
public enum SentryScope {
    /// Sentry's `environment` filter, also used for sessions. TestFlight only when the person asked for it.
    public static func environments(testFlight: Bool) -> String {
        testFlight ? "&environment=production&environment=testflight" : "&environment=production"
    }

    /// App problems: unresolved issues with events in these environments, newest first.
    public static func issuesQuery(testFlight: Bool) -> String {
        "query=is%3Aunresolved&statsPeriod=14d&sort=date&limit=100&project=-1" + environments(testFlight: testFlight)
    }

    /// Monitors (uptime, cron): in every environment, because an uptime check has its own environment name.
    public static let monitorsQuery = "query=is%3Aunresolved%20%21issue.category%3Aerror&statsPeriod=14d&sort=date&limit=100&project=-1"

    /// Projects with any app session in the same 14 days.
    public static let sessionsQuery = "field=sum%28session%29&groupBy=project&interval=1d&statsPeriod=14d&project=-1"

    /// Which versions each issue's events came from, and when each was last seen.
    public static func releasesQuery(testFlight: Bool) -> String {
        "dataset=errors&field=issue.id&field=release&field=count%28%29&field=count_unique%28user%29&field=max%28timestamp%29"
            + "&sort=-count%28%29&per_page=100&statsPeriod=14d&project=-1" + environments(testFlight: testFlight)
    }

    static func id(_ v: JSONValue?) -> String? { v?.number.map { String(Int64($0)) } ?? v?.string }

    public static func isUptime(_ i: JSONValue) -> Bool {
        ((i[path: "issueCategory"]?.string ?? "") + " " + (i[path: "issueType"]?.string ?? "")).lowercased().contains("uptime")
    }

    public static func isCron(_ i: JSONValue) -> Bool {
        let category = (i[path: "issueCategory"]?.string ?? "").lowercased()
        return category == "cron" || category == "crons" || (i[path: "issueType"]?.string ?? "").lowercased().hasPrefix("monitor_check_in")
    }

    /// The ids of projects with at least one session, from a sessions answer grouped by project.
    public static func projectsWithSessions(_ sessions: JSONValue) -> Set<String> {
        let groups: [JSONValue] = sessions[path: "groups"]?.array ?? []
        var ids: Set<String> = []
        for g in groups {
            let byDay: [JSONValue] = g[path: "series"]?[path: "sum(session)"]?.array ?? []
            var total: Double = 0
            if let sum = g[path: "totals"]?[path: "sum(session)"]?.number {
                total = sum
            } else {
                for n in byDay { total += n.number ?? 0 }
            }
            if total > 0, let project = id(g[path: "by"]?[path: "project"]) { ids.insert(project) }
        }
        return ids
    }

    /// The issues to keep: app problems of projects with sessions, every uptime issue, cron issues when asked for. A
    /// project that only reports errors (scripts, background jobs) has no sessions, so it never shows. When no project
    /// has sessions at all, release health isn't in use and nothing can be told apart: all projects stay.
    public static func pick(app: [JSONValue], monitors: [JSONValue], withSessions: Set<String>, includeCron: Bool) -> [JSONValue] {
        var seen: Set<String> = []
        func once(_ i: JSONValue) -> Bool { id(i[path: "id"]).map { seen.insert($0).inserted } ?? false }
        let up = monitors.filter { (isUptime($0) || (includeCron && isCron($0))) && once($0) }
        let problems = app.filter { i in
            guard !isUptime(i), !isCron(i) else { return false }
            let project = id(i[path: "project.id"])
            return (withSessions.isEmpty || project.map(withSessions.contains) ?? true) && once(i)
        }
        return up + problems
    }

    /// Issue id -> [{release, count, users, last_seen}] from the events table; nil when the page is full, because a
    /// version that isn't listed could then be a released one.
    public static func releases(_ body: JSONValue) -> [String: [JSONValue]]? {
        guard let rows = body[path: "data"]?.array, rows.count < 100 else { return nil }
        var out: [String: [JSONValue]] = [:]
        for case .object(let r) in rows {
            guard let issue = id(r["issue.id"]), let count = r["count()"]?.number else { return nil }
            var o: [String: JSONValue] = ["release": .string(String((r["release"]?.string ?? "").prefix(120))), "count": .number(count)]
            if let u = r["count_unique(user)"]?.number { o["users"] = .number(u) }
            if let t = r["max(timestamp)"]?.string { o["last_seen"] = .string(t) }
            out[issue, default: []].append(.object(o))
        }
        return out
    }
}
