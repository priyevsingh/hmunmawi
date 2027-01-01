import Foundation
import HmunmawiPluginKit
import Testing
@testable import HmunmawiCore

/// Only builds people could have from the App Store count in crash figures and open problems.
@Suite struct ReleaseEvidenceTests {
    static func at(_ s: String) -> Millis { Millis(ISO8601DateFormatter().date(from: s)!.timeIntervalSince1970 * 1000) }
    let now = at("2026-06-11T10:00:00Z")
    static let full = "Tide Clock: Sea Times"

    func ev(_ id: Int64, _ kind: String, _ app: String, _ at: String, _ p: [String: JSONValue], source: String = "appstoreconnect") -> StoredEvent {
        StoredEvent(id: id, source: source, kind: kind, app: app, payload: .object(p), occurredAt: Self.at(at))
    }
    func versions(_ at: String, _ list: [(String, String)], app: String = full, appID: String = "1") -> StoredEvent {
        ev(1, "versions.snapshot", app, at, ["app_id": .string(appID), "versions": .array(list.map { .object(["version": .string($0.0), "state": .string($0.1)]) })])
    }
    func reading(_ at: String, live: String?, next: String? = nil, state: String? = nil, app: String = full) -> StoredEvent {
        var p: [String: JSONValue] = ["live": .bool(live != nil)]
        if let live { p["live_version"] = .string(live) }
        if let next { p["version"] = .string(next) }
        if let state { p["state"] = .string(state) }
        return ev(2, "release.snapshot", app, at, p)
    }
    func stage(_ at: String, _ version: String, _ state: String) -> StoredEvent {
        ev(3, "release.stage", Self.full, at, ["version": .string(version), "state": .string(state)])
    }
    /// (release, sessions, crashed, people who crashed)
    func crash(_ day: String, _ rows: [(String, Double, Double, Double)], environments: String = "production", app: String = "Tide Clock") -> StoredEvent {
        let s = rows.reduce(0) { $0 + $1.1 }, c = rows.reduce(0) { $0 + $1.2 }
        return ev(9, "crash.daily", app, day + "T23:59:59Z", [
            "day": .string(day), "sessions": .number(s), "crashed": .number(c), "crash_free_rate": .number((1 - c / s) * 100),
            "users": .number(8), "crashed_users": .number(rows.reduce(0) { $0 + $1.3 }), "environments": .string(environments),
            "releases": .array(rows.map { .object(["release": .string($0.0), "sessions": .number($0.1), "crashed": .number($0.2),
                                                   "users": .number(3), "crashed_users": .number($0.3)]) })], source: "sentry")
    }
    func scope(_ facts: [StoredEvent], _ row: StoredEvent, now n: Millis? = nil) -> JSONValue {
        var e = ReleaseEvidence(); e.absorb(facts); e.absorb([row])
        return e.scoped([row], now: n ?? now).events[0].payload
    }
    let released = [("2.1", "WAITING_FOR_REVIEW"), ("2.0", "READY_FOR_DISTRIBUTION")]

    @Test func aTestRunBeforeTheReleaseDoesNotCount() {
        let row = crash("2026-06-10", [("clock@2.0+20", 11, 0, 0), ("clock@2.1+23", 21, 18, 1), ("clock@2.1+22", 7, 1, 1)])
        let p = scope([versions("2026-06-09T08:00:00Z", released), reading("2026-06-11T09:00:00Z", live: "2.0", next: "2.1", state: "WAITING_FOR_REVIEW")], row)
        #expect(p[path: "sessions"]?.number == 11 && p[path: "crashed"]?.number == 0 && p[path: "crashed_users"]?.number == 0)
        #expect(p[path: "crash_free_rate"]?.number == 100)
        #expect(p[path: "releases"]?.array?.count == 1)
        #expect(p[path: "unreleased_sessions"]?.number == 28 && p[path: "unreleased_crashed"]?.number == 19)
    }

