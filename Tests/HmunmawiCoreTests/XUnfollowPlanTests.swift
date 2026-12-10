import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct XUnfollowPlanTests {
    /// A Following list, newest follow first: r0 is the newest. Even numbers follow back.
    static func rows(_ n: Int) -> [XUnfollowPlan.Row] { (0..<n).map { .init(handle: "r\($0)", back: $0 % 2 == 0) } }
    struct Seeded: RandomNumberGenerator {   // deterministic
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state }
    }

    @Test func settingsAreValidatedAsTheyAreRead() {
        let s = XUnfollowPlan.settings(["criteria": "random", "random_count": "9999", "per_day": "500", "window": "bad", "protect_recent": "-3", "keep": "@A, b ,", "include_mutuals": "1"])
        #expect(s.criteria == .random && s.randomCount == XUnfollowPlan.maxRandom && s.perDay == XUnfollow.maxPerDay)
        #expect(s.window == XUnfollow.defaultWindow && s.protectRecent == 0 && s.keep == ["a", "b"] && s.includeMutuals)
        let d = XUnfollowPlan.settings(nil)
        #expect(d.criteria == .nonFollowbacks && d.perDay == 10 && d.protectRecent == 50 && !d.includeMutuals)
        #expect(XUnfollowPlan.settings(XUnfollowPlan.params(s)) == s)                       // saves and reads back the same
    }

    @Test func typedNumbersAndWindowsAreChecked() {
        #expect(XUnfollowPlan.problems(perDay: "10", window: "10:00-20:00", randomCount: "25", protectRecent: "50").isEmpty)
        #expect(XUnfollowPlan.problems(perDay: "0", window: "10-20", randomCount: "x", protectRecent: "9999").count == 4)
        #expect(XUnfollowPlan.problems(perDay: "41", window: "10:00-20:00", randomCount: "501", protectRecent: "-1").count == 3)
    }

    @Test func nonFollowbacksNeverTouchTheNewestFollowsOrTheKeepList() {
        var rng = Seeded(state: 1)
        var s = XUnfollowPlan.Settings(); s.protectRecent = 4; s.keep = ["r7"]
        let list = XUnfollowPlan.build(rows: Self.rows(12), settings: s, using: &rng)
        // r0-r3 are the newest 4 (protected); odd numbers don't follow back; r7 is kept.
        #expect(list.map(\.handle) == ["r5", "r9", "r11"])
    }

    @Test func randomModeDrawsTheNumberAskedFromPeopleWhoDontFollowBackUnlessToldOtherwise() {
        var rng = Seeded(state: 7)
        var s = XUnfollowPlan.Settings(); s.criteria = .random; s.randomCount = 3; s.protectRecent = 2
        let a = XUnfollowPlan.build(rows: Self.rows(30), settings: s, using: &rng)
        #expect(a.count == 3)
        #expect(a.allSatisfy { h in let i = Int(h.handle.dropFirst())!; return i % 2 == 1 && i >= 2 })   // no mutuals, no protected
        s.includeMutuals = true; s.randomCount = 500; s.protectRecent = 0
        #expect(XUnfollowPlan.build(rows: Self.rows(30), settings: s, using: &rng).count == 30)         // everyone, capped by who exists
        s.randomCount = 5
        #expect(Set(XUnfollowPlan.build(rows: Self.rows(30), settings: s, using: &rng).map(\.handle)).count == 5)   // no repeats
    }

    @Test func rowsComeFromThePageInOrderWithUnknownTreatedAsFollowBack() throws {
        let json = #"{"users":[{"handle":"a","back":false},{"handle":"B","back":true},{"handle":"a","back":false},{"handle":"c"},{"handle":"bad handle!","back":false}]}"#
        let rows = try #require(XUnfollowPlan.rows(fromFollowing: json))
        #expect(rows.map(\.handle) == ["a", "B", "c"] && rows.map(\.back) == [false, true, true])
        #expect(XUnfollowPlan.rows(fromFollowing: "nope") == nil)
    }

    @Test func statusSaysNotStartedRunningPausedHeldAndComplete() {
        var s = XUnfollow.State()
        #expect(XUnfollowPlan.status(s, on: true, keep: []) == .notStarted)
        XUnfollowPlan.startPlan(&s, list: [.init(handle: "a"), .init(handle: "b")], criteria: .nonFollowbacks, source: "t", now: .now)
        #expect(XUnfollowPlan.status(s, on: true, keep: []) == .running && XUnfollowPlan.status(s, on: false, keep: []) == .paused)
        s.hold = "login"; #expect(XUnfollowPlan.status(s, on: true, keep: []) == .held); s.hold = nil
        s.done.append(.init(handle: "a", key: "@a", at: .now, note: "")); s.skipped.append(.init(handle: "b", key: "@b", at: .now, note: ""))
        #expect(XUnfollowPlan.status(s, on: false, keep: []) == .complete)               // finished reads Complete, even when off
        #expect(XUnfollowPlan.status(s, on: true, keep: []).rawValue == "Complete")
        let p = XUnfollowPlan.progress(s, keep: []); #expect(p.done == 1 && p.skipped == 1 && p.left == 0 && p.fraction == 1)
    }

    @Test func completionIsStampedOnceAndClearedByANewPlan() {
        var s = XUnfollow.State(); let now = Date(timeIntervalSince1970: 1_800_000_000)
        XUnfollowPlan.startPlan(&s, list: [.init(handle: "a")], criteria: .random, source: "t", now: now)
        #expect(!XUnfollowPlan.updateCompletion(&s, keep: [], now: now) && s.completedAt == nil)
        s.done.append(.init(handle: "a", key: "@a", at: now, note: ""))
        #expect(XUnfollowPlan.updateCompletion(&s, keep: [], now: now) && s.completedAt == now)
        #expect(!XUnfollowPlan.updateCompletion(&s, keep: [], now: now.addingTimeInterval(60)) && s.completedAt == now)
        XUnfollowPlan.startPlan(&s, list: [.init(handle: "z")], criteria: .nonFollowbacks, source: "t", now: now)
        #expect(s.completedAt == nil && s.criteria == "non-followbacks" && s.done.count == 1)    // history is kept
    }

    @Test func nextUpIsTheFrontOfTheListWithoutKeeps() {
        var s = XUnfollow.State()
        XUnfollowPlan.startPlan(&s, list: ["a", "b", "c", "d"].map { .init(handle: $0) }, criteria: .nonFollowbacks, source: "t", now: .now)
        s.done.append(.init(handle: "a", key: "@a", at: .now, note: ""))
        #expect(XUnfollowPlan.nextUp(s, keep: ["c"], count: 5).map(\.handle) == ["b", "d"])
        #expect(XUnfollowPlan.nextUp(s, keep: [], count: 0).isEmpty)
    }

    @Test func importTakesDoneAndSkippedByHandleAndRetriesTechnicalFailures() throws {
        let doc: [String: Any] = ["safari_daily": [
            "done": [["handle": "Old1", "id": "11", "at": "2026-12-09 19:45:18 IST", "note": "button now says Follow"], ["handle": "old2"]],
            "skipped": [
                ["handle": "gone", "note": "already not following"],
                ["handle": "mutual", "note": "now follows you (mutual) - kept"],
                ["handle": "flaky", "note": "failed 2 times, skipped: could not open tab: etm-osa failed: TimeoutExpired"],
                ["handle": "slow", "note": "failed 2 times, skipped: profile did not load (no name/button)"]]]]
        var s = XUnfollow.State()
        let r = XUnfollowPlan.importProgress(doc, into: &s)
        #expect(r.done == 2 && r.skipped == 2)
        #expect(s.handled == ["@old1", "@old2", "@gone", "@mutual"])
        #expect(try #require(s.done.first).at < Date(timeIntervalSince1970: 1_800_000_000))      // the old date was read
        // Again: nothing is added twice. A plain list of handles also works.
        #expect(XUnfollowPlan.importProgress(doc, into: &s) == (0, 0))
        var t = XUnfollow.State()
        #expect(XUnfollowPlan.importProgress(["a", "b", "bad handle!"], into: &t).done == 2)
        // An imported account is never offered again, even though the new list has no ids.
        XUnfollowPlan.startPlan(&s, list: ["Old1", "fresh"].map { .init(handle: $0) }, criteria: .nonFollowbacks, source: "t", now: .now)
        #expect(XUnfollow.remaining(s, keep: []).map(\.handle) == ["fresh"])
    }
}
