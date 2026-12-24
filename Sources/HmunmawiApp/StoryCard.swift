import HmunmawiCore
import SwiftUI

/// Today's story as one card: the day in a sentence, then the engine's wins, worries and next steps.
struct TodaysStoryCard: View {
    let model: AppModel

    var body: some View {
        let summary = storySummary(model)
        let todayGross = LastSeen.earnedToday(model).sum
        let subs = model.mrr?.total.latest.map(\.active)
        let crashFree = model.crashTrend.last?.1
        let openReviews = OpenReview.all(model).rows.count
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                IconBadge(symbol: "text.book.closed.fill", tint: Brand.Category.web, size: 24)
                Text("TODAY'S STORY").font(.callout.weight(.bold)).foregroundStyle(Brand.Category.web)
            }
            headline(summary).font(.title).fixedSize(horizontal: false, vertical: true)
            if let n = summary.number { Text(n).font(.callout).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                if todayGross > 0 {
                    pulseChip("Today gross", Money.shared.format(todayGross, from: Money.shared.target, decimals: 0), tint: Brand.Category.money)
                }
                if let subs, subs > 0 {
                    pulseChip("Active subs", subs.formatted(), tint: Brand.Category.users)
                }
                if let crashFree {
                    pulseChip("Crash-free", String(format: "%.1f%%", crashFree), tint: crashFree >= 98 ? Brand.good : Brand.caution)
                }
                if openReviews > 0 {
                    pulseChip("Open reviews", "\(openReviews)", tint: Brand.Category.users)
                }
                if !model.visibleWaiting.isEmpty {
                    pulseChip("Needs OK", "\(model.visibleWaiting.count)", tint: Brand.caution)
                }
                if let latest = model.events.first?.occurredAt {
                    pulseChip("Latest event", Ago.text(millis: latest), tint: .secondary)
                }
            }
            StoryBoard(model: model, embedded: true)
        }
    }

    private func cleanHeadline(_ text: String) -> String {
        text.replacingOccurrences(of: " (that country only; the app's overall average is on its card)", with: "")
    }

    private func pulseChip(_ label: String, _ value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.quaternary.opacity(0.45), in: Capsule())
    }

    /// The win's key words glow green, the worry's orange-red; the rest is normal text.
    private func headline(_ s: (statement: String, number: String?, win: String?, worry: String?)) -> Text {
        switch (s.win, s.worry) {
        case let (w?, b?): Text("\(Kit.glow(cleanHeadline(w), tint: Brand.good))\(Text(", but ").foregroundStyle(.primary))\(Kit.glow(cleanHeadline(b), tint: Brand.caution))")
        case let (w?, nil): Kit.glow(cleanHeadline(w), tint: Brand.good)
        case let (nil, b?): Kit.glow(cleanHeadline(b), tint: Brand.caution)
        default: Text(cleanHeadline(s.statement))
        }
    }
}
