import Foundation

/// When your Apple Developer Program membership renews. Apple's API doesn't share this date, so it comes from two
/// places: the date you type in the app (Automations → Expiry watchdog), which works for everyone, and a date a feed
/// provides (a bot or a developer-account file). What you typed wins, so a renewal is one edit that every screen follows.
public enum MembershipDate {
    public enum Source: Equatable, Sendable { case typed, feed }
    public struct Value: Equatable, Sendable {
        public var date: Date, source: Source
        public init(date: Date, source: Source) { self.date = date; self.source = source }
    }

    /// "2027-12-10" (or a longer ISO date, only the day counts) -> noon UTC of that day, like the other date rows.
    public static func parse(_ text: String?) -> Date? {
        guard let t = text, t.count >= 10 else { return nil }
        return try? Date(String(t.prefix(10)) + "T12:00:00Z", strategy: .iso8601)
    }

    /// The date to show and watch: the typed one, else the feed's.
    public static func effective(typed: Date?, feed: String?) -> Value? {
        if let typed { return Value(date: typed, source: .typed) }
        return parse(feed).map { Value(date: $0, source: .feed) }
    }

    /// Where you set it, for the text next to a date that is due or past.
    public static let whereToSet = "Automations → Expiry watchdog → the sliders button"

    /// The line under the date on the Health row.
    public static func note(for v: Value, fee: String?, now: Date = .now) -> String? {
        let days = Calendar.current.dateComponents([.day], from: now, to: v.date).day ?? 999
        var parts: [String] = []
        if let fee, !fee.isEmpty { parts.append(fee) }
        if v.source == .typed { parts.append("the date you entered") }
        if days <= 30 { parts.append("renewed already? Set the new date in \(whereToSet)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
