import Foundation
import Testing
@testable import HmunmawiCore

/// One crash-free rule for every screen. The first test is the real case that made the health card read
/// "1 needs fixing · Crash-free 60.4%": one TestFlight tester's relaunch loop on 11 Dec 2026.
@Suite struct CrashFreeTests {
    /// 12 Dec 2026 10:00 UTC: 11 Dec is the newest complete day.
    let now = Date(timeIntervalSince1970: 1_797_069_600)
    var nowMs: Millis { Millis(now.timeIntervalSince1970 * 1000) }

    func crash(_ id: Int64, _ app: String, day: String, sessions: Double, crashed: Double, users: Double? = nil, crashedUsers: Double? = nil,
               source: String = "sentry", arrivedAfter: Millis = 0) -> StoredEvent {
        var p: [String: JSONValue] = ["day": .string(day), "sessions": .number(sessions), "crashed": .number(crashed),
                                      "crash_free_rate": .number((1 - crashed / sessions) * 100)]
        if let users { p["users"] = .number(users) }
        if let crashedUsers { p["crashed_users"] = .number(crashedUsers) }
        let end = Millis(ISO8601DateFormatter().date(from: day + "T23:59:59Z")!.timeIntervalSince1970 * 1000)
        return StoredEvent(id: id, source: source, kind: "crash.daily", app: app, payload: .object(p), occurredAt: end + arrivedAfter)
    }

    /// A normal week: every day clean.
    func cleanWeek(_ app: String, sessions: Double, firstID: Int64) -> [StoredEvent] {
        (5...11).enumerated().map { i, d in crash(firstID + Int64(i), app, day: "2026-12-\(String(format: "%02d", d))", sessions: sessions, crashed: 0) }
    }

    @Test func oneTestFlightLoopIsNeverAProblemOnceProductionOnlyIsRead() {
        // After the add-on change: 11 Dec for Body Vitals is production only (76 sessions, 1 crashed, 1 person).
        var events = cleanWeek("Body Vitals", sessions: 80, firstID: 1)
        events.append(crash(100, "Body Vitals", day: "2026-12-11", sessions: 76, crashed: 1, users: 31, crashedUsers: 1, arrivedAfter: 5))
        events += cleanWeek("Presence", sessions: 15, firstID: 200) + cleanWeek("RepSquad", sessions: 10, firstID: 300)
        let apps = CrashFree.apps(events, now: now)
        #expect(apps.allSatisfy { !$0.needsFixing })
        #expect((CrashFree.overall(events, now: now) ?? 0) > 99)
    }

    @Test func theOldMixedRowStillCannotTurnTheCardRedBecauseTheNewestRowOfADayWins() {
        // The early row (TestFlight mixed in: 149 sessions, 59 crashed) is replaced by the later production re-read.
        var events = cleanWeek("Body Vitals", sessions: 80, firstID: 1).filter { $0.id != 7 }
        events.append(crash(50, "Body Vitals", day: "2026-12-11", sessions: 149, crashed: 59, users: 2, crashedUsers: 1))
        events.append(crash(51, "Body Vitals", day: "2026-12-11", sessions: 76, crashed: 1, users: 31, crashedUsers: 1, arrivedAfter: 1))
        let body = CrashFree.apps(events, now: now).first { $0.app == "Body Vitals" }!
        #expect(body.sessions == 80 * 6 + 76)
        #expect(body.crashed == 1)
        #expect(!body.needsFixing)
    }

    @Test func evenTheMixedRowAloneIsOnePersonNotAProblem() {
        // If TestFlight is switched on and one tester loops: 59 crashed sessions, but 1 person.
        var events = cleanWeek("Body Vitals", sessions: 80, firstID: 1).filter { $0.id != 7 }
        events.append(crash(50, "Body Vitals", day: "2026-12-11", sessions: 149, crashed: 59, users: 2, crashedUsers: 1))
        let body = CrashFree.apps(events, now: now).first!
        #expect(body.percent < CrashFree.thresholdPercent)
        #expect(body.crashedPeople == 1)
        #expect(!body.needsFixing)
        #expect(body.isNote)   // shown as a note, never red
    }

