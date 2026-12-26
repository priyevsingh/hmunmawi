import Foundation

/// How many people are paying right now: the count in Apple's newest subscription report (a day or two old) plus what live
/// purchase notifications say has changed since that report's day.
///
/// The rule, per subscription (told apart by app, first purchase time and storefront, because no transaction id is stored):
/// - a paid start counts +1; a paid renewal counts only when it recovers a failed payment, is the first payment after a free
///   trial, or belongs to a subscription that was taken off before;
/// - an expiry or a failed payment counts -1 (a grace period too: Apple's paying count leaves those out), once, and never
///   for a trial;
/// - a refund counts -1 only while the refunded period is the current one, and a reversed refund puts it back;
/// - lifetime purchases, plan changes and Family Sharing copies change nothing.
///
/// Days are Apple's sales days (Pacific), so a day the report covers is never counted twice, and any mistake (a notification
/// that never arrived, two subscriptions started in the same second in one country) corrects itself with the next report.
///
/// Notifications without the fields the rule needs give no live figure: the count is then Apple's own, with its day.
public struct PayingNow: Equatable, Sendable {
    /// One subscription that started (+1) or stopped (-1) paying.
    public struct Change: Equatable, Sendable {
        public let at: Date
        public let delta: Int
        /// "<product id>|<CUR>", the key of the table that says what Apple pays for it.
        public let unitKey: String
    }

    /// Apple's count, and the newest day of the report it comes from ("2026-11-27").
    public let reported: Int
    public let reportDay: String?
    /// `reported` plus the live changes; the same as `reported` when `live` is false.
    public let now: Int
    /// Live notifications with every needed field are part of `now`.
    public let live: Bool
    /// Subscriptions whose newest notification says auto-renew is on, or off (still paid for until they expire).
    public let autoRenewOn: Int, autoRenewOff: Int
    /// Paying, but without a notification recent enough to know.
    public var autoRenewUnknown: Int { max(0, now - autoRenewOn - autoRenewOff) }

    /// The notifications kept in memory go back about this many days: an older report can't be brought up to date from them.
    static let maxGapDays = MoneyWindow.maxLiveGapDays
    /// The longest free trial whose first payment is recognised without having seen the trial start.
    static let longestTrial: TimeInterval = 8 * 86_400

    public static func make(reported: Int, reportDay: String?, events: [StoredEvent], now: Date) -> PayingNow {
        let seen = events.filter { usable($0) && LiveEarnings.moment($0) <= now.addingTimeInterval(300) }
        let renew = autoRenew(seen, now: now)
        guard let reportDay, !seen.isEmpty, let gap = DayMath.between(reportDay, LiveEarnings.salesDay(now)), gap <= maxGapDays else {
            return PayingNow(reported: reported, reportDay: reportDay, now: reported, live: false, autoRenewOn: renew.on, autoRenewOff: renew.off)
        }
        let delta = changes(seen).filter { LiveEarnings.salesDay($0.at) > reportDay }.reduce(0) { $0 + $1.delta }
        return PayingNow(reported: reported, reportDay: reportDay, now: max(0, reported + delta), live: true,
                         autoRenewOn: renew.on, autoRenewOff: renew.off)
    }