    @Test func afterTheReleaseTheEarlierDaysStayOutAndTheReleaseDayCounts() {
        let facts = [versions("2026-06-11T04:30:00Z", [("2.1", "READY_FOR_DISTRIBUTION"), ("2.0", "READY_FOR_DISTRIBUTION")]),
                     stage("2026-06-10T03:56:00Z", "2.1", "IN_REVIEW"), stage("2026-06-10T03:58:00Z", "2.1", "READY_FOR_DISTRIBUTION"),
                     reading("2026-06-11T09:00:00Z", live: "2.1")]
        #expect(scope(facts, crash("2026-06-09", [("clock@2.1+23", 9, 6, 1), ("clock@2.0+20", 50, 1, 1)]))[path: "crashed"]?.number == 1)
        #expect(scope(facts, crash("2026-06-10", [("clock@2.1+23", 9, 6, 1), ("clock@2.0+20", 50, 1, 1)]))[path: "crashed"]?.number == 7)
    }

    @Test func aVersionAppStoreConnectDoesNotHaveYetIsLeftOutOnlyWhenTheNumbersMatch() {
        let facts = [versions("2026-06-01T08:00:00Z", [("2.0", "READY_FOR_DISTRIBUTION")]), reading("2026-06-11T09:00:00Z", live: "2.0")]
        #expect(scope(facts, crash("2026-06-10", [("clock@2.0+20", 50, 1, 1), ("clock@2.2+30", 9, 6, 1)]))[path: "crashed"]?.number == 1)
        // This app's crash reporter counts differently from the App Store ("5.0"): nothing is known, all of it counts.
        #expect(scope(facts, crash("2026-06-10", [("clock@5.0+20", 50, 1, 1), ("clock@5.1+30", 9, 6, 1)]))[path: "crashed"]?.number == 7)
        // Older than the live one: an old release, never a test run.
        #expect(scope(facts, crash("2026-06-10", [("clock@2.0+20", 50, 0, 0), ("clock@1.5+9", 9, 6, 1)]))[path: "crashed"]?.number == 6)
    }

    @Test func anythingUnknownCounts() {
        let row = crash("2026-06-10", [("clock@2.0+20", 11, 0, 0), ("clock@2.1+23", 21, 18, 1)])
        let list = versions("2026-06-09T08:00:00Z", released), fresh = reading("2026-06-11T09:00:00Z", live: "2.0", next: "2.1", state: "IN_REVIEW")
        func crashed(_ facts: [StoredEvent], _ r: StoredEvent? = nil) -> Double? { scope(facts, r ?? row)[path: "crashed"]?.number }
        #expect(crashed([list, fresh]) == 0)                                                   // the control
        #expect(crashed([]) == 18)                                                            // no App Store connection
        #expect(crashed([fresh]) == 18)                                                       // version list never read
        #expect(crashed([list, reading("2026-06-10T20:00:00Z", live: "2.0", next: "2.1", state: "IN_REVIEW")]) == 18)   // last reading before the day ended, long ago
        #expect(crashed([list, reading("2026-06-11T09:00:00Z", live: "2.0", next: "2.1", state: "PROCESSING_FOR_DISTRIBUTION")]) == 18)
        #expect(crashed([list, fresh, versions("2026-06-09T08:00:00Z", released, app: "Tide Clock: Mac", appID: "2")]) == 18)   // two apps, one name
        #expect(crashed([versions("2026-06-09T08:00:00Z", released + [("2.1", "READY_FOR_DISTRIBUTION")]), fresh]) == 18)       // already out on another platform
        #expect(crashed([list, fresh], crash("2026-06-10", [("clock@2.0+20", 11, 0, 0), ("clock@2.1-beta+23", 21, 18, 1)])) == 18)
        #expect(crashed([list, fresh], crash("2026-06-10", [("other@2.1+23", 21, 18, 1)], app: "Another App")) == 18)
        // TestFlight asked for: those builds are never on the App Store, so nothing is taken out.
        #expect(crashed([list, fresh], crash("2026-06-10", [("clock@2.1+23", 21, 18, 1)], environments: "production+testflight")) == 18)
    }

    @Test func anAppTakenOffSaleIsNotAnUnreleasedApp() {
        let facts = [versions("2026-06-09T08:00:00Z", [("2.0", "DEVELOPER_REMOVED_FROM_SALE")]), reading("2026-06-11T09:00:00Z", live: nil)]
        #expect(scope(facts, crash("2026-06-10", [("clock@2.0+20", 11, 2, 2)]))[path: "crashed"]?.number == 2)
    }

