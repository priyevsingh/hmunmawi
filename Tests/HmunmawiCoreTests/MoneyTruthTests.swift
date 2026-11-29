import Foundation
import Testing
import HmunmawiPluginKit
@testable import HmunmawiCore

/// Synthetic data only: the earnings numbers must never be wrong, silently incomplete or mislabelled.
@Suite struct MoneyTruthTests {
    private func row(_ day: String, usd: Double, app: String = "Alpha", source: String = "appstoreconnect", id: Int64 = 1,
                     at: Int64 = 0, extra: [String: JSONValue] = [:]) -> StoredEvent {
        var p: [String: JSONValue] = ["day": .string(day), "proceeds_usd": .number(usd)]
        for (k, v) in extra { p[k] = v }
        return StoredEvent(id: id, source: source, kind: "revenue.daily", app: app, payload: .object(p), occurredAt: at)
    }
    private func d(_ n: Int) -> String { String(format: "2026-11-%02d", n) }

    // MARK: calendar window

    @Test func windowIsFourteenCalendarDaysNotFourteenRowDays() {
        // Rows only on 8 days spread over 20; the 14 newest ROW days would reach back to the 1st and add everything.
        let have = [1, 3, 5, 8, 11, 14, 17, 20]
        let rows = have.enumerated().map { row(d($0.element), usd: 10, id: Int64($0.offset + 1)) }
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: 999)
        #expect(r.days == 14 && r.endDay == d(20) && r.source == .dailyReports)
        // Window 7...20: days 8, 11, 14, 17, 20.
        #expect(abs(r.usd - 50) < 1e-9)
    }

    @Test func aMissingDayInsideACoveredWindowCountsAsZero() {
        let rows = [row(d(1), usd: 4, id: 1), row(d(20), usd: 6, id: 2)]
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil)
        #expect(r.source == .dailyReports && abs(r.usd - 6) < 1e-9 && r.days == 14)
    }

    @Test func shortHistoryFallsBackToTheSnapshotAndItsOwnDays() {
        // History starts on the 12th: a window ending on the 20th would start on the 7th, which the rows can't vouch for.
        let rows = [row(d(12), usd: 3, id: 1), row(d(20), usd: 3, id: 2)]
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: "USD · 7 days", portalUSD: 21.40)
        #expect(r == MoneyWindow.Result(usd: 21.40, days: 7))
        #expect(r.endDay == nil && r.source == .snapshot)
        let whole = MoneyWindow.earnings(dailyRows: rows, portalWindow: "USD · sales window", portalUSD: 5)
        #expect(whole.days == nil)
    }

    @Test func staleEarningsAreFlaggedAfterTwoDays() {
        #expect(MoneyWindow.isStale(endDay: "2026-11-27", today: "2026-11-30"))
        #expect(!MoneyWindow.isStale(endDay: "2026-11-28", today: "2026-11-30"))
        #expect(!MoneyWindow.isStale(endDay: "2026-11-30", today: "2026-11-30"))
        #expect(MoneyWindow.asOfText(endDay: "2026-11-27") == "as of 27 Nov")
        #expect(MoneyWindow.asOfText(endDay: "garbage") == nil)
    }

    @Test func partialRowsAndUnconvertedAmountsReachTheResult() {
        let rows = [row(d(1), usd: 1, id: 1),
                    row(d(20), usd: 2, id: 2, extra: ["partial": .bool(true), "not_converted": .object(["RUB": .number(1200)])])]
        let r = MoneyWindow.earnings(dailyRows: rows, portalWindow: nil, portalUSD: nil)
        #expect(r.partial && r.notConverted == ["RUB": 1200])
        #expect(abs(r.usd - 2) < 1e-9)   // the RUB amount is never in the dollars
    }

    @Test func rollingKeyChangesWithWindowSourceAndCurrency() {
        let a = MoneyWindow.Result(usd: 1, days: 14, endDay: "2026-11-20", source: .dailyReports)
        let nextDay = MoneyWindow.Result(usd: 1, days: 14, endDay: "2026-11-21", source: .dailyReports)
        let snap = MoneyWindow.Result(usd: 1, days: 14)
        let seven = MoneyWindow.Result(usd: 1, days: 7)
        let keys = [MoneyWindow.rollingKey(a, code: "INR"), MoneyWindow.rollingKey(nextDay, code: "INR"), MoneyWindow.rollingKey(snap, code: "INR"),
                    MoneyWindow.rollingKey(seven, code: "INR"), MoneyWindow.rollingKey(a, code: "USD")]
        #expect(Set(keys).count == keys.count)
        #expect(MoneyWindow.rollingKey(a, code: "INR") == MoneyWindow.rollingKey(a, code: "INR"))
    }

    @Test func dayMathHandlesMonthsYearsAndBadDates() {
        #expect(DayMath.shift("2026-03-01", by: -1) == "2026-02-28")
        #expect(DayMath.shift("2028-03-01", by: -1) == "2028-02-29")
        #expect(DayMath.shift("2026-12-31", by: 1) == "2027-01-01")
        #expect(DayMath.between("2026-11-01", "2026-11-30") == 29)
        #expect(DayMath.serial("2026-02-31") == nil && DayMath.serial("nope") == nil)
    }

    // MARK: weekly numbers

    @Test func weekIsSevenCalendarDaysAndMissingDaysAreZero() {
        // Rows on days 1...6 and 14 only (days 7-13 had no sales): the week ending 14 is days 8-14, not "the last 7 row days".
        var rows = (1...6).map { row(d($0), usd: 1, id: Int64($0)) }
        rows.append(row(d(14), usd: 5, id: 20))
        let s = WeeklyStats.make(daily: rows, mrr: [])!
        #expect(s.days == (8...14).map(d))
        #expect(abs(s.earnedUSD - 5) < 1e-9)
        #expect(s.dailyEarnedUSD == [0, 0, 0, 0, 0, 0, 5])
        // The week before (1...7) is fully inside the history: days 1-6 count 6.
        #expect(abs(s.earnedBeforeUSD - 6) < 1e-9)
    }

    @Test func weekBeforeIsNotComparedWhenHistoryDoesNotCoverIt() {
        let rows = (8...14).map { row(d($0), usd: 2, id: Int64($0)) }
        let s = WeeklyStats.make(daily: rows, mrr: [])!
        #expect(s.earnedBeforeUSD == 0 && s.earnedChange == nil)
    }

    // MARK: one dedupe rule

    @Test func appleRowBeatsALaterFeedRowWhateverTheArrivalOrder() {
        let apple = row(d(5), usd: 10, source: "appstoreconnect", id: 1, at: 100)
        let feed = row(d(5), usd: 4, source: "script", id: 2, at: 200)
        for order in [[apple, feed], [feed, apple]] {
            let kept = DailyEvents.oneSourcePerDay(order)
            #expect(kept.count == 1 && kept[0].payload[path: "proceeds_usd"]?.number == 10)
        }
    }

    @Test func appVariantNamesCollapseToOneApp() {
        let a = row(d(5), usd: 10, app: "Alpha: Pro", source: "appstoreconnect", id: 1)
        let b = row(d(5), usd: 4, app: "alpha", source: "script", id: 2)
        let c = row(d(5), usd: 7, app: "Beta", source: "script", id: 3)
        let kept = DailyEvents.oneSourcePerDay([b, a, c])
        #expect(kept.count == 2)
        #expect(kept.first { AppNameKey.key($0.app) == "alpha" }?.payload[path: "proceeds_usd"]?.number == 10)
    }

    @Test func aLaterReReadOfTheSameDayReplacesTheEarlierRow() {
        // A partial day is read again complete (later id); rows from the old sales code are replaced by the re-read.
        let partial = row(d(5), usd: 3, id: 5, at: 100, extra: ["partial": .bool(true)])
        let whole = row(d(5), usd: 8, id: 9, at: 100)
        for order in [[partial, whole], [whole, partial]] {
            #expect(DailyEvents.oneSourcePerDay(order).first?.payload[path: "proceeds_usd"]?.number == 8)
        }
    }

    @Test func otherDailyKindsKeepTheNewestRule() {
        func crash(_ n: Double, source: String, id: Int64, at: Int64) -> StoredEvent {
            StoredEvent(id: id, source: source, kind: "crash.daily", app: "Alpha", payload: .object(["day": .string(d(5)), "crashes": .number(n)]), occurredAt: at)
        }
        let apple = crash(1, source: "appstoreconnect", id: 1, at: 100), later = crash(7, source: "feed", id: 2, at: 200)
        #expect(DailyEvents.oneSourcePerDay([apple, later]).first?.payload[path: "crashes"]?.number == 7)
    }

    // MARK: Apple sales arithmetic

    private let names = ["1": "Alpha"]
    private func sale(_ cur: String, proceeds: String, units: String = "1") -> [String: String] {
        ["Product Type Identifier": "1", "Apple Identifier": "1", "Units": units, "Developer Proceeds": proceeds,
         "Currency of Proceeds": cur, "Country Code": "RU", "Title": "Alpha"]
    }

    @Test func aDayWithAnUnconvertibleCurrencyIsPartialAndNotKept() {
        let rates: [String: Double] = ["USD": 1, "EUR": 0.9]
        let totals = SalesMath.summarize([sale("USD", proceeds: "2.00"), sale("EUR", proceeds: "0.90"), sale("RUB", proceeds: "150", units: "2")],
                                         names: names, bySKU: [:], rates: rates)
        #expect(abs((totals["1"]?.proceedsUSD ?? 0) - 3.0) < 1e-9)       // 2 + 0.90/0.9; the RUB is not guessed
        #expect(totals["1"]?.notConverted == ["RUB": 300])
        #expect(totals["1"]?.isPartial == true)
        #expect(!SalesMath.mayKeep(rates: rates, totals: totals))         // not cached, backfill not marked done: read again
        let f = SalesMath.partialFields(totals["1"]!)
        #expect(f["partial"] == .bool(true) && f["unconverted"]?.number == 1)
        #expect(f["not_converted"]?[path: "RUB"]?.number == 300)
        // Its event gets its own key, so the complete re-read can still be stored later.
        #expect(SalesMath.dedupeKey(app: "1", day: "2026-11-20", partial: true) != SalesMath.dedupeKey(app: "1", day: "2026-11-20", partial: false))
    }

    @Test func aFullyConvertedDayIsKeptAndHasNoFlags() {
        let rates: [String: Double] = ["USD": 1, "EUR": 0.9]
        let totals = SalesMath.summarize([sale("EUR", proceeds: "0.90")], names: names, bySKU: [:], rates: rates)
        #expect(SalesMath.mayKeep(rates: rates, totals: totals))
        #expect(SalesMath.partialFields(totals["1"]!).isEmpty)
        #expect(!SalesMath.mayKeep(rates: nil, totals: totals))
    }

    @Test func pegsAreAddedButNothingElseIsGuessed() {
        let withPegs = SalesMath.withPegs(["EUR": 0.9])
        for (code, rate) in CurrencyPegs.perUSD { #expect(withPegs[code] == rate) }
        #expect(withPegs["RUB"] == nil && withPegs["USD"] == 1)
        #expect(SalesMath.withPegs(["AED": 4.0])["AED"] == 4.0)           // a published rate is never overridden
    }

    // MARK: months built from daily reports

    @Test func monthsWithUnreadDaysAreFlaggedPartial() {
        // Reports read back to 2026-09-15: September started before that; October and later are whole.
        let p = MonthCoverage.partialMonths(knownDays: ["2026-09-20", "2026-10-03"], partialDays: [], historyFrom: "2026-09-15")
        #expect(p == ["2026-09"])
        // A partial day flags its own month; history back to a 1st flags nothing.
        let q = MonthCoverage.partialMonths(knownDays: ["2026-09-01"], partialDays: ["2026-10-12"], historyFrom: "2026-09-01")
        #expect(q == ["2026-10"])
        // Without a stated history the earliest row stands in.
        #expect(MonthCoverage.partialMonths(knownDays: ["2026-09-20"], partialDays: [], historyFrom: nil) == ["2026-09"])
    }

    // MARK: one-time repair of days cached by the first schema

    @Test func oldCachedDaysAndMarksAreRemovedOnceAndTheVersionIsWritten() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "sales-schema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func touch(_ n: String) { FileManager.default.createFile(atPath: dir.appending(path: n).path, contents: Data("x".utf8)) }
        func has(_ n: String) -> Bool { FileManager.default.fileExists(atPath: dir.appending(path: n).path) }
        touch("sales-day-2026-11-01.json"); touch("hm-sales-V1-2026-05-01"); touch("hm-sales-V2-2026-05-02"); touch("cadence-other")
        #expect(SalesMath.migrateSchema(in: dir))
        #expect(!has("sales-day-2026-11-01.json") && !has("hm-sales-V1-2026-05-01") && !has("hm-sales-V2-2026-05-02"))
        #expect(has("cadence-other"))                                                    // nothing else is touched
        #expect(try String(contentsOf: dir.appending(path: SalesMath.schemaFile), encoding: .utf8) == "2")
        // New files written after the repair survive the next run.
        touch("sales-day-2026-11-02.json"); touch("hm-sales-V1-2026-05-03")
        #expect(!SalesMath.migrateSchema(in: dir))
        #expect(has("sales-day-2026-11-02.json") && has("hm-sales-V1-2026-05-03") && has(SalesMath.schemaFile))
        // A lower version (or a garbled one) is repaired again.
        try Data("1".utf8).write(to: dir.appending(path: SalesMath.schemaFile))
        #expect(SalesMath.migrateSchema(in: dir) && !has("hm-sales-V1-2026-05-03"))
    }

    // MARK: the secondary rate source

    @Test func aCurrencyMissingFromThePrimaryComesFromTheSecondaryAndIsLabelled() {
        let primary: [String: Double] = ["USD": 1, "EUR": 0.9]
        let book = RateBook.perUSD(primary: primary, secondary: ["RUB": 80, "EUR": 0.5, "AED": 9.9])
        #expect(book.rates["RUB"] == 80 && book.estimated == ["RUB"])
        #expect(book.rates["EUR"] == 0.9)                                    // the primary wins when both have it
        #expect(book.rates["AED"] == CurrencyPegs.perUSD["AED"])             // the peg beats the secondary
        #expect(!book.estimated.contains("AED") && !book.estimated.contains("EUR"))
    }

    @Test func withTheSecondaryDownAnUnknownCurrencyStaysUnconvertedAndPartial() {
        let book = RateBook.perUSD(primary: ["USD": 1], secondary: nil)
        #expect(book.rates["RUB"] == nil && book.estimated.isEmpty)
        let totals = SalesMath.summarize([sale("RUB", proceeds: "100")], names: names, bySKU: [:], rates: book.rates, estimated: book.estimated)
        #expect(totals["1"]?.isPartial == true && totals["1"]?.proceedsUSD == 0)
        #expect(!SalesMath.mayKeep(rates: book.rates, totals: totals))
    }

    @Test func anEstimatedCurrencyIsConvertedKeptAndLabelledOnTheDay() {
        let book = RateBook.perUSD(primary: ["USD": 1], secondary: ["RUB": 80])
        let totals = SalesMath.summarize([sale("RUB", proceeds: "100", units: "2")], names: names, bySKU: [:], rates: book.rates, estimated: book.estimated)
        #expect(abs((totals["1"]?.proceedsUSD ?? 0) - 2.5) < 1e-9)
        #expect(SalesMath.mayKeep(rates: book.rates, totals: totals))        // complete: cached for good
        let f = SalesMath.partialFields(totals["1"]!)
        #expect(f["partial"] == nil && f["estimated_currencies"]?.array?.first?.string == "RUB")
        let r = MoneyWindow.earnings(dailyRows: [row(d(1), usd: 1, id: 1), row(d(20), usd: 2.5, id: 2, extra: ["estimated_currencies": .array([.string("RUB")])])],
                                     portalWindow: nil, portalUSD: nil)
        #expect(r.estimated == ["RUB"] && !r.partial)
        #expect(MoneyWindow.estimateNote(["RUB"]) == "RUB converted at today's rate (estimate)")
    }

    @Test func theSecondarySourcesAnswerIsParsedStrictly() {
        #expect(RateBook.parseSecondary(#"{"result":"success","rates":{"USD":1,"RUB":80.5,"BAD":-1,"LONGER":3}}"#) == ["USD": 1, "RUB": 80.5])
        #expect(RateBook.parseSecondary(#"{"result":"error","rates":{"RUB":80}}"#) == nil)
        #expect(RateBook.parseSecondary("not json") == nil && RateBook.parseSecondary(nil) == nil)
    }
}