    /// Every start and stop in these notifications (any apps, any order), oldest first.
    public static func changes(_ events: [StoredEvent]) -> [Change] {
        struct Subscription {
            enum Off { case ended, failed, refunded }
            var off: Off?
            var paid = false            // a payment was seen
            var ends: [Date] = []       // the period ends seen
        }
        var subscriptions: [String: Subscription] = [:]
        var out: [Change] = []
        var ids: Set<String> = []
        let sorted = events.filter(usable).map { ($0, LiveEarnings.moment($0)) }.sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }
        for (event, at) in sorted {
            if let id = event.payload[path: "uuid"]?.string, !ids.insert(id).inserted { continue }
            guard let facts = event.payload[path: "facts"], let type = facts[path: "notificationType"]?.string else { continue }
            let subtype = facts[path: "subtype"]?.string
            let trial = facts[path: "trial"] == .bool(true), paid = (facts[path: "price"]?.number ?? 0) > 0
            let end = date(facts[path: "expiresDate"]), start = date(facts[path: "purchaseDate"]), first = date(facts[path: "originalPurchaseDate"])
            let key = subscriptionKey(event)
            var s = subscriptions[key] ?? Subscription()
            // The period this notification is about is still running, and it is the newest one seen.
            let current = end.map { e in e > at && !s.ends.contains { $0 > e } } ?? false
            var delta = 0
            switch type {
            case "SUBSCRIBED" where paid:
                delta = 1
                s.off = nil
            case "DID_RENEW" where paid:
                var afterTrial = false
                if let start, let first, let end, !s.paid {
                    let wait = start.timeIntervalSince(first)
                    afterTrial = wait > 0 && wait <= longestTrial && end.timeIntervalSince(start) > longestTrial
                }
                if subtype == "BILLING_RECOVERY" || afterTrial || s.off != nil { delta = 1 }
                s.off = nil
            case "EXPIRED" where !trial && subtype != "BILLING_RETRY" && s.off == nil:
                // Announced more than a day late, it was over (and out of Apple's count) before.
                if end.map({ at.timeIntervalSince($0) <= 86_400 }) ?? true { delta = -1; s.off = .ended }
            case "DID_FAIL_TO_RENEW" where !trial && s.off == nil:
                delta = -1
                s.off = .failed
            case "REFUND" where !trial && s.off == nil && current:
                delta = -1
                s.off = .refunded
            case "REFUND_REVERSED" where (s.off == nil || s.off == .refunded) && current:
                delta = 1
                s.off = nil
            default: break
            }
            if paid, type == "SUBSCRIBED" || type == "DID_RENEW" { s.paid = true }
            if let end { s.ends.append(end) }
            subscriptions[key] = s
            if delta != 0 { out.append(Change(at: at, delta: delta, unitKey: LiveEarnings.unitKey(event))) }
        }
        return out
    }

    /// The newest notification of each subscription that is still inside a paid period decides.
    static func autoRenew(_ events: [StoredEvent], now: Date) -> (on: Int, off: Int) {
        var newest: [String: (at: Date, event: StoredEvent)] = [:]
        for e in events where usable(e) {
            let key = subscriptionKey(e), at = LiveEarnings.moment(e)
            if let have = newest[key], (have.at, have.event.id) >= (at, e.id) { continue }
            newest[key] = (at, e)
        }
        var on = 0, off = 0
        for (_, e) in newest.values {
            guard let facts = e.payload[path: "facts"], facts[path: "trial"] != .bool(true),
                  !["EXPIRED", "DID_FAIL_TO_RENEW", "GRACE_PERIOD_EXPIRED", "REFUND"].contains(facts[path: "notificationType"]?.string ?? ""),
                  let end = date(facts[path: "expiresDate"]), end > now, let status = facts[path: "autoRenewStatus"]?.number else { continue }
            if status == 1 { on += 1 } else { off += 1 }
        }
        return (on, off)
    }

    /// A subscription's real notification with the fields the rule reads. A worker of your own that forwards fewer fields
    /// (no notification type or environment) never counts.
    static func usable(_ e: StoredEvent) -> Bool {
        guard e.kind.hasPrefix("revenue."), let facts = e.payload[path: "facts"], facts[path: "notificationType"]?.string != nil,
              facts[path: "environment"]?.string == "Production" else { return false }
        if let type = facts[path: "transactionType"]?.string, !type.contains("Auto-Renewable") { return false }
        return facts[path: "inAppOwnershipType"]?.string != "FAMILY_SHARED"
    }

    private static func subscriptionKey(_ e: StoredEvent) -> String {
        "\(e.app ?? "")|\(e.payload[path: "facts.originalPurchaseDate"]?.string ?? "")|\(e.payload[path: "facts.storefront"]?.string ?? "")"
    }

    static func date(_ v: JSONValue?) -> Date? {
        guard let s = v?.string else { return nil }
        return (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    }

    // MARK: words

    /// "7 paying now, 6 in Apple's report of 27 Nov." or, without live notifications, only Apple's count with its day.
    public var sentence: String {
        guard live, let reportNote else { return StoryWords.payingSubscribers(reported, reportDay: reportDay) }
        return "\(now) paying now, \(reportNote)."
    }
    /// "6 in Apple's report of 27 Nov": what stands beside a live count.
    public var reportNote: String? { reportDay.flatMap(DayMath.short).map { "\(reported) in Apple's report of \($0)" } }
    /// "4 on, 1 off, 2 unknown"; nil when no notification says anything about it.
    public var autoRenewText: String? {
        autoRenewOn + autoRenewOff > 0 ? "\(autoRenewOn) on, \(autoRenewOff) off" + (autoRenewUnknown > 0 ? ", \(autoRenewUnknown) unknown" : "") : nil
    }
}
