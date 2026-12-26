import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// Counts fetches from any thread (the fetcher closure is Sendable).
private final class Calls: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    var count: Int { lock.withLock { n } }
    func hit() { lock.withLock { n += 1 } }
}

/// Synthetic rates and dates only.
@Suite @MainActor struct MoneyTruthAppTests {
    private func tempFile() -> URL { FileManager.default.temporaryDirectory.appending(path: "rates-\(UUID().uuidString).json") }
    private func date(_ s: String) -> Date {
        let p = s.split(separator: "-").compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))!
    }
    private func write(_ file: URL, date: String, rates: [String: Double]) {
        try! JSONEncoder().encode(Money.Cached(date: date, rates: rates)).write(to: file)
    }
    private func payment(_ price: Double, _ cur: String, kind: String = "revenue.purchase") -> StoredEvent {
        StoredEvent(id: 1, source: "t", kind: kind, app: "Alpha",
                    payload: .object(["facts": .object(["price": .number(price), "currency": .string(cur)])]), occurredAt: 0)
    }

    // MARK: text

    @Test func zeroDecimalCurrenciesNeverShowFractionDigits() {
        #expect(Money.fractionDigits("JPY") == 0 && Money.fractionDigits("USD") == 2)
        #expect(!Money.text(1234.5, "JPY", decimals: 2).contains("."))
        #expect(!Money.text(1234.5, "KRW").contains("."))
        #expect(Money.text(1234.5, "USD", decimals: 2).hasSuffix(".50"))
    }

    @Test func aNonZeroAmountNeverShowsAsZero() {
        #expect(Money.text(0.3, "INR", decimals: 0).hasPrefix("<") && Money.text(0.3, "INR", decimals: 0).contains("1"))
        #expect(Money.text(0.004, "USD", decimals: 2).hasPrefix("<") && Money.text(0.004, "USD", decimals: 2).contains("0.01"))
        #expect(Money.text(0, "INR", decimals: 0) == Money.text(0, "INR", decimals: 0) && !Money.text(0, "INR", decimals: 0).hasPrefix("<"))
        #expect(!Money.text(1.4, "INR", decimals: 0).hasPrefix("<"))
    }

    // MARK: rates

    @Test func staleRatesAreFetchedAgainOnARefreshPassAndFreshOnesAreNot() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-20", rates: ["EUR": 1, "USD": 1.1, "INR": 90])
        let calls = Calls()
        var now = date("2026-11-29")
        let money = Money(file: file, clock: { now }, fetcher: { calls.hit(); return Money.Cached(date: "2026-11-27", rates: ["EUR": 1, "USD": 1.2, "INR": 100]) })
        money.loadCache()
        #expect(money.ratesDate == "2026-11-20" && money.ratesAgeDays == 9 && money.ratesAgeNote == "rates of 20 Nov")
        await money.refreshIfStale()
        #expect(calls.count == 1 && money.ratesDate == "2026-11-27")
        #expect(money.ratesAgeNote == nil)                          // 2 days old: normal
        await money.refreshIfStale()
        #expect(calls.count == 1)                                   // not older than a day... 2 days: throttled by the 30-minute gap
        now = now.addingTimeInterval(3600)
        await money.refreshIfStale()
        #expect(calls.count == 2)                                   // 2 days old and the gap passed: asks again
    }

    @Test func aFailedFetchKeepsTheOldRatesAndSaysSo() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-20", rates: ["EUR": 1, "USD": 1.1])
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: { nil })
        await money.load()
        #expect(money.ratesDate == "2026-11-20" && money.ratesAgeNote == "rates of 20 Nov")
    }

    @Test func todaysRatesAreNotFetchedAtLaunchAgain() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-29", rates: ["EUR": 1, "USD": 1.1])
        let calls = Calls()
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: { calls.hit(); return nil })
        await money.load()
        #expect(calls.count == 0)
    }

    @Test func aCurrencyWithoutARateCannotBecomeTheTarget() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-29", rates: ["EUR": 1, "USD": 1.1, "INR": 90])
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: { nil })
        money.loadCache()
        #expect(money.setTarget("INR") && money.target == "INR")
        #expect(!money.setTarget("RUB") && money.target == "INR")   // rejected: stays as it was
        #expect(money.desiredTarget == "RUB")
    }

    @Test @MainActor func aSeparateMoneyStoreDoesNotChangeFindingTitles() async {
        let previous = InsightEngine.money
        let probe = 14.74
        let before = previous(probe)
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-29", rates: ["EUR": 1, "USD": 1.1, "INR": 90])
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: {
            Money.Cached(date: "2026-11-29", rates: ["EUR": 1, "USD": 1.1, "INR": 90])
        })
        money.loadCache()
        #expect(money.setTarget("INR") && money.target == "INR")
        #expect(InsightEngine.money(probe) == before)
        InsightEngine.money = previous
    }

    @Test func aChoiceMadeBeforeItsRateArrivesIsAppliedWhenItDoes() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        let money = Money(file: file, clock: { self.date("2026-11-29") },
                          fetcher: { Money.Cached(date: "2026-11-29", rates: ["EUR": 1, "USD": 1.1, "INR": 90]) })
        money.loadCache()                                           // nothing on disk yet (first launch)
        #expect(!money.setTarget("INR"))
        await money.load()
        #expect(money.target == "INR" && money.desiredTarget == nil)
    }

    // MARK: totals

    @Test func aPaymentWithoutARateIsCountedNotZeroed() {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-29", rates: ["EUR": 1, "USD": 1.0, "INR": 80])
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: { nil })
        money.loadCache(); money.setTarget("INR")
        let t = money.total([payment(2, "USD"), payment(500, "RUB"), payment(1, "USD", kind: "revenue.refund")])
        #expect(t.notConverted == 1)
        #expect(abs(t.sum - 80) < 1e-9)                              // 2 USD sold, 1 USD refunded = 1 USD = 80 INR
        #expect(Money.notConvertedNote(1) == " + 1 payment not converted" && Money.notConvertedNote(3) == " + 3 payments not converted")
        #expect(Money.notConvertedNote(0) == "")
        // No target rate at all: every payment is reported, none becomes a quiet 0.
        let bare = Money(file: tempFile(), clock: { self.date("2026-11-29") }, fetcher: { nil })
        #expect(bare.total([payment(2, "USD"), payment(3, "USD")]).notConverted == 2)
    }

    @Test func aReportsMissingCurrenciesAreReturnedNotDropped() {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-29", rates: ["EUR": 1, "USD": 1.0, "INR": 80])
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: { nil })
        money.loadCache(); money.setTarget("INR")
        let c = money.convert(totals: ["USD": 1, "RUB": 900])
        #expect(abs(c.sum - 80) < 1e-9 && c.left == ["RUB": 900])
    }

    // MARK: pegs and plan

    @Test func dollarPegsAreTheOneSharedList() {
        #expect(Money.dollarPegs == CurrencyPegs.perUSD)
        let withPegs = Money.withPegs(["EUR": 1, "USD": 1.1])
        for (code, perUSD) in CurrencyPegs.perUSD { #expect(abs((withPegs[code] ?? 0) - perUSD * 1.1) < 1e-9) }
        #expect(withPegs["RUB"] == nil)
    }

    @Test func planCountsDaysBeforeTheReadHistoryAsUnknownNotAsNoSales() {
        let now = date("2026-11-20")
        let daily = ["2026-11-10": 1.0, "2026-11-12": 1.0]
        let plain = MoneyPlan.plan(daily, now: now)
        let flagged = MoneyPlan.plan(daily, now: now, knownFrom: "2026-11-08")
        #expect(plain.unknownDays == 0)
        #expect(flagged.unknownDays > 0)
        #expect(flagged.missingDays + flagged.unknownDays == plain.missingDays)
    }

    @Test func theAIIsToldWhichDaysAreMissingFromTheTotal() {
        var daily: [String: Double] = [:]
        for day in 1...24 { daily[String(format: "2026-12-%02d", day)] = 10 }
        let p = MoneyPlan.plan(daily, now: date("2026-12-26"))
        let usd = { (v: Double) in String(format: "$%.0f", v) }
        let live = MoneyWindow.Result(usd: 153, days: 14, endDay: "2026-12-24", source: .dailyReports, liveUSD: 13,
                                      liveApplied: true, windowEndDay: "2026-12-26", pendingCount: 1, liveCounted: 6)
        let gap = MoneyPlan.gapFacts(plan: p, live: live, money: usd)
        #expect(gap.contains("reach 24 Dec") && gap.contains("2 days after it, today included, are NOT in the total"))
        #expect(gap.contains("$13") && gap.contains("6 payments") && gap.contains("1 more payment"))
        let text = MoneyPlan.aiPrompt(plan: p, currency: "USD", history: "", payout: "$1", soFar: "$240", forecast: "$260", gap: gap)
        #expect(text.contains(gap) && text.contains("day 28 of 28") && text.contains("29 Nov to 26 Dec"))
        // Without a live estimate, only that the days are missing; never an amount.
        let none = MoneyPlan.gapFacts(plan: p, live: MoneyWindow.Result(usd: 140, days: 14, endDay: "2026-12-24", source: .dailyReports), money: usd)
        #expect(none.contains("2 days after it, today included, are NOT in the total") && !none.contains("$"))
        // The newest report is from before this month: its live estimate holds last month's days, so no amount.
        let old = MoneyWindow.Result(usd: 1, days: 14, endDay: "2026-11-20", source: .dailyReports, liveUSD: 13, liveApplied: true, windowEndDay: "2026-11-30")
        #expect(!MoneyPlan.gapFacts(plan: MoneyPlan.plan(daily, now: date("2026-11-30")), live: old, money: usd).contains("$"))
    }

    @Test func paydayPicksTheEarliestUnpaidFiscalMonthWhenANewMonthHasStarted() {
        // 29 Nov 2026 is day 1 of fiscal December, but October (ends 31 Oct, paid ≈ 3 Dec) is still unpaid.
        // Fill every November day so last month's total is the real November pace, not one day scaled up.
        var daily: [String: Double] = ["2026-09-20": 26189.0 / 93.0, "2026-10-15": 24770.0 / 93.0]
        for day in 1...28 { daily[String(format: "2026-11-%02d", day)] = 0 }
        daily["2026-11-10"] = 7382.0 / 93.0
        let overlap = MoneyPlan.plan(daily, now: date("2026-11-29"))
        #expect(overlap.nextPaydayName == "2026-10")
        #expect(overlap.paidMonthName == "2026-09")
        #expect(overlap.lastMonthName == "2026-11")
        #expect(!overlap.payIsThisMonth)
        #expect(overlap.basedOnLastMonth)
        let pay = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: overlap.payDate)
        #expect(pay.year == 2026 && pay.month == 12 && pay.day == 3)
        #expect(abs(overlap.nextPaydayUSD - 24770.0 / 93.0) < 0.0001)
        #expect(abs(overlap.lastMonthUSD - 7382.0 / 93.0) < 0.0001)
        #expect(abs(overlap.forecastUSD - 7382.0 / 93.0) < 0.0001)

        // Official reports for September (already paid) and October (next payday) must not become December's forecast.
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        write(file, date: "2026-11-29", rates: ["EUR": 1, "USD": 1.0, "INR": 93])
        let money = Money(file: file, clock: { self.date("2026-11-29") }, fetcher: { nil })
        money.loadCache(); money.setTarget("INR")
        let official: [String: [String: Double]] = ["2026-09": ["INR": 26189], "2026-10": ["INR": 24770]]
        let forecast = MoneyPlan.displayedForecast(plan: overlap, officialMonths: official, money: money)
        let payday = official[overlap.nextPaydayName].map { money.convert(totals: $0).sum } ?? 0
        let lastPayout = official[overlap.paidMonthName].map { money.convert(totals: $0).sum } ?? 0
        #expect(abs(payday - 24770) < 0.51)
        #expect(abs(forecast - 7382) < 0.51)
        #expect(abs(lastPayout - 26189) < 0.51)
        // If official were wrongly used for the forecast, December would show October's ₹24,770.
        #expect(abs(forecast - 24770) > 1000)

        // The day after October's payday, November becomes the next unpaid month (paid ≈ 31 Dec).
        let after = MoneyPlan.plan(daily, now: date("2026-12-04"))
        #expect(after.nextPaydayName == "2026-11")
        #expect(after.paidMonthName == "2026-10")
        #expect(after.lastMonthName == "2026-11")
        let novPay = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: after.payDate)
        #expect(novPay.year == 2026 && novPay.month == 12 && novPay.day == 31)
    }

    @Test func nextPaymentBannerPicksTheEarliestUnpaidMonthNotTheNewestDueRow() {
        let cal = Calendar(identifier: .gregorian)
        func row(_ label: String, day: String, state: String) -> NextPayment.Row {
            let p = day.split(separator: "-").compactMap { Int($0) }
            let due = cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
            return NextPayment.Row(label: label, usd: 1, state: state, bankINR: nil, due: due)
        }
        let rows = [
            row("September", day: "2026-10-29", state: "paid"),
            row("October", day: "2026-12-03", state: "due"),
            row("November", day: "2026-12-31", state: "due"),
        ]
        #expect(NextPayment.nextUnpaid(rows)?.label == "October")
        let afterOct = [
            row("October", day: "2026-12-03", state: "paid"),
            row("November", day: "2026-12-31", state: "due"),
        ]
        #expect(NextPayment.nextUnpaid(afterOct)?.label == "November")
    }

    // MARK: secondary source

    private func moneyWith(secondary: @escaping @Sendable () async -> [String: Double]?, calls: Calls? = nil,
                           clock: @escaping () -> Date, file: URL) -> Money {
        Money(file: file, clock: clock,
              fetcher: { Money.Cached(date: "2026-11-29", rates: ["EUR": 1, "USD": 1.0, "INR": 80, "GBP": 0.5]) },
              secondaryFetcher: { calls?.hit(); return await secondary() })
    }

    @Test func aCurrencyTheECBLacksConvertsFromTheSecondaryAndIsLabelled() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        let money = moneyWith(secondary: { ["RUB": 100, "GBP": 9, "AED": 9.9, "USD": 1] }, clock: { self.date("2026-11-29") }, file: file)
        money.setTarget("INR")
        await money.load()
        #expect(money.estimatedCodes == ["RUB"])
        #expect(abs((money.convert(100, from: "RUB") ?? 0) - 80) < 1e-9)       // 100 RUB = 1 USD = 80 INR
        #expect(money.estimatedNote(among: ["RUB", "GBP"]) == "RUB converted at today's rate (estimate)")
        #expect(money.rates["GBP"] == 0.5)                                       // the primary wins
        #expect(abs((money.rates["AED"] ?? 0) - 3.6725) < 1e-9)                  // the peg beats the secondary
        #expect(!money.choices.contains("RUB"))                                  // never offered as a display currency
        let t = money.total([payment(100, "RUB")])
        #expect(t.notConverted == 0 && abs(t.sum - 80) < 1e-9)
        // Kept on disk with its day, so a relaunch still converts and labels it.
        let again = moneyWith(secondary: { nil }, clock: { self.date("2026-11-29") }, file: file)
        again.loadCache()
        #expect(again.estimatedCodes == ["RUB"] && again.secondaryDate == "2026-11-29")
    }

    @Test func withTheSecondaryDownTheCurrencyStaysUnconverted() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        let money = moneyWith(secondary: { nil }, clock: { self.date("2026-11-29") }, file: file)
        money.setTarget("INR")
        await money.load()
        #expect(money.estimatedCodes.isEmpty && money.convert(100, from: "RUB") == nil)
        #expect(money.total([payment(100, "RUB")]).notConverted == 1)
        #expect(money.estimatedNote(among: ["RUB"]) == nil)
    }

    @Test func theSecondaryIsAskedOncePerDayAndAtMostEveryThirtyMinutes() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        let calls = Calls()
        var now = date("2026-11-29")
        let money = moneyWith(secondary: { nil }, calls: calls, clock: { now }, file: file)
        await money.load(); await money.refreshIfStale(); await money.refreshIfStale()
        #expect(calls.count == 1)                                               // failed once: not asked again within 30 minutes
        now = now.addingTimeInterval(1900)
        await money.refreshIfStale()
        #expect(calls.count == 2)
    }

    @Test func anOldEstimateIsDroppedSoTheCurrencyIsFlaggedAgain() async {
        let file = tempFile(); defer { try? FileManager.default.removeItem(at: file) }
        var now = date("2026-11-29")
        let money = moneyWith(secondary: { ["RUB": 100] }, clock: { now }, file: file)
        await money.load()
        #expect(money.estimatedCodes == ["RUB"])
        now = date("2026-12-04")                                                // 5 days later, secondary unreachable
        let later = moneyWith(secondary: { nil }, clock: { now }, file: file)
        later.loadCache()
        #expect(later.estimatedCodes.isEmpty && later.convert(1, from: "RUB") == nil)
    }
}
