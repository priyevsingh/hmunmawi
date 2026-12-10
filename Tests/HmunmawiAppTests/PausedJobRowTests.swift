import Foundation
import Testing
@testable import HmunmawiApp

@MainActor @Suite struct PausedJobRowTests {
    private func job(state: String = "off", times: [String] = ["09:30"], days: [String] = []) -> MacAutomations.Job {
        var j = MacAutomations.Job(label: "com.example.nightly", kind: .daily, when: "09:30", days: days, state: state, exitCode: nil, program: nil)
        j.times = times; j.plist = "/tmp/com.example.nightly.plist"; j.log = "/tmp/nightly.log"
        return j
    }

    @Test func aPausedJobKeepsARowWithWhatResumeNeeds() throws {
        let run = try #require(AutomationDay.pausedRun(job(), title: "Nightly", detail: "d", today: "Thu"))
        #expect(run.status == "paused" && run.paused && run.minute == 9 * 60 + 30)
        #expect(run.label == "com.example.nightly" && run.plist == "/tmp/com.example.nightly.plist" && run.log == "/tmp/nightly.log")
        #expect(run.problem == false)                                   // paused is not a failure
    }

    @Test func onlyOffJobsThatRunTodayGetOne() {
        #expect(AutomationDay.pausedRun(job(state: "ok"), title: "t", detail: "", today: "Thu") == nil)
        #expect(AutomationDay.pausedRun(job(times: []), title: "t", detail: "", today: "Thu") == nil)         // no time of day
        #expect(AutomationDay.pausedRun(job(days: ["Mon"]), title: "t", detail: "", today: "Thu") == nil)    // not today
        #expect(AutomationDay.pausedRun(job(times: ["bad"]), title: "t", detail: "", today: "Thu") == nil)
        #expect(AutomationDay.pausedRun(job(days: ["Thu"]), title: "t", detail: "", today: "Thu") != nil)
    }

    @Test func aPausedRowIsLabelledPausedNotDue() throws {
        // Found on the real app 10 Dec 2026: the status had no case of its own, so the row read "Due".
        let run = try #require(AutomationDay.pausedRun(job(), title: "Nightly", detail: "d", today: "Thu"))
        #expect(AutomationDay.state(run, now: 23 * 60, isNext: false).text == "Paused")
        #expect(AutomationDay.state(run, now: 1, isNext: true).text == "Paused")      // not "Next" either
    }
}
