import Foundation

/// A live estimate of how the number of ACTIVE PAID subscriptions and the MRR have moved since Apple's newest
/// Subscription report day, from live server notifications.
///
/// Base = the newest report day. Added: a paid SUBSCRIBED notification (price above 0, an auto-renewable subscription)
/// on a sales day (Pacific) after the base day. Removed: an EXPIRED notification of a non-trial subscription after it.
/// Both are valued with the per-product, per-currency net Apple paid before (`unit_proceeds`) divided by the product's
/// billing period (`unit_months`): the same monthly-equivalent factors as the report-based MRR. Anything that can't be
/// valued is counted in `notValued` and left out of the money, never guessed. It disappears by itself as soon as the next
/// report covers those days.
///
/// Accuracy limits, plainly: a notification that never arrived is missed; a free trial turning into a paid period is not
/// counted (Apple does not say how that is signalled); whether subscriptions in Billing Retry or a Grace Period sit inside
/// Apple's "Active Standard Price Subscriptions" is not stated by Apple (unverified; both are 0 at the time of writing);
/// whether a discounted introductory or promotional first period counts as "standard price" is not stated either; an
/// EXPIRED notification carries no currency, so removals usually can't be valued; and commission changes after a year.
public struct SubscriberNowcast: Equatable, Sendable {
    public let added: Int
    public let removed: Int
    /// Added or removed subscriptions that could not be valued (their count is in, their money is not).
    public let notValued: Int
    public let mrrDeltaUSD: Double
    public var activeDelta: Int { added - removed }

    public static func estimate(events: [StoredEvent], unitProceeds: [String: Double], unitMonths: [String: Double],
                                afterDay: String, now: Date) -> SubscriberNowcast {
        let today = LiveEarnings.salesDay(now)
        var seen: Set<String> = []
        var added = 0, removed = 0, notValued = 0, delta = 0.0
        for e in events where e.kind == "revenue.purchase" || e.kind == "revenue.expired" {
            let facts = e.payload[path: "facts"]
            guard facts?[path: "environment"]?.string == "Production",
                  facts?[path: "transactionType"]?.string == "Auto-Renewable Subscription" else { continue }
            let at = LiveEarnings.moment(e), day = LiveEarnings.salesDay(at)
            guard day > afterDay, day <= today, at <= now.addingTimeInterval(300) else { continue }
            let id = e.payload[path: "uuid"]?.string ?? "\(facts?[path: "at"]?.string ?? "\(e.occurredAt)")|\(facts?[path: "productId"]?.string ?? "")|\(e.kind)"
            guard seen.insert(id).inserted else { continue }
            let isAdd = e.kind == "revenue.purchase"
            if isAdd {
                guard facts?[path: "notificationType"]?.string == "SUBSCRIBED", (facts?[path: "price"]?.number ?? 0) > 0 else { continue }
            } else if facts?[path: "trial"] == .bool(true) { continue }                  // a trial that ran out was never counted as paid
            let key = "\(facts?[path: "productId"]?.string ?? "")|\((facts?[path: "currency"]?.string ?? "").uppercased())"
            if isAdd { added += 1 } else { removed += 1 }
            if let unit = unitProceeds[key], unit > 0, let months = unitMonths[key], months > 0 {
                delta += (isAdd ? 1 : -1) * unit / months
            } else { notValued += 1 }
        }
        return SubscriberNowcast(added: added, removed: removed, notValued: notValued, mrrDeltaUSD: delta)
    }
}

/// Everything the MRR line says besides the report's own number, built from the stored rows and notifications.
public struct MRRNotes: Equatable, Sendable {
    /// Active paying subscriptions on the newest report day that were not valued (no rate, no proceeds, unknown period).
    public let unpricedActive: Int
    /// Share of the newest day's MRR that comes from weekly plans; nil without the figure.
    public let weeklyShare: Double?
    /// Subscriptions with auto-renew switched off that are still active until they expire (see `lapsing`).
    public let lapsing: Int
    public let baseDay: String?
    public let baseMRR: Double
    public let baseActive: Int
    public let live: SubscriberNowcast?

    /// Share of weekly plans above which MRR is mostly an artefact of the weekly factor (a week is 4.35 times a week's net).
    public static let weeklyShareLimit = 0.5

