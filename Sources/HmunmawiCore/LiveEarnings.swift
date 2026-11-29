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
/// renewal can pay more than the table says. Apple does not say how a free trial turning into a paid period is signalled, so no
/// conversion rule is invented: a notification with price 0 is zero money. A notification's `price` is in milliunits in Apple's
/// payload; the app stores it in units (the stored facts are read as units here). Sales days are Pacific Time (12:00 a.m. to
/// 11:59 p.m. PT) and a day's report is available the following day, generally by 8 a.m. PT.
///
/// Rules: only `Production` notifications; only sales days (America/Los_Angeles dates, Apple's own day) strictly after
/// the report's newest day, so a day Apple's rows already cover is never counted twice; a refund subtracts the unit net
/// of its product and currency; a free purchase (price 0) is 0; one notification counts once (its uuid).
public struct LiveEarnings: Equatable, Sendable {
    /// Estimated net US dollars of the counted events (refunds taken off).
    public let netUSD: Double
    /// Events turned into money.
    public let counted: Int
    /// Purchases and refunds whose product and currency Apple's table doesn't know yet (not in `netUSD`).
    public let pendingCount: Int
    /// Their customer prices per currency (refunds negative): gross, shown only beside the pending count, never in the net.
    public let pendingGross: [String: Double]
    /// The sales days after the report's newest day that were looked at, first and last (nil: none).
    public let fromDay: String?, toDay: String?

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

    /// `unitProceeds`: "<product id>|<CUR>" -> US dollars Apple pays per unit. `afterDay`: the report's newest day (live
    /// events on or before it are ignored). `fromDay`: the window's first day (earlier live days aren't counted).
    public static func estimate(events: [StoredEvent], unitProceeds: [String: Double], afterDay: String, fromDay: String? = nil,
                                now: Date) -> LiveEarnings {
        let today = salesDay(now)
        var seen: Set<String> = []
        var net = 0.0, counted = 0, pending = 0
        var gross: [String: Double] = [:]
        var first: String?, last: String?
        for e in events where kinds.contains(e.kind) {
            let facts = e.payload[path: "facts"]
            guard facts?[path: "environment"]?.string == "Production" else { continue }
            let at = moment(e)
            let day = salesDay(at)
            guard day > afterDay, day <= today, fromDay.map({ day >= $0 }) ?? true, at <= now.addingTimeInterval(300) else { continue }
            let id = e.payload[path: "uuid"]?.string
                ?? "\(facts?[path: "at"]?.string ?? "\(e.occurredAt)")|\(facts?[path: "productId"]?.string ?? "")|\(e.kind)"
            guard seen.insert(id).inserted else { continue }
            first = min(first ?? day, day); last = max(last ?? day, day)
            let price = facts?[path: "price"]?.number ?? 0
            let currency = (facts?[path: "currency"]?.string ?? "").uppercased()
            let sign: Double = e.kind == "revenue.refund" ? -1 : 1
            if price == 0, e.kind != "revenue.refund" { continue }                       // free: 0, not pending
            if let product = facts?[path: "productId"]?.string, let unit = unitProceeds["\(product)|\(currency)"], unit > 0 {
                net += sign * unit
                counted += 1
            } else {
                pending += 1
                gross[currency, default: 0] += sign * price
            }
        }
        return LiveEarnings(netUSD: net, counted: counted, pendingCount: pending, pendingGross: gross, fromDay: first, toDay: last)
    }
}
