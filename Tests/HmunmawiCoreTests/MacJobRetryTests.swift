import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct MacJobRetryTests {
    @Test func softFailureDetectsSafariBusyAndClosedTab() {
        #expect(MacJobRetry.isSoftSafariFailure("safari_tabs.SafariBusy: another job is using Safari"))
        #expect(MacJobRetry.isSoftSafariFailure("read failed: another job is using Safari; previous x/native.json kept"))
        #expect(MacJobRetry.isSoftSafariFailure("RuntimeError: the X tab was closed while it was read"))
        #expect(MacJobRetry.isSoftSafariFailure("NoTab: the tab we opened is gone"))
        #expect(!MacJobRetry.isSoftSafariFailure("read failed: signed out"))
        #expect(!MacJobRetry.isSoftSafariFailure(""))
        #expect(MacJobRetry.usesSafariLock("com.escapethematrix.x-native-read"))
        #expect(MacJobRetry.usesSafariLock("com.escapethematrix.zoho-mail-watch"))
        #expect(!MacJobRetry.usesSafariLock("com.escapethematrix.venv-guard"))
    }

    @Test func backoffIsOneFiveFifteenThirtyMinutesAndStopsAtNextSlot() {
        let failed = Date(timeIntervalSince1970: 1_000_000)
        #expect(MacJobRetry.delays == [60, 300, 900, 1800])
        let r0 = MacJobRetry.nextRetry(attempts: 0, failedAt: failed, nextSlot: nil, now: failed)
        #expect(r0.date == failed.addingTimeInterval(60) && !r0.exhausted)
        let r1 = MacJobRetry.nextRetry(attempts: 1, failedAt: failed, nextSlot: nil, now: failed)
        #expect(r1.date == failed.addingTimeInterval(300) && !r1.exhausted)
        let r2 = MacJobRetry.nextRetry(attempts: 2, failedAt: failed, nextSlot: nil, now: failed)
        #expect(r2.date == failed.addingTimeInterval(900) && !r2.exhausted)
        let r3 = MacJobRetry.nextRetry(attempts: 3, failedAt: failed, nextSlot: nil, now: failed)
        #expect(r3.date == failed.addingTimeInterval(1800) && !r3.exhausted)
        let r4 = MacJobRetry.nextRetry(attempts: 4, failedAt: failed, nextSlot: nil, now: failed)
        #expect(r4.date == nil && r4.exhausted)

        let slot = failed.addingTimeInterval(120)  // next slot in 2 min: only the 1 min retry fits
        let s0 = MacJobRetry.nextRetry(attempts: 0, failedAt: failed, nextSlot: slot, now: failed)
        #expect(s0.date == failed.addingTimeInterval(60) && !s0.exhausted)
        let s1 = MacJobRetry.nextRetry(attempts: 1, failedAt: failed, nextSlot: slot, now: failed)
        #expect(s1.date == nil && s1.exhausted)
    }

    @Test func recordAndStartRetrySurviveRoundTripAndClearOnSuccess() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let url = FileManager.default.temporaryDirectory.appending(path: "job-retries-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let first = MacJobRetry.record(label: "com.escapethematrix.x-native-read", ok: false, soft: true,
                                       reason: "another job is using Safari", now: now,
                                       nextSlot: now.addingTimeInterval(3600), previous: nil)!
        #expect(first.suppressFailureCard && first.attempts == 0 && first.nextRetryAt == now.addingTimeInterval(60))
        MacJobRetry.save(["com.escapethematrix.x-native-read": first], to: url)
        let loaded = MacJobRetry.load(from: url)
        #expect(loaded["com.escapethematrix.x-native-read"] == first)

        let tooSoon = MacJobRetry.shouldStartRetry(first, now: now.addingTimeInterval(30))
        #expect(!tooSoon.go && tooSoon.state.attempts == 0)
        let go = MacJobRetry.shouldStartRetry(first, now: now.addingTimeInterval(60))
        #expect(go.go && go.state.attempts == 1 && go.state.nextRetryAt == now.addingTimeInterval(300))

        var state = go.state
        for _ in 0..<3 {
            let step = MacJobRetry.shouldStartRetry(state, now: state.nextRetryAt ?? now)
            #expect(step.go)
            state = step.state
        }
        #expect(state.attempts == 4 && state.exhausted && state.nextRetryAt == nil)
        #expect(!state.suppressFailureCard)  // budget used: one notice may be shown
        let done = MacJobRetry.record(label: "com.escapethematrix.x-native-read", ok: true, soft: false,
                                      reason: nil, now: now.addingTimeInterval(2000), nextSlot: nil, previous: state)
        #expect(done == nil)
    }

    @Test func nextSlotFromClockTimesAndEvery() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 5 * 3600 + 1800)!  // IST
        var dc = DateComponents(calendar: cal, timeZone: cal.timeZone, year: 2026, month: 12, day: 1, hour: 17, minute: 40)
        let now = cal.date(from: dc)!
        let next = MacJobRetry.nextSlot(at: "03:50,09:50,15:50,21:50", every: nil, now: now, calendar: cal)
        dc.hour = 21; dc.minute = 50
        #expect(next == cal.date(from: dc))
        // After the last slot, wrap to tomorrow 03:50
        dc.hour = 22; dc.minute = 0
        let evening = cal.date(from: dc)!
        let wrap = MacJobRetry.nextSlot(at: "03:50,09:50,15:50,21:50", every: nil, now: evening, calendar: cal)
        #expect(wrap != nil && cal.component(.day, from: wrap!) == 2 && cal.component(.hour, from: wrap!) == 3)
        #expect(MacJobRetry.parseEvery("5 min") == 300)
        #expect(MacJobRetry.parseEvery("30 min") == 1800)
        let every = MacJobRetry.nextSlot(at: nil, every: "30 min", now: now, calendar: cal)
        #expect(every == now.addingTimeInterval(1800))
    }

    @Test func freshNativeJSONUsesModificationDate() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "native-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "native.json")
        try Data("{}".utf8).write(to: file)
        let now = Date()
        #expect(MacJobRetry.isFresh(url: file, now: now, maxAge: 6 * 3600))
        #expect(!MacJobRetry.isFresh(url: file, now: now.addingTimeInterval(6 * 3600 + 1), maxAge: 6 * 3600))
        #expect(!MacJobRetry.isFresh(url: nil, now: now))
        try? FileManager.default.removeItem(at: dir)
    }
}
