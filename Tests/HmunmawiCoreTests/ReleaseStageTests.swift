import Foundation
import Testing
import HmunmawiProtocol
@testable import HmunmawiCore

struct ReleaseStageTests {
    @Test func stateHashIgnoresCheckTimeAndChangesWhenTheBuildMoves() {
        let a: JSONValue = .object(["version": .string("4.2.0"), "state": .string("PREPARE_FOR_SUBMISSION"), "build": .string("186")])
        let b: JSONValue = .object(["version": .string("4.2.0"), "state": .string("PREPARE_FOR_SUBMISSION"), "build": .string("187")])
        let same: JSONValue = .object(["version": .string("4.2.0"), "state": .string("PREPARE_FOR_SUBMISSION"), "build": .string("186"), "checked": .string("later")])
        #expect(ReleaseStage.stateHash(a) == ReleaseStage.stateHash(same))
        #expect(ReleaseStage.stateHash(a) != ReleaseStage.stateHash(b))
    }

    @Test func movingIncludesProcessingReviewAndAFreshUpload() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ReleaseStage.isMoving(state: "IN_REVIEW", buildProcessing: "VALID", uploaded: nil, now: now))
        #expect(ReleaseStage.isMoving(state: "PREPARE_FOR_SUBMISSION", buildProcessing: "PROCESSING", uploaded: nil, now: now))
        #expect(ReleaseStage.isMoving(state: "PREPARE_FOR_SUBMISSION", buildProcessing: "VALID",
                                      uploaded: now.addingTimeInterval(-60), now: now))
        #expect(!ReleaseStage.isMoving(state: "PREPARE_FOR_SUBMISSION", buildProcessing: "VALID",
                                       uploaded: now.addingTimeInterval(-10 * 3600), now: now))
    }

    @Test func slimIntervalsMatchTheVerifiedCadence() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ReleaseStage.slimDue(lastAt: now.addingTimeInterval(-30), mode: .moving, tight: false, now: now) == false)
        #expect(ReleaseStage.slimDue(lastAt: now.addingTimeInterval(-60), mode: .moving, tight: false, now: now))
        #expect(ReleaseStage.slimDue(lastAt: now.addingTimeInterval(-90), mode: .moving, tight: true, now: now) == false)
        #expect(ReleaseStage.slimDue(lastAt: now.addingTimeInterval(-120), mode: .moving, tight: true, now: now))
        #expect(ReleaseStage.SlimMode.parked.interval == 3 * 3600)
        #expect(ReleaseStage.SlimMode.active.interval == 15 * 60)
    }

    @Test func checkedCaptionSeparatesAStaleReadFromAFreshOne() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = ReleaseStage.checkedCaption(at: now.addingTimeInterval(-90), moving: true, parked: false, now: now)
        #expect(fresh.hasPrefix("Checked "))
        #expect(!fresh.contains("Couldn't refresh"))
        let stale = ReleaseStage.checkedCaption(at: now.addingTimeInterval(-20 * 60), moving: true, parked: false, now: now)
        #expect(stale.hasPrefix("Couldn't refresh"))
        #expect(stale.contains("last checked"))
    }

    @Test func phoneGroupsCoverTheStatesThePlanPromised() {
        #expect(ReleaseStage.PhoneGroup.inReview.states == ["IN_REVIEW"])
        #expect(ReleaseStage.PhoneGroup.group(for: "WAITING_FOR_REVIEW")?.phoneOnByDefault == false)
        #expect(ReleaseStage.PhoneGroup.group(for: "READY_FOR_DISTRIBUTION")?.phoneOnByDefault == true)
        let rules = StageAlertPrefs.rules(imessage: true, ntfy: true)
        #expect(rules.map(\.id) == ReleaseStage.PhoneGroup.allCases.map(\.ruleID))
        #expect(rules.first { $0.id == "tpl-release-waiting" }?.enabled == false)
        #expect(rules.first { $0.id == "tpl-release-inReview" }?.enabled == true)
    }
}
