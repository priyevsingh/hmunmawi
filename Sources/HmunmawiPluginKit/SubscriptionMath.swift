import Foundation
import HmunmawiProtocol

/// The arithmetic of Apple's daily Subscription report, kept apart from the add-on's network code so it is tested.
public enum SubscriptionMath {
    /// One app on one report day.
    public struct Day: Sendable {
        public var name: String
        public var activePaid = 0
        public var mrrUSD = 0.0          // proceeds, per month
        public var mrrGrossUSD = 0.0     // customer prices (tax included), per month
        public var weeklyMRRUSD = 0.0    // the part of mrrUSD from plans billed every week or more often
        /// Active paying subscriptions not valued (a currency with no rate, no proceeds, or an unknown billing period): in
        /// `activePaid`, not in the MRR. `unpriced` counts the report rows.
        public var unpriced = 0
        public var unpricedActive = 0
        public var countries: [String: Country] = [:]   // where the paying subscribers are, and what each pays
        public init(name: String) { self.name = name }
    }
    public struct Country: Sendable { public var active = 0; public var mrrUSD = 0.0; public init() {} }

    /// Per app: active full-price subscriptions x what one pays per period, scaled to a month.
    public static func summarize(_ rows: [[String: String]], names: [String: String], rates: [String: Double]) -> [String: Day] {

        func usd(_ amount: Double, _ currency: String?) -> Double? {
            let c = (currency ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            if c.isEmpty || c == "USD" { return amount }
            guard let r = rates[c], r > 0 else { return nil }
            return amount / r
        }
        var out: [String: Day] = [:]
        for row in rows {
            guard let appID = row["App Apple ID"], !appID.isEmpty else { continue }
            var d = out[appID] ?? Day(name: names[appID] ?? SalesMath.shortName(row["App Name"] ?? appID))
            let active = Int(row["Active Standard Price Subscriptions"] ?? "") ?? 0
            d.activePaid += active
            var valued = false
            if active > 0, let m = SalesMath.periodMonths(row["Standard Subscription Duration"] ?? "") {
                if let p = Double(row["Developer Proceeds"] ?? ""), let v = usd(p, row["Proceeds Currency"]) {
                    valued = true
                    d.mrrUSD += Double(active) * v / m
                    if m <= 7 / 30.4375 + 1e-9 { d.weeklyMRRUSD += Double(active) * v / m }
                    let c = (row["Country"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
                    if c.count == 2 { d.countries[c, default: Country()].active += active; d.countries[c, default: Country()].mrrUSD += Double(active) * v / m }
                }
                if let p = Double(row["Customer Price"] ?? ""), let v = usd(p, row["Customer Currency"]) { d.mrrGrossUSD += Double(active) * v / m }
            }
            if active > 0, !valued { d.unpriced += 1; d.unpricedActive += active }
            out[appID] = d
        }
        return out
    }
}
