import AppKit
import HmunmawiCore
import SwiftUI

/// Weekly story: the week in one short, shareable read: money, people, wins, worries, what shipped and what's
/// next. Built from the app's own data; "Sort it for me: Polish" asks the AI for a friendlier version. The story is
/// read-only text here; Copy puts it on the clipboard. Nothing is posted anywhere.
@MainActor enum WeeklyStory {
    static func facts(_ model: AppModel) -> [String] {
        let money = Money.shared
        let weekAgo = Millis(Date.now.addingTimeInterval(-7 * 86_400).timeIntervalSince1970 * 1000)
        let week = model.events.filter { $0.occurredAt > weekAgo }
        var out: [String] = []
        let sales = week.filter { ["revenue.purchase", "revenue.renewal"].contains($0.kind) }
        let paid = money.total(sales)
        if !sales.isEmpty { out.append("\(sales.count) sale\(sales.count == 1 ? "" : "s") and renewals, about \(money.format(paid.sum, from: money.target, decimals: 0)) in prices paid, before Apple's cut\(Money.notConvertedNote(paid.notConverted))") }
        let cancels = week.filter { $0.kind == "revenue.cancelled" }.count
        if cancels > 0 { out.append("\(cancels) cancellation\(cancels == 1 ? "" : "s")") }
        let reviews = week.filter { $0.kind == "review.new" }
        if !reviews.isEmpty {
            let avg = reviews.compactMap { $0.payload[path: "rating"]?.number }.reduce(0, +) / Double(max(1, reviews.count))
            out.append("\(reviews.count) new review\(reviews.count == 1 ? "" : "s"), averaging \(String(format: "%.1f", avg))★")
        }
        for f in model.findings.prefix(4) {
            // A source's pseudo-app ("All channels", "All apps") isn't a name worth printing.
            let app = f.app.flatMap { $0.lowercased().hasPrefix("all ") ? nil : $0 }
            out.append((f.lane == .win ? "Win: " : f.lane == .worry ? "Worry: " : "") + (app.map { "\($0): " } ?? "") + StoryCards.headline(f))
        }
        for r in ComingSoon.releases(model) where !r.parked { out.append("\(r.app) \(r.version ?? ""): \(r.status.prefix(1).lowercased() + r.status.dropFirst())") }
        let tf = week.filter { $0.kind == "testflight.feedback" }.count
        if tf > 0 { out.append("\(tf) TestFlight feedback item\(tf == 1 ? "" : "s")") }
        return out
    }

    struct Snapshot: Equatable {
        enum Lane: Equatable { case win, worry, release }

        struct Highlight: Identifiable, Equatable {
            let id: String
            let lane: Lane
            let badge: String
            let app: String?
            let text: String
        }

        let periodLabel: String
        let salesCount: Int
        let grossFormatted: String?
        let notConvertedNote: String
        let cancellations: Int
        let reviewCount: Int
        let reviewAvg: Double?
        let testFlightCount: Int
        let highlights: [Highlight]

        var hasKPIs: Bool {
            salesCount > 0 || reviewCount > 0 || cancellations > 0 || testFlightCount > 0
        }
    }

