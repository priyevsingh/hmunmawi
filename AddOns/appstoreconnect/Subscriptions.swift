import Foundation
import HmunmawiPluginKit

/// Monthly recurring revenue from Apple's daily Subscription report (Sales and Trends, version 1_3): for each app,
/// active full-price subscriptions × what one subscription pays per period, scaled to a month. Apple's own MRR
/// (App Store Connect Analytics) can't be downloaded; this is the same idea from the report that can.
/// Net = your proceeds after Apple's cut; gross = customer prices. Free trials and intro offers aren't counted.
enum Subscriptions {
    typealias Day = SubscriptionMath.Day

    /// Months in one billing period ("7 Days", "1 Month", "3 Months", "1 Year" …); nil when unknown.
    static func months(_ duration: String) -> Double? { SalesMath.periodMonths(duration) }

    static func summarize(_ rows: [[String: String]], names: [String: String], rates: [String: Double]) -> [String: Day] {
        SubscriptionMath.summarize(rows, names: names, rates: rates)
    }

    /// The newest published day (Apple is usually a day or two behind) plus a 60-day backfill, 12 days a round.
    static func events(vendor: String, apps: [JSONValue], core: Core) async -> [PluginEvent] {
        var names: [String: String] = [:]
        for app in apps { if let id = app[path: "id"]?.string { names[id] = Sales.shortName(app[path: "attributes.name"]?.string ?? id) } }
        guard let rates = await Sales.usdRates(core: core) else { core.log("mrr: exchange rates unavailable, skipped this round"); return [] }
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let f = DateFormatter()
        f.calendar = pacific; f.timeZone = pacific.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let now = Date.now
        var days: [(String, [String: Day])] = []
        // Newest first: the latest day Apple has published (stop at the first one found).
        for back in 1...4 where Budget.left {
            guard let date = pacific.date(byAdding: .day, value: -back, to: now) else { continue }
            let day = f.string(from: date)
            do {
                if let rows = try await Sales.report(vendor: vendor, day: day, core: core, type: "SUBSCRIPTION", version: "1_3") {
                    let paid = rows.filter { (Int($0["Active Standard Price Subscriptions"] ?? "") ?? 0) > 0 }.count
                    if paid > 0 { core.log("mrr \(day): \(paid) paid subscription rows") }
                    days.append((day, summarize(rows, names: names, rates: rates))); break
                }
            } catch { core.log("mrr \(day): \(error)"); break }
        }
        // Backfill older days once each (a mark file per day), so projections have history from the start.
        var fetched = 0
        for back in 2...61 where fetched < 12 && Budget.left {
            guard let date = pacific.date(byAdding: .day, value: -back, to: now) else { continue }
            let day = f.string(from: date)
            if days.contains(where: { $0.0 == day }) { continue }
            let mark = State.file("hm-mrr-\(vendor)-\(day)")
            if FileManager.default.fileExists(atPath: mark.path) { continue }
            fetched += 1
            do {
                if let rows = try await Sales.report(vendor: vendor, day: day, core: core, type: "SUBSCRIPTION", version: "1_3") {
                    days.append((day, summarize(rows, names: names, rates: rates)))
                    Pending.note(mark, "")
                } else if back > 7 {
                    // Not published a week later: Apple has none for that day. A newer day not out yet is tried again.
                    Pending.note(mark, "")
                }
            } catch { core.log("mrr backfill \(day): \(error)") }
        }
        // Every app seen gets a row each day it has a report (0 when no one pays full price that day).
        let seen = Set(days.flatMap { $0.1.keys })
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX"); utc.timeZone = TimeZone(identifier: "UTC"); utc.dateFormat = "yyyy-MM-dd"
        var out: [PluginEvent] = []
        for (day, byApp) in days {
            guard let start = utc.date(from: day) else { continue }
            let stamp = Int64(start.timeIntervalSince1970 * 1000) + 86_400_000 - 1
            for id in seen {
                let d = byApp[id] ?? Day(name: days.lazy.compactMap { $0.1[id]?.name }.first ?? names[id] ?? id)
                out.append(PluginEvent(kind: "subscription.mrr", app: d.name, payload: .object([
                    "day": .string(day), "active_paid": .number(Double(d.activePaid)),
                    "mrr_usd": .number(Sales.round2(d.mrrUSD)), "mrr_gross_usd": .number(Sales.round2(d.mrrGrossUSD)),
                    "weekly_mrr_usd": .number(Sales.round2(d.weeklyMRRUSD)),
                    "unpriced": .number(Double(d.unpriced)), "unpriced_active": .number(Double(d.unpricedActive)),
                    "countries": .object(d.countries.mapValues { .object(["active": .number(Double($0.active)), "mrr_usd": .number(Sales.round2($0.mrrUSD))]) }),
                ]), occurredAt: stamp, dedupeKey: "mrr-\(id)-\(day)"))
            }
        }
        return out
    }
}
