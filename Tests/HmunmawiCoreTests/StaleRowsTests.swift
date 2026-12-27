import Foundation
import Testing
@testable import HmunmawiCore

/// Every row type (red failure, amber "needs a look", website down) against every way its job can end.
@Suite struct StaleRowsTests {
    static func ev(_ id: Int64, _ kind: String, app: String = "Job", routine: String? = nil, label: String? = nil, at: Millis) -> StoredEvent {
        var p: [String: JSONValue] = [:]
        if let routine { p["routine"] = .string(routine) }
        if let label { p["label"] = .string(label) }
        return StoredEvent(id: id, source: "routine", kind: kind, app: app, payload: .object(p), occurredAt: at)
    }
    static func open(_ events: [StoredEvent], states: [String: String] = [:], readAt: Millis = 5_000, routines: Set<String> = []) -> Set<Int64> {
        Set(JobFailures.withoutRecovered(events, states: states, readAt: readAt, routines: routines).map(\.id))
    }

    @Test func redAndAmberRowsOfADeletedRoutineClear() {
        let fail = Self.ev(1, "job.failed", routine: "gone", at: 1_000), look = Self.ev(2, "job.attention", routine: "gone", at: 1_000)
        #expect(Self.open([fail, look], routines: ["other"]) == [])
        #expect(Self.open([fail, look], routines: ["gone"]) == [1, 2])
        // An unreadable (empty) routines list proves nothing.
        #expect(Self.open([fail, look], routines: []) == [1, 2])
    }

    @Test func redAndAmberRowsOfAPausedRoutineClear() {
        let fail = Self.ev(1, "job.failed", routine: "r", at: 1_000), look = Self.ev(2, "job.attention", routine: "r", at: 1_000)
        let other = Self.ev(3, "job.failed", app: "Other", routine: "on", at: 1_000)
        func open(_ e: [StoredEvent], paused: Set<String>) -> Set<Int64> {
            Set(JobFailures.withoutRecovered(e, states: [:], readAt: 5_000, routines: ["r", "on"], paused: paused).map(\.id))
        }
        #expect(open([fail, look, other], paused: ["r"]) == [3])         // only the paused one clears
        #expect(open([fail, look, other], paused: []) == [1, 2, 3])
        // The stored closing note keeps it closed after you resume the routine; a new failure shows again.
        let notes = JobFailures.retirements([fail, look, other], states: [:], readAt: 5_000, routines: ["r", "on"], paused: ["r"])
        #expect(notes.map(\.routine) == ["r", "r"])
        let note = Self.ev(4, "job.retired", routine: "r", at: 2_000), again = Self.ev(5, "job.failed", routine: "r", at: 3_000)
        #expect(JobFailures.retirements([fail, look, note], states: [:], readAt: 5_000, routines: ["r"], paused: ["r"]).isEmpty)
        #expect(open([fail, look, note, again], paused: []) == [4, 5])
        // A Mac job behind a paused routine is still judged by its own state when launchd reports the failure.
        let mac = Self.ev(6, "job.failed", label: "com.x", at: 1_000)
        #expect(open([mac], paused: ["r"]) == [6])
    }

    @Test func redAndAmberRowsOfARetiredLaunchAgentClear() {
        let fail = Self.ev(1, "job.failed", label: "com.x.job", at: 1_000), look = Self.ev(2, "job.attention", label: "com.x.job", at: 1_000)
        #expect(Self.open([fail, look], states: ["com.other": "ok"]) == [])
        #expect(Self.open([fail, look], states: [:]) == [1, 2])                       // unreadable: proves nothing
        #expect(Self.open([fail, look], states: ["com.other": "ok"], readAt: 500) == [1, 2])   // failure newer than the reading
    }