    static func snapshot(_ model: AppModel) -> Snapshot {
        let money = Money.shared
        let weekAgo = Millis(Date.now.addingTimeInterval(-7 * 86_400).timeIntervalSince1970 * 1000)
        let week = model.events.filter { $0.occurredAt > weekAgo }

        let sales = week.filter { ["revenue.purchase", "revenue.renewal"].contains($0.kind) }
        let paid = money.total(sales)
        let grossFormatted = sales.isEmpty ? nil : money.format(paid.sum, from: money.target, decimals: 0)
        let notConvertedNote = Money.notConvertedNote(paid.notConverted)

        let cancellations = week.filter { $0.kind == "revenue.cancelled" }.count
        let reviews = week.filter { $0.kind == "review.new" }
        let reviewAvg: Double? = reviews.isEmpty
            ? nil
            : reviews.compactMap { $0.payload[path: "rating"]?.number }.reduce(0, +) / Double(max(1, reviews.count))
        let testFlightCount = week.filter { $0.kind == "testflight.feedback" }.count

        var highlights: [Snapshot.Highlight] = []
        for (idx, f) in model.findings.prefix(4).enumerated() {
            let app = f.app.flatMap { $0.lowercased().hasPrefix("all ") ? nil : $0 }
            let lane: Snapshot.Lane = f.lane == .worry ? .worry : .win
            let badge = f.lane == .worry ? "Worry" : "Win"
            highlights.append(.init(id: "f-\(idx)-\(f.id)", lane: lane, badge: badge, app: app, text: StoryCards.headline(f)))
        }
        for (idx, r) in ComingSoon.releases(model).enumerated() where !r.parked {
            let title = [r.app, r.version].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            let detail = r.status.prefix(1).lowercased() + r.status.dropFirst()
            highlights.append(.init(id: "r-\(idx)-\(r.app)", lane: .release, badge: "Release", app: title, text: detail))
        }

        let day = Date.now.formatted(.dateTime.day().month(.wide))
        return Snapshot(
            periodLabel: "To \(day)",
            salesCount: sales.count,
            grossFormatted: grossFormatted,
            notConvertedNote: notConvertedNote,
            cancellations: cancellations,
            reviewCount: reviews.count,
            reviewAvg: reviewAvg,
            testFlightCount: testFlightCount,
            highlights: highlights
        )
    }

    static func plain(_ model: AppModel) -> String {
        let f = facts(model)
        let day = Date.now.formatted(.dateTime.day().month(.wide))
        return (["My week in apps (to \(day))"] + (f.isEmpty ? ["A quiet week: building more than shipping."] : f.map { "• " + $0 }))
            .joined(separator: "\n")
    }
}

struct WeeklyStoryCard: View {
    let model: AppModel
    @State private var text = ""
    @State private var generated = ""
    @State private var snap: WeeklyStory.Snapshot?
    @State private var busy = false
    @State private var note: String?

    private var isPolished: Bool {
        !text.isEmpty && !generated.isEmpty && text != generated
    }

    var body: some View {
        KitCard {
            HStack {
                CardHeader(symbol: "newspaper.fill", title: "Your week, in a story", tint: Brand.Category.web,
                           caption: Calendar.current.component(.weekday, from: .now) == 1 ? "It's Sunday: story time" : "Ready any day; best on Sundays",
                           info: CardInfo.week(model))
                Button { Task { await polish() } } label: { Label(busy ? "Sort it for me: Writing" : "Sort it for me: Polish", systemImage: "sparkles") }
                    .buttonStyle(.pill).disabled(busy)
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); note = "Copied. Paste it wherever you like." } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .buttonStyle(.pill)
            }

