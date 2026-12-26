import Foundation

/// A live estimate of what Apple will pay for purchases newer than its newest daily sales report (which lags about two
/// days), worked out from the live purchase notifications.
///
/// A notification carries the CUSTOMER's price, never Apple's net. So a purchase is turned into money only through a
/// table of what Apple actually paid per unit for that product and customer currency (learned from Apple's own sales
/// rows, `unit_proceeds`). A product and currency the table has never seen is NOT added to the number: it is counted as
/// pending ("waiting for Apple's report"). Nothing here guesses a rate, a commission or a tax.
///
/// Known limits (Apple's own documentation): Customer Price is tax-inclusive and Developer Proceeds is per unit after tax and
/// commission, so the table is right for the SAME product and storefront currency, but Apple's commission drops from 70 to 85
/// percent after one year of paid service (or is 85 percent from the start in the Small Business Program), so a subscriber's
/// renewal can pay more than the table says. A notification's `price` is in milliunits in Apple's payload; the app stores it in
/// units (the stored facts are read as units here). Sales days are Pacific Time (12:00 a.m. to 11:59 p.m. PT) and a day's report
/// is available the following day, generally by 8 a.m. PT.
///
/// Rules: only `Production` notifications; only sales days (America/Los_Angeles dates, Apple's own day) after the report's
/// newest day, so a day Apple's rows already cover is never counted twice. A renewal belongs to its purchase date (it is
/// announced up to a day early), everything else to the notification's time. Apple files a payment near midnight under the day
/// before or after now and then: the report's units per day (`reportedByDay`) show it, so such a payment is neither counted
/// twice nor lost. The unit net is scaled by the price paid when the table knows the price it was learned at (another price of
/// the same product); without that price it is used as it is and counted in `unscaled`, except for a refund, which can be a
/// part of the price and so waits for Apple's report. A free purchase (price 0) is 0; one notification counts once (its uuid).
public struct LiveEarnings: Equatable, Sendable {
    /// Estimated net US dollars of the counted events (refunds taken off).
    public let netUSD: Double
    /// Events turned into money.
    public let counted: Int
    /// Purchases and refunds whose product and currency Apple's table doesn't know yet (not in `netUSD`).
    public let pendingCount: Int
    /// How many of those are refunds.
    public let pendingRefunds: Int
    /// Their customer prices per currency (refunds negative): gross, shown only beside the pending count, never in the net.
    public let pendingGross: [String: Double]
    /// The sales days after the report's newest day that were looked at, first and last (nil: none).
    public let fromDay: String?, toDay: String?
    /// Counted at what Apple paid last, although the price that was for isn't stored: a changed price isn't seen.
    public let unscaled: Int

    public static let kinds: Set<String> = ["revenue.purchase", "revenue.renewal", "revenue.refund", "revenue.refund_reversed"]