    @Test func switchedOffRecoveredAndFailingAgain() {
        let fail = Self.ev(1, "job.failed", label: "j", at: 1_000), look = Self.ev(2, "job.attention", label: "j", at: 1_000)
        #expect(Self.open([fail, look], states: ["j": "off"]) == [])
        #expect(Self.open([fail, look], states: ["j": "ok"]) == [2])        // ran fine since: red clears, amber waits for a success event
        #expect(Self.open([fail, look], states: ["j": "failed"]) == [1, 2])
        let ok = Self.ev(3, "job.finished", label: "j", at: 2_000)
        #expect(Self.open([fail, look, ok], states: ["j": "failed"]) == [3])
        let again = Self.ev(4, "job.failed", label: "j", at: 3_000)
        #expect(Self.open([fail, look, ok, again], states: ["j": "failed"]).contains(4))
    }

    @Test func retirementNoteClosesBothAndOnlyOlderRows() {
        let fail = Self.ev(1, "job.failed", routine: "r", at: 1_000), look = Self.ev(2, "job.attention", routine: "r", at: 1_000)
        let note = Self.ev(3, "job.retired", routine: "r", at: 2_000)
        #expect(Self.open([fail, look, note], routines: ["r"]) == [3])     // closed even if the routine exists again
        let later = Self.ev(4, "job.failed", routine: "r", at: 3_000)
        #expect(Self.open([fail, look, note, later], routines: ["r"]).contains(4))   // a new failure always shows
    }

    @Test func retirementsAreProvenAndIdempotent() {
        let fail = Self.ev(1, "job.failed", app: "X", routine: "gone", at: 1_000)
        let found = JobFailures.retirements([fail], states: [:], readAt: 0, routines: ["other"])
        #expect(found.count == 1 && found[0].routine == "gone" && found[0].dedupeKey == "job-retired:routine:gone:1")
        #expect(JobFailures.retirements([fail], states: [:], readAt: 0, routines: []).isEmpty)           // unreadable list
        #expect(JobFailures.retirements([fail], states: [:], readAt: 0, routines: ["gone"]).isEmpty)     // still exists
        let note = Self.ev(2, "job.retired", routine: "gone", at: 2_000)
        #expect(JobFailures.retirements([fail, note], states: [:], readAt: 0, routines: ["other"]).isEmpty)
        let label = Self.ev(3, "job.attention", app: "L", label: "com.x", at: 1_000)
        #expect(JobFailures.retirements([label], states: ["com.y": "ok"], readAt: 5_000, routines: []).first?.label == "com.x")
        #expect(JobFailures.retirements([label], states: [:], readAt: 5_000, routines: []).isEmpty)
    }

    @Test func websiteDownClearsOnlyWhenThatSiteIsBackUp() {
        let down = Self.ev(1, "site.down", app: "Site A", at: 1_000)
        #expect(Self.open([down]) == [1])
        #expect(Self.open([down, Self.ev(2, "site.up", app: "Site A", at: 2_000)]) == [2])
        #expect(Self.open([down, Self.ev(2, "site.up", app: "Site B", at: 2_000)]) == [1, 2])
        #expect(Self.open([down, Self.ev(2, "site.up", app: "Site A", at: 500)]) == [1, 2])
    }

    @Test func closingKindsStayInternal() {
        #expect(Store.internalKinds.contains("job.retired"))
        #expect(MetricExtractor.ignoredKinds.contains("job.retired") && MetricExtractor.ignoredKinds.contains("site.up"))
    }

    /// No screen may work out "still failing" on its own: they all go through the shared checks, so a fix can't miss one.
    @Test func everyScreenUsesTheSharedChecks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appending(path: "Sources/HmunmawiApp")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let l = String(line)
                if l.contains("latest(") && l.contains("\"job.failed\"") || l.contains("latest(") && l.contains("\"job.attention\"") {
                    #expect(l.contains("stillFailing") || l.contains("needingLook") || l.contains("withoutRecovered"),
                            "\(f.lastPathComponent):\(i + 1) reads job rows without the shared still-open check")
                }
                if l.contains("\"site.down\"") && l.contains("latest(") {
                    #expect(l.contains("stillDown"), "\(f.lastPathComponent):\(i + 1) reads site.down without SiteStatus.stillDown")
                }
            }
        }
    }
}
