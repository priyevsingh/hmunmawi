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

    @Test func hashStateIsTheThirdFieldNotTheVersionID() {
        let previous = "4.2.0|741a1367-99dd-443a-aa4f-6ef09c2b49e0|IN_REVIEW|187|VALID||"
        #expect(ReleaseStage.state(fromHash: previous) == "IN_REVIEW")
        #expect(ReleaseStage.state(fromHash: "|||187|VALID||") == "")
        #expect(ReleaseStage.state(fromHash: "only-one") == "")
    }

    /// The same mapping is used after a periodic slim poll and after a webhook-triggered re-read:
    /// both produce a `release.snapshot` payload, then `stageEventFields`.
    @Test func stageEventFieldsCoverReviewApprovedAndGoingLiveFromPollAndWebhookSnapshots() {
        let vid = "741a1367-99dd-443a-aa4f-6ef09c2b49e0"
        func upcoming(_ state: String) -> JSONValue {
            .object([
                "version": .string("4.2.0"), "version_id": .string(vid), "state": .string(state),
                "build": .string("187"), "build_processing": .string("VALID"),
            ])
        }
        let inReview = upcoming("IN_REVIEW")
        let afterPrepare = ReleaseStage.stageEventFields(
            release: inReview, previousHash: ReleaseStage.stateHash(upcoming("WAITING_FOR_REVIEW")))
        #expect(afterPrepare?.state == "IN_REVIEW")
        #expect(afterPrepare?.previousState == "WAITING_FOR_REVIEW")
        #expect(afterPrepare?.version == "4.2.0")
        #expect(ReleaseStage.PhoneGroup.group(for: afterPrepare!.state) == .inReview)
        #expect(ReleaseStage.macTitle(app: "Body Vitals", state: afterPrepare!.state, version: "4.2.0")
            .contains("reviewing"))

        for approved in ["PENDING_DEVELOPER_RELEASE", "ACCEPTED"] {
            let fields = ReleaseStage.stageEventFields(
                release: upcoming(approved), previousHash: ReleaseStage.stateHash(inReview))
            #expect(fields?.state == approved, "webhook/poll snapshot for \(approved)")
            #expect(fields?.previousState == "IN_REVIEW")
            #expect(fields?.version == "4.2.0")
            #expect(ReleaseStage.PhoneGroup.group(for: fields!.state) == .approved)
        }

        // Going live: the upcoming version is gone; the snapshot only has live_* fields (plus live_state).
        // This is the 1.7.17 bug: `state` and `version` were empty, previous_state was the version id,
        // and no tpl-release-live rule matched.
        let wentLive: JSONValue = .object([
            "live": .bool(true),
            "live_version": .string("4.2.0"),
            "live_version_id": .string(vid),
            "live_state": .string("READY_FOR_DISTRIBUTION"),
            "build": .string("187"),
            "build_processing": .string("VALID"),
        ])
        let afterApproved = ReleaseStage.stageEventFields(
            release: wentLive, previousHash: ReleaseStage.stateHash(upcoming("PENDING_DEVELOPER_RELEASE")))
        #expect(afterApproved?.state == "READY_FOR_DISTRIBUTION")
        #expect(afterApproved?.previousState == "PENDING_DEVELOPER_RELEASE")
        #expect(afterApproved?.version == "4.2.0")
        #expect(ReleaseStage.PhoneGroup.group(for: afterApproved!.state) == .live)
        #expect(ReleaseStage.macTitle(app: "Body Vitals: Health Widgets", state: afterApproved!.state, version: "4.2.0")
            == "Body Vitals: Health Widgets 4.2.0 is live on the App Store")
        let afterReviewViaWebhook = ReleaseStage.stageEventFields(
            release: wentLive, previousHash: ReleaseStage.stateHash(inReview))
        #expect(afterReviewViaWebhook?.state == "READY_FOR_DISTRIBUTION")
        #expect(afterReviewViaWebhook?.previousState == "IN_REVIEW")
        #expect(ReleaseStage.PhoneGroup.group(for: afterReviewViaWebhook!.state) == .live)

        #expect(ReleaseStage.stageEventFields(release: wentLive, previousHash: ReleaseStage.stateHash(wentLive)) == nil)
    }
}
