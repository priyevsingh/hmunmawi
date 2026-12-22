import Foundation

/// The words on the Money and Reach cards of Today. Kept here, away from the views, so the claims they make can be
/// tested: each sentence says only what its number is.
public enum StoryWords {
    /// "15 people were paying for your apps as of 16 Dec." The count comes from Apple's subscription report, whose
    /// newest day is one or two days old, so the sentence names that day instead of saying "right now". With no report
    /// day known (the count came from somewhere else) it leaves the date out and doesn't claim "now" either.
    /// It starts with the number: the card's highlighter glows "15 people".
    public static func payingSubscribers(_ count: Int, reportDay: String?) -> String {
        guard count > 0 else { return "No paying subscribers yet." }
        let asOf = reportDay.flatMap { MoneyWindow.asOfText(endDay: $0) }
        let who = count == 1 ? "1 person" : "\(count) people"
        guard let asOf else { return "\(who) \(count == 1 ? "is" : "are") paying for your apps." }
        return "\(who) \(count == 1 ? "was" : "were") paying for your apps \(asOf)."
    }

    /// The Reach number is search impressions (Google, Bing) plus YouTube views, not people: the sentence says what was
    /// counted. No figure in it: the big number under the sentence is the figure. Kept under 48 characters so it stays on
    /// one line next to the Money sentence (a wrapped line pushes the Reach figure below Money's and Health's).
    public static let reachSentence = "How often search and YouTube showed your pages."
    public static let reachFooter = "Impressions and views, last 28 days"
    public static let reachInfo = "Times your pages appeared in Google and Bing results (impressions) plus YouTube views, over the last 28 days. "
        + "An impression is a time your page was shown in results, not a visit: your website visitors are counted separately, in the journey further down (Visited)."

    /// "Paying subscribers, last 42 days": the days a chart really covers, taken from its own points.
    public static func spanLabel(_ what: String, _ days: [Date]) -> String {
        guard let a = days.min(), let b = days.max(), b > a else { return what }
        return "\(what), last \(Int((b.timeIntervalSince(a) / 86_400).rounded()) + 1) days"
    }

    /// The points of the last `days` days, counted back from the newest one (a 28-day step never shows 42 days).
    public static func last(_ days: Int, of points: [(Date, Double)]) -> [(Date, Double)] {
        guard let end = points.map(\.0).max() else { return [] }
        return points.filter { $0.0 > end.addingTimeInterval(-Double(days) * 86_400 + 3_600) }
    }
}