    @Test func beforeTheFirstReleaseNothingCounts() {
        let facts = [versions("2026-06-09T08:00:00Z", [("1.0", "PREPARE_FOR_SUBMISSION")]),
                     reading("2026-06-11T09:00:00Z", live: nil, next: "1.0", state: "PREPARE_FOR_SUBMISSION")]
        let row = crash("2026-06-10", [("clock@1.0.0+20", 11, 2, 2)])
        var e = ReleaseEvidence(); e.absorb(facts)
        let out = e.scoped([row], now: now).events
        #expect(out[0].payload[path: "sessions"]?.number == 0)
        #expect(CrashFree.apps(out, now: Date(timeIntervalSince1970: Double(now) / 1000)).isEmpty)
        #expect(CrashFree.overall(out, now: Date(timeIntervalSince1970: Double(now) / 1000)) == nil)
    }

    @Test func aTestRunIsNotReportedBetweenTwoAppStoreChecksButAStoppedConnectionNeverHidesForLong() {
        let facts = [versions("2026-06-09T08:00:00Z", released), reading("2026-06-10T23:30:00Z", live: "2.0", next: "2.1", state: "IN_REVIEW")]
        let row = crash("2026-06-10", [("clock@2.0+20", 11, 0, 0), ("clock@2.1+23", 21, 18, 1)])
        #expect(scope(facts, row, now: Self.at("2026-06-11T00:40:00Z"))[path: "crashed"]?.number == 0)
        #expect(scope(facts, row, now: Self.at("2026-06-11T04:00:00Z"))[path: "crashed"]?.number == 18)
        // A reading that shows it live ends the benefit of the doubt at once.
        #expect(scope(facts + [reading("2026-06-11T00:30:00Z", live: "2.1")], row, now: Self.at("2026-06-11T00:40:00Z"))[path: "crashed"]?.number == 18)
    }

    @Test func whatWasLearnedSurvivesARestartAndRepeats() throws {
        let facts = [versions("2026-06-09T08:00:00Z", released), reading("2026-06-11T09:00:00Z", live: "2.0", next: "2.1", state: "IN_REVIEW")]
        var e = ReleaseEvidence(); e.absorb(facts)
        var back = try JSONDecoder().decode(ReleaseEvidence.self, from: JSONEncoder().encode(e))
        #expect(back == e)
        back.absorb(facts)
        #expect(back == e)
        // Released later, the stored reading is replaced: the days before stay out.
        back.absorb([reading("2026-06-12T09:00:00Z", live: "2.1")])
        #expect(back.wasUnreleased(app: "Tide Clock", release: "clock@2.1+23", at: Self.at("2026-06-11T00:00:00Z"), now: Self.at("2026-06-20T00:00:00Z")))
        #expect(!back.wasUnreleased(app: "Tide Clock", release: "clock@2.1+23", at: Self.at("2026-06-12T00:00:00Z"), now: Self.at("2026-06-20T00:00:00Z")))
    }

    func issue(_ id: String, category: String = "error", count: Double, _ rows: [(String, Double, String)]) -> JSONValue {
        .object(["id": .string(id), "title": .string("T\(id)"), "project": .string("Tide Clock"), "category": .string(category), "type": .string(category),
                 "count": .number(count), "first_seen": .string("2026-06-01T00:00:00Z"), "last_seen": .string("2026-06-10T22:00:00Z"),
                 "releases": .array(rows.map { .object(["release": .string($0.0), "count": .number($0.1), "last_seen": .string($0.2)]) })])
    }

    @Test func aProblemOnlyInAnUnreleasedVersionIsHeldBackAndAMixedOneCountsItsReleasedPart() {
        let snap = ev(5, "issues.snapshot", "Sentry", "2026-06-11T09:30:00Z", ["environments": .string("production"), "issues": .array([
            issue("1", count: 17, [("clock@2.1+23", 17, "2026-06-10T22:00:00+00:00")]),
            issue("2", count: 19, [("clock@2.1+23", 18, "2026-06-10T22:00:00+00:00"), ("clock@2.0+20", 1, "2026-06-08T08:00:00+00:00")]),
            issue("3", count: 4, [("", 4, "2026-06-10T22:00:00+00:00")]),
            issue("4", category: "uptime", count: 1, []),
        ])], source: "sentry")
        var e = ReleaseEvidence()
        e.absorb([versions("2026-06-09T08:00:00Z", released), reading("2026-06-11T09:00:00Z", live: "2.0", next: "2.1", state: "IN_REVIEW")])
        let (out, mark) = e.scoped([snap], now: now)
        let list = SentryIssues.parse(out[0].payload)
        #expect(list.map(\.id) == ["2", "3", "4"])
        #expect(list[0].count == 1 && list[0].lastSeen == "2026-06-08T08:00:00+00:00")
        #expect(out[0].payload[path: "held_back"]?.array == [.string("1")])
        #expect(!mark.isEmpty)
        // Held back is not "closed in Sentry", and neither is a list that now covers something else.
        let before = ["1": "T1", "2": "T2", "9": "T9"]
        #expect(SentryIssues.diff(previous: before, now: list, stillOpen: ["1"]).closed.map(\.id) == ["9"])
        #expect(SentryIssues.diff(previous: before, now: list, scopeChanged: true).closed.isEmpty)
    }

