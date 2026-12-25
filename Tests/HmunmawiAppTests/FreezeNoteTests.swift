import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

@MainActor @Suite(.serialized) struct FreezeNoteTests {
    @Test func aLongFreezeSaysWhatTheAppWasOn() {
        #expect(Diagnostics.freezeText(seconds: 0.4, worked: 0.4, doing: "x") == "The window froze for 0.40 s")
        #expect(Diagnostics.freezeText(seconds: 2.62, worked: 2.4, doing: "preparing the pages, on Today")
            == "The window froze for 2.62 s, busy with its own work; last step: preparing the pages, on Today")
        #expect(Diagnostics.freezeText(seconds: 2, worked: 0.1, doing: "drawing")
            == "The window froze for 2.00 s, mostly waiting for the Mac; last step: drawing")
        #expect(Diagnostics.freezeText(seconds: 2, worked: nil, doing: "drawing") == "The window froze for 2.00 s; last step: drawing")
    }

    @Test func workingAndWaitingAreToldApart() throws {
        let me = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, me) }
        let start = try #require(Diagnostics.cpuSeconds(me))
        usleep(300_000)
        let slept = try #require(Diagnostics.cpuSeconds(me))
        #expect(slept - start < 0.15)
        var x = 0.0
        while try #require(Diagnostics.cpuSeconds(me)) - slept < 0.1 { x += 1 }   // ends only if work is counted
        #expect(x > 0)
    }

    /// Add-on answers are used once and never kept in a web cache.
    @Test func addOnAnswersAreNotCached() {
        let c = NetworkGate.sessionConfiguration
        #expect(c.urlCache == nil && c.requestCachePolicy == .reloadIgnoringLocalCacheData)
    }
}
