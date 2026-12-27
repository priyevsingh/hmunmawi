import Foundation
import HmunmawiProtocol

/// What a card's ⓘ says: what is counted (written once, by hand), and the period, the source and the "as of" time,
/// which are read from the very records the number was made from. So the text can't go on naming an old source or date.
public struct CardFacts: Sendable, Equatable {
    public var counts: String
    public var period: String?
    public var sources: [String]
    public var asOf: Date?

    public init(_ counts: String, period: String? = nil, sources: [String] = [], asOf: Date? = nil) {
        self.counts = counts; self.period = period; self.sources = sources; self.asOf = asOf
    }

    /// From stored records: every source that sent one, and the newest record's time. `days` are the days the card draws.
    public init(_ counts: String, events: [StoredEvent], days: [Date] = [], period: String? = nil) {
        self.init(counts, period: period ?? Self.span(days),
                  sources: Set(events.map { SourceNames.name($0.source) }).sorted(),
                  asOf: events.map(\.occurredAt).max().map { Date(timeIntervalSince1970: Double($0) / 1000) })
    }

    /// "1 Dec to 21 Dec (21 days)": the first and last day really in the numbers.
    public static func span(_ days: [Date], locale: Locale = .current) -> String? {
        guard let a = days.min(), let b = days.max() else { return nil }
        let style = Date.FormatStyle(locale: locale).day().month(.abbreviated)
        guard b.timeIntervalSince(a) >= 43_200 else { return a.formatted(style) }
        let year = Calendar.current.isDate(a, equalTo: b, toGranularity: .year) ? style : style.year()
        return "\(a.formatted(year)) to \(b.formatted(year)) (\(Int((b.timeIntervalSince(a) / 86_400).rounded()) + 1) days)"
    }

    public func text(locale: Locale = .current) -> String {
        var lines = [counts]
        if let period, !period.isEmpty { lines.append("Period: \(period)") }
        lines.append("Source: " + (sources.isEmpty ? "nothing connected has sent this yet" : sources.joined(separator: ", ")))
        if let asOf {
            lines.append("As of: " + asOf.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated).hour().minute()))
        }
        return lines.joined(separator: "\n")
    }
}

/// A record's source id in words. Add-on ids carry the name their manifest shows (a test compares them).
public enum SourceNames {
    public static let known: [String: String] = [
        "appstoreconnect": "App Store Connect", "appstoreconnect-webhook": "App Store Connect", "applepublic": "Apple's public App Store page",
        "live": "Apple's live sale notices", "scriptfeed": "Script feed", "sentry": "Sentry", "posthog": "PostHog", "revenuecat": "RevenueCat",
        "searchconsole": "Google Search Console", "bing": "Bing Webmaster Tools", "youtube": "YouTube", "x": "X", "x-api": "X (official API)", "xfile": "your X numbers file",
        "cloudflare": "Cloudflare", "vercel": "Vercel", "macjobs": "Mac jobs", "mail": "your mail", "imessage": "iMessage", "ntfy": "ntfy push",
        "demo": "sample data", "hmunmawi": "Hmunmawi on this Mac", "app": "Hmunmawi on this Mac", "story": "Hmunmawi on this Mac",
        "routine": "Hmunmawi on this Mac",
    ]
    public static func name(_ id: String) -> String { known[id] ?? id }
}
