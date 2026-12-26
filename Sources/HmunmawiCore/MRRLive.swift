import Foundation

/// What the live starts and stops since Apple's newest Subscription report day (see `PayingNow` for the rule) mean for MRR.
///
/// Each change is valued with the per-product, per-currency net Apple paid before (`unit_proceeds`) divided by the product's
/// billing period (`unit_months`): the same monthly-equivalent factors as the report-based MRR. Anything that can't be
/// valued is counted in `notValued` and left out of the money, never guessed. It disappears by itself as soon as the next
/// report covers those days.
///
/// Accuracy limits, plainly: a notification that never arrived is missed; whether a discounted introductory or promotional
/// first period counts as "standard price" is not stated by Apple; a change of plan moves the MRR only with the next report;
/// and commission changes after a year.
public struct MRRNowcast: Equatable, Sendable {
    public let added: Int
    public let removed: Int
    /// Added or removed subscriptions that could not be valued (their count is in, their money is not).
    public let notValued: Int
    public let mrrDeltaUSD: Double
    public var activeDelta: Int { added - removed }

    public static func estimate(events: [StoredEvent], unitProceeds: [String: Double], unitMonths: [String: Double],
                                afterDay: String, now: Date) -> MRRNowcast {
        let today = LiveEarnings.salesDay(now)
        var added = 0, removed = 0, notValued = 0, delta = 0.0
        for c in PayingNow.changes(events.filter { LiveEarnings.moment($0) <= now.addingTimeInterval(300) }) {
            let day = LiveEarnings.salesDay(c.at)
            guard day > afterDay, day <= today else { continue }
            if c.delta > 0 { added += 1 } else { removed += 1 }
            if let unit = unitProceeds[c.unitKey], unit > 0, let months = unitMonths[c.unitKey], months > 0 { delta += Double(c.delta) * unit / months }
            else { notValued += 1 }
        }
        return MRRNowcast(added: added, removed: removed, notValued: notValued, mrrDeltaUSD: delta)
    }
}

/// Everything the MRR line says besides the report's own number, built from the stored rows and notifications.
public struct MRRNotes: Equatable, Sendable {
    /// Active paying subscriptions on the newest report day that were not valued (no rate, no proceeds, unknown period).
    public let unpricedActive: Int
    /// Share of the newest day's MRR that comes from weekly plans; nil without the figure.
    public let weeklyShare: Double?
    /// The count with the live changes, and which subscriptions renew by themselves: the same source every screen uses.
    public let paying: PayingNow
    /// Subscriptions with auto-renew switched off that are still active until they expire.
    public var lapsing: Int { paying.autoRenewOff }
    public let baseDay: String?
    public let baseMRR: Double
    public let baseActive: Int
    public let live: MRRNowcast?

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
        var nowcast: MRRNowcast?
        if let day = latest?.day {
            let n = MRRNowcast.estimate(events: liveEvents, unitProceeds: unitProceeds, unitMonths: unitMonths, afterDay: day, now: now)
            if n.added + n.removed > 0 { nowcast = n }
        }
        return MRRNotes(unpricedActive: unpriced, weeklyShare: hasWeekly && total > 0 ? weekly / total : nil,
                        paying: PayingNow.make(reported: latest?.active ?? 0, reportDay: latest?.day, events: liveEvents, now: now),
                        baseDay: latest?.day, baseMRR: latest?.mrr ?? 0, baseActive: latest?.active ?? 0, live: nowcast)
    }

    /// The sentences that go after the MRR figure. `money` formats US dollars in the person's currency.
    public func sentences(money: (Double) -> String) -> String {
        var out = ""
        if unpricedActive > 0 { out += " + \(unpricedActive) subscription\(unpricedActive == 1 ? "" : "s") not valued (no exchange rate or billing period), so the real MRR is higher." }
        if let share = weeklyShare, share > Self.weeklyShareLimit {
            out += " Weekly plans are \(Int((share * 100).rounded())) percent of this MRR and are counted at 4.35 times their weekly net, so one new weekly subscriber moves it a lot."
        }
        if let renew = paying.autoRenewText { out += " Auto-renew: \(renew) (from the last 8 days of notifications)." }
        if lapsing > 0 { out += " \(lapsing) set to lapse, still active until \(lapsing == 1 ? "it expires" : "they expire")." }
        if let live, let day = baseDay.flatMap(DayMath.short) {
            let d = live.activeDelta
            out += " Live estimate since Apple's report of \(day): \(d >= 0 ? "+" : "-")\(abs(d)) active, MRR about \(money(baseMRR + live.mrrDeltaUSD))"
            if live.notValued > 0 { out += ", + \(live.notValued) not valued" }
            out += ". It misses a notification that never arrived, and it goes away when Apple's next report covers these days."
        }
        return out
    }
}
