import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct ConnectionAuditTests {
    @Test func newerHttpSupersedesPollFailed() {
        let fail = AuditEntry(id: 2, at: 2000, actor: "posthog", action: "plugin.poll_failed",
                              subject: nil, detail: .object(["error": .string("keychain: unreadable")]))
        let ok = AuditEntry(id: 1, at: 3000, actor: "posthog", action: "plugin.http", subject: "us.posthog.com", detail: .null)
        let d = ConnectionAudit.display(audit: [ok, fail], actor: "posthog", approved: true, missing: false)
        #expect(d.tone == .good)
        #expect(d.label == "Connected")
    }

    @Test func staleFailureStillShowsWhenNewest() {
        let fail = AuditEntry(id: 2, at: 3000, actor: "posthog", action: "plugin.poll_failed",
                              subject: nil, detail: .object(["error": .string("posthog_failed: timeout")]))
        let ok = AuditEntry(id: 1, at: 2000, actor: "posthog", action: "plugin.http", subject: "x", detail: .null)
        let d = ConnectionAudit.display(audit: [fail, ok], actor: "posthog", approved: true, missing: false)
        #expect(d.tone == .bad)
    }

    @Test func xFileFreshIsGreenAndSupersedesOld402() {
        let old = AuditEntry(id: 1, at: 100, actor: "x", action: "plugin.poll_failed",
                             subject: nil, detail: .object(["error": .string("x_failed: Your X API credits are used up. Add credits at console.x.com")]))
        let ok = AuditEntry(id: 2, at: 200, actor: "x", action: "plugin.mac", subject: "xfile.read",
                            detail: .object(["status": .string("fresh")]))
        let d = ConnectionAudit.display(audit: [ok, old], actor: "x", approved: true, missing: false)
        #expect(d.tone == .good)
        #expect(d.label == "Connected")
    }

    @Test func xFileStaleIsAmberWithReason() {
        let ok = AuditEntry(id: 2, at: 200, actor: "x", action: "plugin.mac", subject: "xfile.read",
                            detail: .object(["status": .string("stale"), "reason": .string("Your Mac's X file was last updated 14 h ago")]))
        let d = ConnectionAudit.display(audit: [ok], actor: "x", approved: true, missing: false)
        #expect(d.tone == .caution)
        #expect(d.detail == "Your Mac's X file was last updated 14 h ago")
    }

    @Test func xFileMissingIsRed() {
        let fail = AuditEntry(id: 3, at: 300, actor: "x", action: "plugin.poll_failed", subject: nil,
                              detail: .object(["error": .string("x_file_missing: Your Mac's X file isn't there")]))
        let ok = AuditEntry(id: 2, at: 200, actor: "x", action: "plugin.mac", subject: "xfile.read", detail: .object(["status": .string("fresh")]))
        let d = ConnectionAudit.display(audit: [fail, ok], actor: "x", approved: true, missing: false)
        #expect(d.tone == .bad)
        #expect(d.label == "X file missing")
    }

    @Test func ntfyDeliveryFailureIsRedUntilNextSuccess() {
        let fail = AuditEntry(id: 2, at: 200, actor: "ntfy", action: "plugin.delivery_failed", subject: "ntfy.sh",
                              detail: .object(["error": .string("ntfy answered 429")]))
        let ok = AuditEntry(id: 3, at: 300, actor: "ntfy", action: "plugin.delivered", subject: "ntfy.sh", detail: .null)
        #expect(ConnectionAudit.display(audit: [fail], actor: "ntfy", approved: true, missing: false).tone == .bad)
        #expect(ConnectionAudit.display(audit: [ok, fail], actor: "ntfy", approved: true, missing: false).tone == .good)
    }

    @Test func aSilentCheckNeverHidesAnAlertThatDidNotArrive() {
        let fail = AuditEntry(id: 2, at: 200, actor: "ntfy", action: "plugin.delivery_failed", subject: "notify",
                              detail: .object(["error": .string("ntfy_failed: ntfy answered 500")]))
        let check = AuditEntry(id: 3, at: 300, actor: "ntfy", action: "plugin.http", subject: "ntfy.sh", detail: .null)
        let hidden = ConnectionAudit.display(audit: [check, fail], actor: "ntfy", approved: true, missing: false)
        #expect(hidden.tone == .bad && hidden.label == "Last alert not delivered" && hidden.detail == "ntfy answered 500")
        let sent = AuditEntry(id: 4, at: 400, actor: "ntfy", action: "plugin.delivered", subject: "notify", detail: .null)
        #expect(ConnectionAudit.display(audit: [sent, check, fail], actor: "ntfy", approved: true, missing: false).tone == .good)
        // An ordinary failed check is still put right by the next good one.
        let poll = AuditEntry(id: 2, at: 200, actor: "ntfy", action: "plugin.poll_failed", subject: nil, detail: .null)
        #expect(ConnectionAudit.display(audit: [check, poll], actor: "ntfy", approved: true, missing: false).tone == .good)
    }

    @Test func waitingAlertsShowAmberWithTheTimeAndPauseWins() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let until = cal.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 7, minute: 40))!
        let wait = AlertWait(resource: "ntfy", count: 2, until: until, limit: true)
        let ok = AuditEntry(id: 3, at: 300, actor: "ntfy", action: "plugin.http", subject: "ntfy.sh", detail: .null)
        let d = ConnectionAudit.display(audit: [ok], actor: "ntfy", approved: true, missing: false, waiting: wait)
        #expect(d.tone == .caution && d.label == "Daily limit used up" && d.detail?.contains("2 alerts wait") == true)
        #expect(ConnectionAudit.display(audit: [ok], actor: "ntfy", approved: true, missing: false, paused: true, waiting: wait).label == "Off")
        let time = until.formatted(date: .omitted, time: .shortened)
        #expect(wait.short(now: until.addingTimeInterval(-600), calendar: cal) == "daily limit used up, 2 alerts wait until \(time)")
        #expect(wait.short(now: until.addingTimeInterval(-86_400), calendar: cal).hasSuffix(" \(time)"))
        #expect(wait.short(now: until.addingTimeInterval(-86_400), calendar: cal) != wait.short(now: until, calendar: cal))
        #expect(AlertWait(resource: "ntfy", count: 1, until: until, limit: false).short(now: until, calendar: cal) == "busy, 1 alert waits until \(time)")
    }

    @Test func pollRetryShowsCheckingAgainUntilItSucceeds() {
        let ok = AuditEntry(id: 1, at: 1000, actor: "appstoreconnect", action: "plugin.http",
                            subject: "api.appstoreconnect.apple.com", detail: .null)
        let retry = AuditEntry(id: 2, at: 2000, actor: "appstoreconnect", action: "plugin.poll_retry",
                               subject: nil, detail: .object(["error": .string(Engine.pollTimeoutText),
                                                              "attempt": .number(1), "max": .number(3)]))
        let d = ConnectionAudit.display(audit: [retry, ok], actor: "appstoreconnect", approved: true, missing: false)
        #expect(d.label == "Checking again")
        #expect(d.tone == .caution)
        #expect(d.detail == Engine.pollTimeoutText)
        let done = AuditEntry(id: 3, at: 3000, actor: "appstoreconnect", action: "plugin.http",
                              subject: "api.appstoreconnect.apple.com", detail: .null)
        let recovered = ConnectionAudit.display(audit: [done, retry, ok], actor: "appstoreconnect", approved: true, missing: false)
        #expect(recovered.label == "Connected")
        #expect(recovered.tone == .good)
    }

    @Test func pausedConnectionShowsOffEvenWithOlderFailureAndKeptKeys() {
        let fail = AuditEntry(id: 2, at: 200, actor: "vercel", action: "plugin.poll_failed", subject: nil,
                              detail: .object(["error": .string("vercel_failed: 404")]))
        let d = ConnectionAudit.display(audit: [fail], actor: "vercel", approved: true, missing: false, paused: true)
        #expect(d.label == "Off")
        #expect(d.tone == .caution)
        #expect(d.detail?.contains("saved keys are kept") == true)
    }
}
