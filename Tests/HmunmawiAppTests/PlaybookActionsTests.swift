import Foundation
@testable import HmunmawiCore
import Testing
@testable import HmunmawiApp

@Suite struct PlaybookActionsTests {
    @MainActor @Test func indiaStoreActionStaysEnglish() {
        let action = Playbook.storePageAction(countryCode: "IN", countryName: "India", app: "Presence")
        #expect(!action.localizedCaseInsensitiveContains("localise the first"))
        #expect(!action.localizedCaseInsensitiveContains("localize the first"))
        #expect(action.localizedCaseInsensitiveContains("do not add Hindi"))
        #expect(action.localizedCaseInsensitiveContains("english-only") || action.localizedCaseInsensitiveContains("English"))
        let japan = Playbook.storePageAction(countryCode: "JP", countryName: "Japan", app: "Presence")
        #expect(japan.localizedCaseInsensitiveContains("Japan"))
    }

    @Test func timelineNeverInventsAStatusOrPR() {
        #expect(PlaybookTimeline.line(phase: "suggested", plannedDate: nil, events: []) == "No activity recorded yet")
        #expect(PlaybookTimeline.shortDateTime("") == nil)
        #expect(PlaybookTimeline.shortDateTime("not-a-date") == nil)
        let drafted = PlaybookEvent(at: "2026-12-01T11:40:00Z", text: "Drafted title", wait: nil, waitLabel: nil, until: nil, pr: nil)
        let line = PlaybookTimeline.line(phase: "inProgress", plannedDate: nil, events: [drafted])
        #expect(line.contains("Drafted title"))
        #expect(!line.localizedCaseInsensitiveContains("checks running"))
        #expect(!line.contains("PR #"))
        let withPR = PlaybookEvent(at: "2026-12-01T11:40:00Z", text: "Opened a site change", wait: PlaybookWait.sitePR.rawValue,
                                   waitLabel: nil, until: nil, pr: "97")
        let prLine = PlaybookTimeline.line(phase: "inProgress", plannedDate: nil, events: [withPR])
        #expect(prLine.contains("PR #97"))
        #expect(!prLine.contains("Waiting on site PR checks"))
        let waiterOnly = PlaybookEvent(at: "2026-12-01T12:42:39Z",
                                       text: "Claude Team weekly limit until Thu 3 Dec 15:30 IST",
                                       wait: PlaybookWait.claudeWeekly.rawValue,
                                       waitLabel: "Waiting on the Claude Team weekly limit",
                                       until: "Thu 3 Dec 15:30 IST", pr: nil)
        let done = PlaybookEvent(at: "2026-12-01T12:32:47Z",
                                 text: "Requested a title and description rewrite through seo_title_fix.py",
                                 wait: PlaybookWait.macJob.rawValue,
                                 waitLabel: "Waiting on a local Mac job", until: nil, pr: nil)
        let mixed = PlaybookTimeline.line(phase: "inProgress", plannedDate: nil, events: [done, waiterOnly])
        #expect(mixed.contains("Requested a title and description rewrite"))
        #expect(!mixed.contains("Waiting on a local Mac job"))
        #expect(!mixed.contains("Claude Team weekly limit"))
        #expect(!PlaybookMode.isAdviceOnly(.pageTitle))
        #expect(PlaybookMode.isAdviceOnly(.storePage))
    }

    @Test func waitLineNamesTheBlockerAndResetTime() {
        #expect(PlaybookWait.macJob.line(until: nil) == "Waiting on a local Mac job")
        #expect(PlaybookWait.claudeWeekly.line(until: "Thu 15:30 IST") == "Waiting on the Claude Team weekly limit (resets Thu 15:30 IST)")
        #expect(PlaybookWait.claudeSession.line(until: "today 18:00 IST") == "Waiting on the Claude Team session limit (resets today 18:00 IST)")
        #expect(PlaybookWait.aiCredit.line(until: nil) == "Waiting on the cloud AI/credit job")
        #expect(PlaybookWait.googleLag.line(until: "16 Nov 2026") == "Waiting on Google data lag (data through 16 Nov 2026)")
        #expect(PlaybookWait.ownerApple.line(until: nil) == "Waiting on your yes for Apple")
        var action = PlaybookAction(id: "s1", kind: "pageTitle", phase: "inProgress", plannedDate: nil,
                                    wait: nil, waitUntil: nil, timeline: "No activity recorded yet",
                                    note: nil, deferred: nil, needsOK: false, submitted: false, pr: nil, activity: [])
        #expect(action.waitLine == nil)
        action.wait = PlaybookWait.macJob.rawValue
        #expect(action.waitLine == "Waiting on a local Mac job")
        #expect(action.phaseLabel == "In progress")
        action.phase = "verified"
        #expect(action.phaseLabel == "Done (verified live)")
        action.phase = "planned"
        action.plannedDate = "2026-12-08"
        #expect(action.phaseLabel.contains("8 Dec") || action.phaseLabel.contains("Dec 8") || action.phaseLabel.contains("2026-12-08"))
    }

