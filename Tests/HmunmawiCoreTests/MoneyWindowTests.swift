import Foundation
import Testing
@testable import HmunmawiCore

@Suite struct MoneyWindowTests {
    private func rows(days: Int, usd: Double = 2.5, from start: Int = 1) -> [StoredEvent] {
        (0..<days).map { i in
            let day = String(format: "2026-11-%02d", start + i)
            return StoredEvent(id: Int64(i + 1), source: "appstoreconnect", kind: "revenue.daily", app: "Body Vitals",
                               payload: .object(["day": .string(day), "proceeds_usd": .number(usd)]), occurredAt: Millis(1_000 * (i + 1)))
        }
    }

    @Test func fourteenReportDaysAreAddedUpFromTheRows() {
        let r = MoneyWindow.earnings(dailyRows: rows(days: 20), portalWindow: "USD · sales window", portalUSD: 512.30)
        #expect(r.days == 14)
        #expect(abs(r.usd - 14 * 2.5) < 0.001)   // the newest 14 of the 20 days, never the 512.30 snapshot
    }

    @Test func fewerThanFourteenDaysUsesTheSnapshotAndItsOwnDays() {
        let seven = MoneyWindow.earnings(dailyRows: rows(days: 9), portalWindow: "USD · 7 days", portalUSD: 21.40)
        #expect(seven == MoneyWindow.Result(usd: 21.40, days: 7))
        let whole = MoneyWindow.earnings(dailyRows: [], portalWindow: "USD · sales window", portalUSD: 512.30)
        #expect(whole == MoneyWindow.Result(usd: 512.30, days: nil))   // never labelled "14-day"
    }

    @Test func noRowsAndNoSnapshotIsZero() {
        #expect(MoneyWindow.earnings(dailyRows: [], portalWindow: nil, portalUSD: nil) == MoneyWindow.Result(usd: 0, days: nil))
    }

    @Test func windowLabelsAreRead() {
        #expect(MoneyWindow.days(in: "USD · 7 days") == 7)
        #expect(MoneyWindow.days(in: "Apple, last 14 days") == 14)
        #expect(MoneyWindow.days(in: "USD · sales window") == nil)
        #expect(MoneyWindow.days(in: nil) == nil)
    }
}
