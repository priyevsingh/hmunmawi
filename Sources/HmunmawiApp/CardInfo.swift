import HmunmawiCore
import HmunmawiProtocol
import SwiftUI

/// The ⓘ texts of the main cards. The words say what is counted; period, source and date come from the records the
/// card itself is drawn from.
@MainActor enum CardInfo {
    static func facts(_ model: AppModel, _ counts: String, _ kinds: [String], app: String? = nil,
                      days: [Date] = [], period: String? = nil) -> String {
        var records = kinds.flatMap(model.snapshots)
        if let app { records = records.filter { $0.app == app } }
        // Single happenings (a sale, a review) aren't snapshots: the loaded list has them.
        if records.isEmpty { records = model.events.filter { kinds.contains($0.kind) && (app == nil || $0.app == app) } }
        return CardFacts(counts, events: records, days: days, period: period).text()
    }

    static func health(_ model: AppModel) -> String {
        guard !model.crashTrend.isEmpty else {
            return CardFacts("Whether your connections, Mac jobs and alerts work. The crash-free share appears once a crash reporter is connected.",
                             sources: ["Hmunmawi on this Mac"], asOf: .now).text()
        }
        let used = model.events.filter { $0.kind == "crash.daily" }
        return CardFacts("The share of sessions that ended without a crash, all apps together, on the newest day. The small chart shows each day.",
                         events: used, days: model.crashTrend.map(\.0)).text()
    }

    static func week(_ model: AppModel) -> String {
        let from = Date.now.addingTimeInterval(-7 * 86_400)
        let kinds: Set<String> = ["revenue.purchase", "revenue.renewal", "revenue.cancelled", "review.new", "testflight.feedback"]
        let used = model.events.filter { kinds.contains($0.kind) && Double($0.occurredAt) / 1000 > from.timeIntervalSince1970 }
        var f = CardFacts("Sales and renewals (what customers paid, before Apple's cut), cancellations, new reviews and TestFlight feedback, plus this week's wins, worries and releases.",
                          events: used, period: "the last 7 days, up to now")
        if used.isEmpty { f.sources = ["Hmunmawi on this Mac"]; f.asOf = .now }
        return f.text()
    }

    static func searchHealth(_ report: SearchHealthReport?) -> String {
        let day = (report?.generated).flatMap(SearchHealth.date)
        return CardFacts("Problems that keep pages out of Google, Bing and AI answers. High: needs attention, pages can't be found or shown. Moderate: worth fixing, it costs you visits. Minor: a small improvement. The dot takes the worst level.",
                         period: "problems open at the last check", sources: report == nil ? [] : ["your search health file"], asOf: day).text()
    }

    static func rivals(_ watch: Competitors) -> String {
        CardFacts("Rating, number of ratings, price and version of the apps you watch, and what changed between the last two daily checks.",
                  period: watch.countries.isEmpty ? nil : "each day, in the App Stores of " + watch.countries.map { $0.uppercased() }.joined(separator: ", "),
                  sources: [SourceNames.name("applepublic")], asOf: watch.lastRun).text()
    }

    static func macDay(_ runs: [AutomationDay.Run]) -> String {
        CardFacts("Each bead is one planned run today: Mac jobs, Hmunmawi's own routines and any list you added. Orange means the run failed or didn't happen.",
                  period: Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) + ", midnight to midnight",
                  sources: ["launchd (macOS)", "Hmunmawi on this Mac"], asOf: .now).text()
    }

    static func alwaysOn() -> String {
        CardFacts("Helpers that run all the time or answer when something happens. Green: running or fine. Red: stopped or missing.",
                  period: "right now", sources: ["launchd (macOS)", "Hmunmawi on this Mac"], asOf: .now).text()
    }

    static func menuBar(_ model: AppModel) -> String {
        let kinds = MenuBarFacts.saleKinds.union(["revenue.refund", "review.new"])
        let today = model.events.filter { kinds.contains($0.kind) && Calendar.current.isDateInToday(Date(timeIntervalSince1970: Double($0.occurredAt) / 1000)) }
        var f = CardFacts("What customers paid today before Apple's cut, the number of sales and renewals, refunds and new reviews.",
                          events: today, period: "today since midnight")
        if today.isEmpty { f.sources = ["your connections: none has reported a sale or review today"] }
        return f.text()
    }
}
