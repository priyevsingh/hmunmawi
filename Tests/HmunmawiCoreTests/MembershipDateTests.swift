import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct MembershipDateTests {
    static let now = try! Date("2026-12-10T08:00:00Z", strategy: .iso8601)

    @Test func parsesADayAndIgnoresJunk() {
        #expect(MembershipDate.parse("2027-12-10") != nil)
        #expect(MembershipDate.parse("2027-12-10T00:00:00Z") == MembershipDate.parse("2027-12-10"))
        #expect(MembershipDate.parse("soon") == nil && MembershipDate.parse(nil) == nil && MembershipDate.parse("") == nil)
    }

    @Test func whatYouTypedWinsOverTheFeed() throws {
        let typed = try Date("2027-12-10T12:00:00Z", strategy: .iso8601)
        let v = try #require(MembershipDate.effective(typed: typed, feed: "2026-12-12"))
        #expect(v.source == .typed && v.date == typed)
    }

    @Test func theFeedFillsInWhenNothingIsTyped() throws {
        let v = try #require(MembershipDate.effective(typed: nil, feed: "2026-12-12"))
        #expect(v.source == .feed)
        #expect(MembershipDate.effective(typed: nil, feed: nil) == nil)
        #expect(MembershipDate.effective(typed: nil, feed: "garbage") == nil)
    }

    @Test func theNoteSaysWhereToSetADueDate() throws {
        let soon = try #require(MembershipDate.effective(typed: nil, feed: "2026-12-12"))
        #expect(MembershipDate.note(for: soon, fee: "US$99 a year", now: Self.now)?.contains("Set the new date") == true)
        let later = try #require(MembershipDate.effective(typed: nil, feed: "2027-12-10"))
        #expect(MembershipDate.note(for: later, fee: "US$99 a year", now: Self.now) == "US$99 a year")
        #expect(MembershipDate.note(for: later, fee: nil, now: Self.now) == nil)
        let typed = try #require(MembershipDate.effective(typed: later.date, feed: nil))
        #expect(MembershipDate.note(for: typed, fee: nil, now: Self.now) == "the date you entered")
    }
}