    public static func make(mrrRows: [StoredEvent], latest: MRRModel.Point?, liveEvents: [StoredEvent], unitProceeds: [String: Double],
                            unitMonths: [String: Double], now: Date) -> MRRNotes {
        let newest = mrrRows.compactMap { $0.payload[path: "day"]?.string }.max()
        let onDay = mrrRows.filter { $0.payload[path: "day"]?.string == newest }
        let unpriced = onDay.reduce(0) { $0 + Int($1.payload[path: "unpriced_active"]?.number ?? 0) }
        let total = onDay.reduce(0.0) { $0 + ($1.payload[path: "mrr_usd"]?.number ?? 0) }
        let hasWeekly = onDay.contains { $0.payload[path: "weekly_mrr_usd"] != nil }
        let weekly = onDay.reduce(0.0) { $0 + ($1.payload[path: "weekly_mrr_usd"]?.number ?? 0) }
        var nowcast: SubscriberNowcast?
        if let day = latest?.day {
            let n = SubscriberNowcast.estimate(events: liveEvents, unitProceeds: unitProceeds, unitMonths: unitMonths, afterDay: day, now: now)
            if n.added + n.removed > 0 { nowcast = n }
        }
        return MRRNotes(unpricedActive: unpriced, weeklyShare: hasWeekly && total > 0 ? weekly / total : nil, lapsing: lapsing(liveEvents, now: now),
                        baseDay: latest?.day, baseMRR: latest?.mrr ?? 0, baseActive: latest?.active ?? 0, live: nowcast)
    }

    /// Subscriptions set to lapse: auto-renew off in the newest notification of the last 7 days and an expiry date still
    /// ahead (Production, paid, not a trial). Apple's transaction id is not stored, so one subscription is told apart by its
    /// product and first purchase time: two bought in the same second would count as one. Older notifications are not seen,
    /// so a subscription that switched auto-renew off more than 7 days ago is not counted.
    public static func lapsing(_ events: [StoredEvent], now: Date) -> Int {
        var newest: [String: (at: Date, off: Bool, trial: Bool, expires: Date?, expired: Bool)] = [:]
        for e in events where e.kind.hasPrefix("revenue.") {
            let f = e.payload[path: "facts"]
            guard f?[path: "environment"]?.string == "Production", f?[path: "transactionType"]?.string == "Auto-Renewable Subscription",
                  let status = f?[path: "autoRenewStatus"]?.number, let product = f?[path: "productId"]?.string,
                  let first = f?[path: "originalPurchaseDate"]?.string else { continue }
            let at = LiveEarnings.moment(e)
            guard at <= now.addingTimeInterval(300), now.timeIntervalSince(at) <= 7 * 86_400 else { continue }
            let key = product + "|" + first
            if let have = newest[key], have.at >= at { continue }
            let expires = f?[path: "expiresDate"]?.string.flatMap { (try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date($0, strategy: .iso8601)) }
            newest[key] = (at, status == 0, f?[path: "trial"] == .bool(true), expires, e.kind == "revenue.expired")
        }
        return newest.values.filter { $0.off && !$0.trial && !$0.expired && ($0.expires.map { $0 > now } ?? false) }.count
    }

    /// The sentences that go after the MRR figure. `money` formats US dollars in the person's currency.
    public func sentences(money: (Double) -> String) -> String {
        var out = ""
        if unpricedActive > 0 { out += " + \(unpricedActive) subscription\(unpricedActive == 1 ? "" : "s") not valued (no exchange rate or billing period), so the real MRR is higher." }
        if let share = weeklyShare, share > Self.weeklyShareLimit {
            out += " Weekly plans are \(Int((share * 100).rounded())) percent of this MRR and are counted at 4.35 times their weekly net, so one new weekly subscriber moves it a lot."
        }
        if lapsing > 0 { out += " \(lapsing) set to lapse, still active until they expire (from the last 7 days of notifications; matched by product and first purchase time)." }
        if let live, let day = baseDay.flatMap(DayMath.short) {
            let d = live.activeDelta
            out += " Live estimate since Apple's report of \(day): \(d >= 0 ? "+" : "-")\(abs(d)) active, MRR about \(money(baseMRR + live.mrrDeltaUSD))"
            if live.notValued > 0 { out += ", + \(live.notValued) not valued" }
            out += ". It misses a notification that never arrived, free trials turning paid and subscriptions in a grace or billing-retry period, and it goes away when Apple's next report covers these days."
        }
        return out
    }
}