    @MainActor @Test func markingLiveDoesNotClaimVerified() throws {
        let store = PlaybookActionStore()
        store.recordManual(id: "page|example|/guide", kind: .pageTitle, choice: "live", date: nil, note: "")
        let action = try #require(store.action(for: "page|example|/guide"))
        #expect(action.phase != "verified")
        #expect(action.phaseLabel != "Done (verified live)")
        #expect(!action.timeline.localizedCaseInsensitiveContains("Done (verified live)"))
        #expect(action.timeline.contains("not verified") || action.timeline.contains("has not verified"))
        #expect(action.wait == PlaybookWait.googleLag.rawValue)
        store.recordManual(id: "s2", kind: .pageTitle, choice: "scheduled", date: "2026-12-08", note: "")
        let planned = try #require(store.action(for: "s2"))
        #expect(planned.phase == "planned")
        #expect(planned.plannedDate == "2026-12-08")
        store.recordManual(id: "s3", kind: .channel, choice: "outside", date: nil, note: "Posted the video myself")
        let outside = try #require(store.action(for: "s3"))
        #expect(outside.timeline.contains("Posted the video myself"))
    }

    @Test func defaultModeIsAutoAndAdsStayAdvice() {
        for kind in Suggestion.Kind.allCases {
            UserDefaults.standard.removeObject(forKey: PlaybookMode.key(kind))
            if PlaybookMode.isAdviceOnly(kind) {
                #expect(PlaybookMode.isAdviceOnly(kind))
                #expect(kind == .ads || kind == .countryPrice || kind == .storePage)
            } else {
                #expect(PlaybookMode.mode(for: kind) == .auto)
            }
        }
        PlaybookMode.set(.ask, for: .pageTitle)
        #expect(PlaybookMode.mode(for: .pageTitle) == .ask)
        UserDefaults.standard.removeObject(forKey: PlaybookMode.key(.pageTitle))
        #expect(PlaybookMode.mode(for: .pageTitle) == .auto)
    }

    @MainActor @Test func leftoverStoreDraftDowngradesToAdvice() throws {
        let leftover = PlaybookAction(
            id: "store|Presence|IN", kind: Suggestion.Kind.storePage.rawValue, phase: "inProgress",
            plannedDate: nil, wait: PlaybookWait.ownerApple.rawValue, waitUntil: nil,
            timeline: "Waiting on your yes for Apple", note: "old draft", deferred: nil,
            needsOK: true, submitted: false, pr: nil, activity: [])
        PlaybookActionStore.shared.apply(leftover)
        PlaybookActionStore.shared.downgradeStoreAdvice()
        let got = try #require(PlaybookActionStore.shared.action(for: leftover.id))
        #expect(got.phase == "advice")
        #expect(!got.needsOK)
        #expect(got.wait == nil)
        #expect(PlaybookMode.isAdviceOnly(.storePage))
    }

    @Test func playbookJobsAreCriticalAndNamedClearly() {
        func job(_ kind: String, payload: JSONValue = .object([:])) -> Job {
            Job(id: 1, kind: kind, resource: "playbook", priority: 3, state: .waitingApproval,
                attempts: 0, maxAttempts: 1, runAfter: 0, payload: payload)
        }
        #expect(AppModel.isCriticalWaiting(job("playbook.act")))
        #expect(!AppModel.isCriticalWaiting(job("playbook.asc-review")))
        #expect(JobText.title(job("playbook.asc-review", payload: .object(["app": .string("Presence")])))
                    == "A Presence App Store suggestion — Hmunmawi does not draft or submit this")
        let reviewed = job("playbook.asc-review", payload: .object(["app": .string("Presence"), "suggestion_id": .string("store|Presence|IN")]))
        #expect(JobText.detail(reviewed, event: nil, ruleName: nil).contains("information only"))
        #expect(JobText.detail(reviewed, event: nil, ruleName: nil).contains("not written to App Store Connect"))
        #expect(!JobText.detail(reviewed, event: nil, ruleName: nil).contains("Approve"))
        #expect(!JobText.detail(reviewed, event: nil, ruleName: nil).contains("Started by hand"))
        #expect(JobText.title(job("playbook.act", payload: .object(["title": .string("Rewrite a page title")])))
                == "Start this Next step: Rewrite a page title")
        let shield = Job(id: 2, kind: "agent.request", resource: "agent", priority: 3, state: .waitingApproval,
                         attempts: 0, maxAttempts: 1, runAfter: 0,
                         payload: .object([
                            "command": .string("shield-fix"),
                            "agent": .string("Rejection Shield"),
                            "reason": .string("Presence 1.5 is in Prepare for Submission"),
                            "summary": .string("Rejection Shield: prepare build for Presence 1.5"),
                            "args": .object(["app": .string("Presence"), "item": .string("build"),
                                             "version_id": .string("f2d38a3f-9502-47c7-8334-acb6c6177812")])
                         ]))
        #expect(JobText.detail(shield, event: nil, ruleName: nil) == "Presence 1.5 is in Prepare for Submission")
        #expect(!JobText.detail(shield, event: nil, ruleName: nil).contains("Started by hand"))
    }

    @MainActor @Test func pageTitleActionDoesNotAskYouToMarkItDone() {
        #expect(Playbook.pageTitleAction.contains("Clicks are compared 14 days after the new title is live."))
        #expect(!Playbook.pageTitleAction.contains("Mark Done"))
    }
}