    /// Apple's sales day of a moment: the calendar date in Los Angeles (daylight saving included).
    public static func salesDay(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// When the notification happened: its own timestamp (`facts.at`), else when it was stored.
    static func moment(_ e: StoredEvent) -> Date {
        if let at = e.payload[path: "facts.at"]?.string {
            if let d = try? Date(at, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
            if let d = try? Date(at, strategy: .iso8601) { return d }
        }
        return Date(timeIntervalSince1970: Double(e.occurredAt) / 1000)
    }

    /// The moment that decides which day Apple files the money under: a renewal's own purchase date (it is announced up to a day
    /// early), else the notification's time.
    static func moneyMoment(_ e: StoredEvent) -> Date {
        if e.kind == "revenue.renewal", let bought = PayingNow.date(e.payload[path: "facts.purchaseDate"]) { return bought }
        return moment(e)
    }

    /// "<product id>|<CUR>": the key of the tables below.
    static func unitKey(_ e: StoredEvent) -> String {
        "\(e.payload[path: "facts.productId"]?.string ?? "")|\((e.payload[path: "facts.currency"]?.string ?? "").uppercased())"
    }

    private static func isProduction(_ e: StoredEvent) -> Bool { e.payload[path: "facts.environment"]?.string == "Production" }
    private static func price(_ e: StoredEvent) -> Double? { e.payload[path: "facts.price"]?.number }

    /// Live payments Apple filed under a neighbouring day, per unit key, seen from the report's newest day: `early` ones are in
    /// that day already though they belong to the next, `late` ones belong to it but aren't in it yet. The newest four days
    /// are walked, so a payment that was late on one day and filed on the next closes itself.
    static func misfiled(_ events: [StoredEvent], reportedByDay: [String: [String: Double]], newestDay: String) -> (early: [String: Int], late: [String: Int]) {
        guard let end = DayMath.serial(newestDay) else { return ([:], [:]) }
        var live: [String: [String: Int]] = [:], ids: Set<String> = []
        for e in events where (e.kind == "revenue.renewal" || e.kind == "revenue.purchase") && isProduction(e) && (price(e) ?? 0) > 0 {
            guard ids.insert(e.payload[path: "uuid"]?.string ?? "\(e.id)").inserted else { continue }
            live[salesDay(moneyMoment(e)), default: [:]][unitKey(e), default: 0] += 1
        }
        var open: [String: Int] = [:]           // live minus reported, still unexplained: above 0 late, below 0 early
        for serial in (end - 3)...end {
            let day = DayMath.day(fromSerial: serial)
            guard let reported = reportedByDay[day] else { open = [:]; continue }
            let seen = live[day] ?? [:]
            var next: [String: Int] = [:]
            for key in Set(reported.keys).union(seen.keys).union(open.keys) {
                let difference = (seen[key] ?? 0) - Int(reported[key] ?? 0), before = open[key] ?? 0
                // Yesterday's open payment closes against the opposite sign today; what is left is today's own.
                let own = before > 0 && difference < 0 ? min(0, difference + before)
                    : before < 0 && difference > 0 ? max(0, difference + before) : difference
                if own != 0 { next[key] = own }
            }
            open = next
        }
        return (open.filter { $0.value < 0 }.mapValues { -$0 }, open.filter { $0.value > 0 })
    }

    /// `unitProceeds`: "<product id>|<CUR>" -> US dollars Apple pays per unit; `unitPrices`: the customer price each of them was
    /// paid for. `reportedByDay`: day -> units per key in Apple's newest reports (nil: not known). `afterDay`: the report's
    /// newest day. `fromDay`: the window's first day (earlier live days aren't counted).
    public static func estimate(events: [StoredEvent], unitProceeds: [String: Double], unitPrices: [String: Double] = [:],
                                reportedByDay: [String: [String: Double]]? = nil, afterDay: String, fromDay: String? = nil,
                                now: Date) -> LiveEarnings {
        let today = salesDay(now)
        var (early, late) = reportedByDay.map { misfiled(events, reportedByDay: $0, newestDay: afterDay) } ?? ([:], [:])
        var seen: Set<String> = []
        var net = 0.0, counted = 0, pending = 0, pendingRefunds = 0, unscaled = 0
        var gross: [String: Double] = [:]
        var first: String?, last: String?
        for e in events where kinds.contains(e.kind) && isProduction(e) {
            let day = salesDay(moneyMoment(e)), key = unitKey(e)
            let refund = e.kind == "revenue.refund", aboutRefund = refund || e.kind == "revenue.refund_reversed"
            let price = price(e)
            let filedLate = day == afterDay && !aboutRefund && (price ?? 0) > 0 && (late[key] ?? 0) > 0
            guard day > afterDay || filedLate, day <= today, fromDay.map({ day >= $0 }) ?? true, moment(e) <= now.addingTimeInterval(300) else { continue }
            let id = e.payload[path: "uuid"]?.string
                ?? "\(e.payload[path: "facts.at"]?.string ?? "\(e.occurredAt)")|\(e.payload[path: "facts.productId"]?.string ?? "")|\(e.kind)"
            guard seen.insert(id).inserted else { continue }
            if filedLate { late[key, default: 1] -= 1 }
            // Announced on a day the report covers, for a period that starts after it, and in the report already.
            if e.kind == "revenue.renewal", !filedLate, salesDay(moment(e)) <= afterDay, let n = early[key], n > 0 { early[key] = n - 1; continue }
            first = min(first ?? day, day); last = max(last ?? day, day)
            // Free: 0, not pending. A refund without an amount is not free, it is unknown.
            if (price ?? 0) == 0, !(aboutRefund && price == nil) { continue }
            let sign: Double = refund ? -1 : 1, learnedAt = unitPrices[key] ?? 0
            if let unit = unitProceeds[key], unit > 0, learnedAt > 0 || !aboutRefund, let price {
                net += sign * unit * (learnedAt > 0 ? price / learnedAt : 1)
                counted += 1
                if learnedAt <= 0 { unscaled += 1 }
            } else {
                pending += 1
                if aboutRefund { pendingRefunds += 1 }
                gross[String(key.split(separator: "|", omittingEmptySubsequences: false).last ?? ""), default: 0] += sign * (price ?? 0)
            }
        }
        return LiveEarnings(netUSD: net, counted: counted, pendingCount: pending, pendingRefunds: pendingRefunds, pendingGross: gross,
                            fromDay: first, toDay: last, unscaled: unscaled)
    }
}