            if isPolished {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Polished · ready to share", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Brand.Category.web)
                    Text(text)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Brand.Category.web.opacity(0.08)))
                .accessibilityLabel("Weekly story")
                .accessibilityValue(text)

                Button { text = generated; note = nil } label: { Label("Show visual summary", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).font(.caption)
            } else if let s = snap, s.hasKPIs || !s.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if s.hasKPIs {
                        kpiStrip(s)
                    }
                    if !s.highlights.isEmpty {
                        highlightsList(s.highlights)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Weekly story")
                .accessibilityValue(text)
            } else {
                Text("A quiet week - building more than shipping.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.secondary.opacity(0.06)))
                    .accessibilityLabel("Weekly story")
                    .accessibilityValue(text)
            }

            if let note { Text(note).font(.caption).foregroundStyle(note.hasPrefix("Couldn") ? Brand.bad : .secondary) }
        }
        // Keep the plain story and visual snapshot in step with new data (including in-place release updates) until you polish it.
        .task(id: "\(model.events.count)|\(model.findings.count)|\(ComingSoon.releases(model).map { "\($0.app):\($0.version ?? ""):\($0.status):\($0.parked)" }.joined(separator: ","))") {
            snap = WeeklyStory.snapshot(model)
            if text.isEmpty || text == generated { generated = WeeklyStory.plain(model); text = generated }
        }
    }

    @ViewBuilder private func kpiStrip(_ s: WeeklyStory.Snapshot) -> some View {
        HStack(spacing: 8) {
            if s.salesCount > 0, let gross = s.grossFormatted {
                kpiTile(
                    symbol: "bag.fill",
                    tint: Brand.Category.money,
                    hero: gross,
                    subtitle: "\(s.salesCount) sale\(s.salesCount == 1 ? "" : "s") · before Apple's cut\(s.notConvertedNote)"
                )
            }
            if s.reviewCount > 0, let avg = s.reviewAvg {
                kpiTile(
                    symbol: "star.fill",
                    tint: Brand.Category.users,
                    hero: String(format: "%.1f★", avg),
                    subtitle: "\(s.reviewCount) new review\(s.reviewCount == 1 ? "" : "s")"
                )
            }
            if s.cancellations > 0 {
                kpiTile(
                    symbol: "arrow.uturn.left.circle.fill",
                    tint: Brand.caution,
                    hero: "\(s.cancellations)",
                    subtitle: "cancellation\(s.cancellations == 1 ? "" : "s")"
                )
            }
            if s.testFlightCount > 0 {
                kpiTile(
                    symbol: "airplane",
                    tint: Brand.Category.web,
                    hero: "\(s.testFlightCount)",
                    subtitle: "TF feedback"
                )
            }
        }
    }

    @ViewBuilder private func kpiTile(symbol: String, tint: Color, hero: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(hero)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private func highlightsList(_ items: [WeeklyStory.Snapshot.Highlight]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    badgePill(item)
                    Group {
                        if let app = item.app, !app.isEmpty {
                            Text("\(Text("\(app): ").fontWeight(.semibold))\(item.text)")
                        } else {
                            Text(item.text)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 10)

                if idx < items.count - 1 {
                    Divider().opacity(0.4).padding(.horizontal, 10)
                }
            }
        }
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private func badgePill(_ item: WeeklyStory.Snapshot.Highlight) -> some View {
        let (symbol, tint): (String, Color) = switch item.lane {
        case .win: ("arrow.up.right", Brand.good)
        case .worry: ("exclamationmark.triangle.fill", Brand.caution)
        case .release: ("shippingbox.fill", Brand.Category.web)
        }
        Label(item.badge, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func polish() async {
        busy = true; defer { busy = false }
        do {
            let drafted = try await AIWriter.draft(WeeklyStory.polishPrompt(facts: WeeklyStory.facts(model)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let problem = Wording.rules.problem(drafted) {
                note = "Couldn't polish it: AI draft \(problem)."
                return
            }
            text = drafted
            note = "Polished. Copy it to share."
        } catch { note = "Couldn't polish it: " + ((error as? WireError)?.message ?? "\(error)") }
    }
}

extension WeeklyStory {
    static func polishPrompt(facts: [String]) -> String {
        """
        Turn these weekly facts from a solo indie iOS developer into a short, friendly build-in-public update (under 900 \
        characters). Keep every number and app name exact; no hype, no hashtags, at most one emoji. Never mention the \
        developer's city, state, country, or location. Facts:
        \(facts.joined(separator: "\n"))
        """
    }

    /// Used by Sunday's `story.weekly` digest when opted in; returns nil if AI is off, fails, or hits Words I never use.
    static func polishDigest(facts: [String]) async -> String? {
        guard !facts.isEmpty, let drafted = try? await AIWriter.draft(polishPrompt(facts: facts)) else { return nil }
        let clean = String(drafted.trimmingCharacters(in: .whitespacesAndNewlines).prefix(900))
        guard !clean.isEmpty, Wording.rules.problem(clean) == nil else { return nil }
        return clean
    }
}