    // MARK: What the Sentry add-on asks for and keeps

    func raw(_ id: String, _ category: String, type: String = "error", project: String) -> JSONValue {
        .object(["id": .string(id), "title": .string("T"), "issueCategory": .string(category), "issueType": .string(type),
                 "project": .object(["id": .string(project), "slug": .string("p\(project)")])])
    }

    @Test func onlyProjectsWithAppSessionsAndDownWebsitesAreListed() throws {
        let sessions = try JSONValue.parse(#"{"groups":[{"by":{"project":10},"totals":{"sum(session)":40}},{"by":{"project":20},"totals":{"sum(session)":0}},{"by":{"project":30},"series":{"sum(session)":[0,3]}}]}"#)
        let with = SentryScope.projectsWithSessions(sessions)
        #expect(with == ["10", "30"])
        let app = [raw("1", "error", project: "10"), raw("2", "error", project: "20"), raw("3", "error", project: "99")]
        let monitors = [raw("4", "uptime", type: "uptime_domain_failure", project: "20"), raw("5", "outage", type: "uptime_domain_failure", project: "20"),
                        raw("6", "cron", type: "monitor_check_in_failure", project: "20"), raw("7", "performance", type: "slow", project: "10")]
        func ids(cron: Bool, _ s: Set<String>) -> [String] { SentryScope.pick(app: app, monitors: monitors, withSessions: s, includeCron: cron).compactMap { $0[path: "id"]?.string } }
        #expect(ids(cron: false, with) == ["4", "5", "1"])
        #expect(ids(cron: true, with) == ["4", "5", "6", "1"])
        #expect(ids(cron: false, []) == ["4", "5", "1", "2", "3"])   // release health isn't used at all: nothing to tell apart
    }

    @Test func environmentsFollowTheTestFlightSwitchAndMonitorsHaveNone() {
        #expect(SentryScope.issuesQuery(testFlight: false).hasSuffix("&environment=production"))
        #expect(SentryScope.issuesQuery(testFlight: true).hasSuffix("&environment=production&environment=testflight"))
        #expect(SentryScope.releasesQuery(testFlight: false).contains("&environment=production"))
        #expect(!SentryScope.monitorsQuery.contains("environment="))
        for q in [SentryScope.issuesQuery(testFlight: true), SentryScope.monitorsQuery, SentryScope.sessionsQuery, SentryScope.releasesQuery(testFlight: true)] {
            #expect(URL(string: "https://example.com/?" + q) != nil && !q.contains("(") && !q.contains(" "))
        }
    }

    @Test func theVersionsTableIsReadByExactColumnAndAFullPageProvesNothing() throws {
        let body = try JSONValue.parse(#"{"data":[{"issue.id":77,"release":"clock@2.1+23","count()":17,"count_unique(user)":1,"max(timestamp)":"2026-06-10T22:00:00+00:00"},{"issue.id":77,"release":null,"count()":2}]}"#)
        let t = try #require(SentryScope.releases(body)?["77"])
        #expect(t.count == 2 && t[0][path: "release"]?.string == "clock@2.1+23" && t[0][path: "count"]?.number == 17 && t[1][path: "release"]?.string == "")
        let row = JSONValue.object(["issue.id": .number(1), "release": .string("a"), "count()": .number(1)])
        #expect(SentryScope.releases(.object(["data": .array(Array(repeating: row, count: 100))])) == nil)
    }
}