    @Test func aRealDropAffectingSeveralPeopleNeedsFixing() {
        var events = cleanWeek("Body Vitals", sessions: 80, firstID: 1).filter { $0.id != 7 }
        events.append(crash(50, "Body Vitals", day: "2026-12-11", sessions: 90, crashed: 12, users: 40, crashedUsers: 6))
        let body = CrashFree.apps(events, now: now).first!
        #expect(body.needsFixing)
    }

    @Test func oneCrashInAHugeNumberOfSessionsIsNotAProblem() {
        var events = cleanWeek("Body Vitals", sessions: 500, firstID: 1).filter { $0.id != 7 }
        events.append(crash(50, "Body Vitals", day: "2026-12-11", sessions: 500, crashed: 1))
        #expect(!CrashFree.apps(events, now: now).first!.needsFixing)
    }

    @Test func tooFewSessionsAreTooFewToCallARate() {
        // 15 sessions a week with 3 crashed is 80%, but 15 sessions is not enough to call it.
        let events = [crash(1, "Presence", day: "2026-12-11", sessions: 15, crashed: 3, users: 5, crashedUsers: 3)]
        let a = CrashFree.apps(events, now: now).first!
        #expect(!a.needsFixing)
        #expect(a.isNote)
    }

    @Test func todayIsStillFillingUpAndOldDaysFallOut() {
        let events = [crash(1, "A", day: "2026-12-12", sessions: 100, crashed: 50),       // today: skipped
                      crash(2, "A", day: "2026-12-03", sessions: 100, crashed: 50),       // 9 days ago: outside the 7 days
                      crash(3, "A", day: "2026-12-10", sessions: 100, crashed: 0)]
        let a = CrashFree.apps(events, now: now)
        #expect(a.count == 1)
        #expect(a[0].sessions == 100 && a[0].crashed == 0)
    }

    @Test func withoutPeopleAtLeastTwoCrashedSessionsAreNeeded() {
        let one = [crash(1, "A", day: "2026-12-11", sessions: 40, crashed: 1)]    // 97.5%, one crash, no people given
        #expect(!CrashFree.apps(one, now: now)[0].needsFixing)
        let two = [crash(1, "A", day: "2026-12-11", sessions: 40, crashed: 2)]    // 95%, two crashes
        #expect(CrashFree.apps(two, now: now)[0].needsFixing)
    }

    @Test func theTrendIsOnePointPerCompleteDayAndOverallIsWeighted() {
        let events = [crash(1, "A", day: "2026-12-10", sessions: 100, crashed: 0), crash(2, "B", day: "2026-12-10", sessions: 100, crashed: 2),
                      crash(3, "A", day: "2026-12-11", sessions: 100, crashed: 0)]
        let t = CrashFree.trend(events, now: now)
        #expect(t.map(\.day) == ["2026-12-10", "2026-12-11"])
        #expect(abs(t[0].percent - 99.0) < 0.001)
        #expect(abs((CrashFree.overall(events, now: now) ?? 0) - (1 - 2.0 / 300) * 100) < 0.001)
    }

    @Test func todayCardShowsNoCrashWorryForALoneTesterButShowsARealOne() {
        // Today's worry line uses the same rule.
        #expect(!CrashFree.apps([crash(1, "Body Vitals", day: "2026-12-11", sessions: 149, crashed: 59, users: 2, crashedUsers: 1)], now: now)[0].needsFixing)
        #expect(CrashFree.apps([crash(1, "Body Vitals", day: "2026-12-11", sessions: 149, crashed: 59, users: 30, crashedUsers: 12)], now: now)[0].needsFixing)
    }
}
