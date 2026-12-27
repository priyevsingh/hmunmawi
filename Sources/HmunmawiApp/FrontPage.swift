import AppKit
import HmunmawiCore
import SwiftUI

/// Today as one front page, no scrolling: the day's headline written from the data, three stories side by side
/// (Money, Reach, Health), and the journey along the bottom. Motion is the information: every big number rolls
/// from the value you saw last time to the value now, so if nothing changed, nothing moves. Click a story and
/// it opens in place with its trend and breakdown.
struct FrontPage: View {
    let model: AppModel
    var isActiveTab: Bool = true
    @State private var opening = false
    @State private var sharingWeek = false
    @State private var revealed = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let facts = model.overviewFacts ?? OverviewFacts(model: model)
        let since = LastSeen.since
        let cutoff = Millis(since.timeIntervalSince1970 * 1000)
        let sales = model.events.filter { $0.occurredAt > cutoff && ["revenue.purchase", "revenue.renewal"].contains($0.kind) }
        // What customers paid, gross (before Apple's cut), refunds taken off. A payment in a currency with no rate is
        // never counted as 0: it is counted in `missing` and the line says so.
        let paidEvents = model.events.filter { $0.occurredAt > cutoff && LastSeen.paymentKinds.contains($0.kind) }
        let paid = Money.shared.total(paidEvents)
        let earned = paid.sum
        // Currencies the ECB lacks are converted at today's rate from a second source: said, never silent.
        let estimate = Money.shared.estimatedNote(among: Money.currencies(of: paidEvents))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                headline(facts: facts, earned: earned, missing: paid.notConverted, estimate: estimate, sales: sales, since: since)
                WhatsNewCard()
                SetupChecklist(model: model, permissions: Permissions.shared) { step in
                    UserDefaults.standard.set(step, forKey: "HMSetupStep")
                    UserDefaults.standard.set(false, forKey: SetupState.doneKey)
                }
                // Sample label first, so the sample sales under it never look like yours.
                if model.isDemo { DemoBanner() }
                if !model.isDemo, !model.visibleWaiting.isEmpty {
                    Button {
                        UserDefaults.standard.set(Page.log.rawValue, forKey: "HMPage")
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "hand.raised.fill").foregroundStyle(Brand.caution)
                            Text("\(model.visibleWaiting.count) item\(model.visibleWaiting.count == 1 ? "" : "s") ready for your OK")
                                .font(.callout.weight(.medium))
                            Spacer()
                            Text("Review in Log →").font(.callout.weight(.semibold)).foregroundStyle(Brand.caution)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentCard(cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
                Ticker(events: model.events)
                if ProjectStore.shared.selected?.kind == .website {
                    WebsiteStories(model: model)
                    if !model.isDemo { SearchHealthCard(project: ProjectStore.shared.selected, isActiveTab: isActiveTab) }
                } else {
                    EqualRowsGrid(minWidth: 300) {
                        MoneyStory(model: model, facts: facts, earned: earned, missing: paid.notConverted, estimate: estimate, since: since)
                        ReachStory(model: model)
                        HealthStory(model: model)
                    }
                    ProjectsStrip(model: model)
                    if !model.isDemo { SearchHealthCard(project: ProjectStore.shared.selected, isActiveTab: isActiveTab) }
                    // The journey is built from the script feed's funnel; without one every step would read 0, which
                    // is not what happened, so the card waits until the figures exist.
                    if !model.snapshots("flow.snapshot").isEmpty {
                        FlowMap(model: model, compact: true)
                            .padding(20)
                            .contentCard(cornerRadius: 22)
                    }
                    if !model.isDemo { MoneyPlanCard(model: model); UsageCard(); WeeklyStoryCard(model: model) }
                }
            }
            .readableWidth()
            .environment(\.sceneActive, isActiveTab && revealed)
        }
        // Moments float above the page (no empty gap when there's none).
        .overlay(alignment: .top) { MomentBanner(model: model).frame(maxWidth: 560).padding(.top, 12) }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background { SceneBackdrop(tint: mood, pulse: model.flash?.id).environment(\.sceneActive, isActiveTab && revealed) }
        .overlay {
            if opening && !reduceMotion {
                // The softened page behind the opening title is a material that exists only while the title shows. A blur on
                // the page itself put the whole Today page through an extra off-screen pass on every update and switch.
                ZStack {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                    OpeningTitle(greeting: TodayStory.greeting, line: StorySentence.make(facts)) {
                        withAnimation(.easeInOut(duration: 0.8)) { opening = false }
                        withAnimation(.spring(response: 1.2, dampingFraction: 0.9)) { revealed = true }
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.12)))
            }
        }
        .onAppear { if reduceMotion { revealed = true; OpeningTitle.markShown() } }
        .task(id: isActiveTab) {
            guard isActiveTab, !model.isDemo else { return }
            while !Task.isCancelled {
                SearchHealthStore.shared.reload()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Green when wins lead the day, amber when worries do.
    private var mood: Color {
        switch model.findings.first(where: { $0.lane != .change })?.lane {
        case .win: Brand.good
        case .worry: Brand.caution
        default: Brand.Category.web
        }
    }

    /// The day's headline: what changed since you last looked, then the one thing worth knowing.
    private func headline(facts: OverviewFacts, earned: Double, missing: Int, estimate: String?, sales: [StoredEvent], since: Date) -> some View {
        let span = LastSeen.spanText
        let first: String = {
            if ProjectStore.shared.selected?.kind == .website {
                // A website's headline is its own news (the first section's outcome).
                // A section can mark itself as the headline ("headline": true); otherwise the first by its order.
                let sections = model.snapshots("section.snapshot")
                let flagged = sections.first { $0.payload[path: "headline"] == .bool(true) && $0.payload[path: "outcome"]?.string != nil }
                let first = sections.compactMap(CustomSection.init).filter { $0.outcome != nil }.sorted { ($0.order, $0.title) < ($1.order, $1.title) }.first
                return (flagged?.payload[path: "outcome"]?.string ?? first?.outcome).map(PortalBuilder.sentence)
                    ?? "Here's how the site is doing."
            }
            if model.isDemo { return "Welcome! This is a sample day. Connect App Store Connect to see yours." }
            guard !sales.isEmpty else {
                if let recent = LastSeen.recentSaleHeadline(model) { return recent }
                return Quips.pick(["No new sales \(span). The cash register is napping.",
                                   "No new sales \(span). The money is fashionably late.",
                                   "The till's been quiet \(span). Perfect time to ship something."])
            }
            guard earned > 0 else {
                // The list holds renewals too, so it says "payments", not "new sales".
                return sales.count == 1 ? Quips.pick(["Ka-ching! One payment \(span).", "One payment \(span). Someone has excellent taste."])
                    : Quips.pick(["Ka-ching! \(sales.count) payments \(span).", "\(sales.count) payments \(span). The fans are restless."])
            }
            // "mostly X" only when more than one app sold, by amount.
            var byApp: [String: Double] = [:]
            for e in sales { if let a = e.app { byApp[a, default: 0] += Money.shared.amount(e) ?? 0 } }
            let top = byApp.count > 1 ? byApp.max { $0.value < $1.value }?.key : nil
            let today = LastSeen.earnedToday(model)
            return "Customers paid \(Money.shared.format(earned, from: Money.shared.target, decimals: 0)) gross \(span)"
                + LastSeen.todayNote(earned: earned, today: today.sum, span: span)
                + Money.notConvertedNote(max(missing, today.notConverted)) + (estimate.map { " (\($0))" } ?? "")
                + (top.map { ", mostly \($0)." } ?? ".") + " " + Quips.pick(["Ramen upgraded.", "Treat yourself (modestly).", "Your future self approves."])
        }()
        // The day's one thing worth knowing, with a wink up front (the fact itself stays exact).
        let shown = (UserDefaults.standard.dictionary(forKey: "HMStoryShown") as? [String: String]) ?? [:]
        let todays = model.isDemo ? StoryCards.pick(model.findings).first
            : StoryCards.today(model.findings, shown: shown, today: Date.now.localDay)
        let second = todays.map { f in
            let lead = f.lane == .win ? Quips.pick(["Not to brag, but", "Pop the confetti:", "Brag-worthy:"])
                : f.lane == .worry ? Quips.pick(["Plot twist:", "Ahem:", "Heads-up, captain:"]) : Quips.pick(["Fun fact:", "Meanwhile:"])
            // A source's pseudo-app ("All channels", "All apps") isn't a name worth printing before the fact.
            let app = f.app.flatMap { $0.lowercased().hasPrefix("all ") ? nil : $0 }
            let text = (app.map { "\($0): " } ?? "") + StoryCards.headline(f) + "."
            return lead + " " + StoryCards.midSentence(text, names: [app].compactMap { $0 } + StoryCards.ownNames(model))   // app names keep their capital
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                MinuteHeaderText(
                    prefix: "\(TodayStory.greeting) · \(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))",
                    since: since,
                    firstLook: LastSeen.isFirstLook,
                    latestMillis: model.events.first?.occurredAt
                )
                Spacer()
                // A card of the week to post (X, Threads, LinkedIn, stories).
                if !model.isDemo, model.weeklyStats() != nil {   // anything to share at all
                    Button { sharingWeek = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        // A popover, not a sheet: clicking anywhere else closes it (Done and Esc still do too).
                        .popover(isPresented: $sharingWeek, arrowEdge: .bottom) { ShareWeekSheet(model: model).buttonStyle(.pill) }
                }
            }
            Text(first).font(.largeTitle).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            if let second {
                // A worry never glows in the day's happy colour.
                Kit.glow(second, tint: todays?.lane == .worry ? Brand.caution : mood).font(.title2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: (!model.isDemo ? todays?.id : nil) ?? "") {
            if let t = todays, !model.isDemo { StoryCards.noteShown(t, today: Date.now.localDay) }
        }
    }
}

/// The values you saw the last time the window was open, so numbers can roll from then to now.
@MainActor enum LastSeen {
    private static let sinceKey = "HMLastLooked"
    /// True while the screens show sample data (set by the app model).
    @MainActor static var demo = true   // the app starts on sample data until a connection is allowed
    private static let valuesKey = "HMLastSeenValues"
    private static var pending: [String: Double] = [:]

    /// True until the window has been left once, so nothing claims "since you last looked" on first launch.
    static var isFirstLook: Bool { UserDefaults.standard.double(forKey: sinceKey) == 0 }

    /// How "what changed" is worded. The screens hold the last 8 days of sales, so a last look longer ago than that
    /// says "in the last 8 days" (it used to say "since you last looked" and count only those 8 days).
    static var spanText: String {
        isFirstLook ? "in the last 24 hours"
            : Date.now.timeIntervalSince(since) > 8 * 86_400 ? "in the last 8 days" : "since you last looked"
    }

    static var since: Date {
        let v = UserDefaults.standard.double(forKey: sinceKey)
        let t = v > 0 ? Date(timeIntervalSince1970: v) : Date.now.addingTimeInterval(-86_400)
        return min(t, Date.now.addingTimeInterval(-60))
    }

    static func value(_ key: String) -> Double? { (UserDefaults.standard.dictionary(forKey: valuesKey) as? [String: Double])?[key] }
    /// Shown now; becomes "last seen" when you leave.
    static func showing(_ key: String, _ v: Double) { pending[key] = v }

    /// What customers paid since midnight (purchases and renewals less refunds, before Apple's cut), in the display currency.
    static func earnedToday(_ model: AppModel) -> (sum: Double, notConverted: Int) {
        let start = Millis(Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000)
        return Money.shared.total(model.events.filter { $0.occurredAt >= start && paymentKinds.contains($0.kind) })
    }

    /// Keeps celebrating a recent payment for 2 hours so a background event right after you look never flips the header to "napping".
    static let recentSaleWindow: TimeInterval = 2 * 3_600
    static func recentSaleHeadline(_ model: AppModel, now: Date = .now) -> String? {
        let cutoff = Millis(now.addingTimeInterval(-recentSaleWindow).timeIntervalSince1970 * 1000)
        let recent = model.events
            .filter { $0.occurredAt >= cutoff && ["revenue.purchase", "revenue.renewal", "revenue.refund_reversed"].contains($0.kind) }
            .sorted { $0.occurredAt > $1.occurredAt }
        guard let latest = recent.first else { return nil }
        let today = earnedToday(model)
        let mins = max(1, Int(now.timeIntervalSince(Date(timeIntervalSince1970: Double(latest.occurredAt) / 1000)) / 60))
        let age = mins < 60 ? "\(mins)m ago" : "\(mins / 60)h ago"
        let appPart = latest.app.map { " (\($0))" } ?? ""
        if today.sum > 0 {
            return "Today so far: \(Money.shared.format(today.sum, from: Money.shared.target, decimals: 0)) gross"
                + Money.notConvertedNote(today.notConverted)
                + ", latest \(age)\(appPart). " + Quips.pick(["Still riding that wave.", "Cash register is warm.", "A good day to keep shipping."])
        }
        return "Latest payment \(age)\(appPart). " + Quips.pick(["Still riding that wave.", "Cash register is warm.", "A good day to keep shipping."])
    }

    /// Payments counted in "Customers paid": sales and renewals add, refunds take off (Money.total).
    static let paymentKinds: Set<String> = ["revenue.purchase", "revenue.renewal", "revenue.refund", "revenue.refund_reversed"]

    /// " (₹566 today in all)" when today's payments are more than the part since you last looked, so the line never leaves
    /// the impression that the day's money is only what came in since the last look. Empty otherwise. Pure.
    static func todayNote(earned: Double, today: Double, span: String, joined: Bool = false,
                          format: (Double) -> String = { Money.shared.format($0, from: Money.shared.target, decimals: 0) }) -> String {
        guard span == "since you last looked", today > earned + 0.5 else { return "" }
        return joined ? ", \(format(today)) today in all" : " (\(format(today)) today in all)"
    }

    /// "Looking" means using it, not just having it in front: the app counts you as having left when the Mac has had no input
    /// for this long, at the moment the quiet began, not when you finally switch to another app.
    static let idleAfter: TimeInterval = 180
    private static let beatKey = "HMLastBeat"
    private static var idleMarked = false

    /// When you stopped looking, if the quiet since your last input is long enough (and has not been recorded yet). Pure.
    static func leaveTime(idle: TimeInterval, alreadyMarked: Bool, now: Date, threshold: TimeInterval = idleAfter) -> Date? {
        guard !alreadyMarked, idle >= threshold else { return nil }
        return now.addingTimeInterval(-idle)
    }

    /// At launch: if the app ended without being left (killed, crashed, restarted for an update), the last time you were using
    /// it is the last heartbeat. Pure: returns the time to use as "last looked", or nil to keep the saved one.
    static func catchUp(beat: Double, saved: Double) -> Double? { beat > saved ? beat : nil }

    /// Called every 30 seconds while the window is open: records a heartbeat while you are using it, and the moment you
    /// stopped when you have been idle for a while.
    static func tick(idle: TimeInterval, appActive: Bool, now: Date = .now) {
        guard appActive else { return }
        if let left = leaveTime(idle: idle, alreadyMarked: idleMarked, now: now) { markLeft(at: left); idleMarked = true }
        else if idle < 60 { idleMarked = false }
        if idle < idleAfter { UserDefaults.standard.set(now.timeIntervalSince1970, forKey: beatKey) }
    }

    /// Called once at launch (see catchUp).
    static func recoverFromUnexpectedEnd() {
        let d = UserDefaults.standard
        if let t = catchUp(beat: d.double(forKey: beatKey), saved: d.double(forKey: sinceKey)) { d.set(t, forKey: sinceKey) }
    }

    static func markLeft(at: Date = .now) {
        UserDefaults.standard.set(min(at, .now).timeIntervalSince1970, forKey: sinceKey)
        var all = (UserDefaults.standard.dictionary(forKey: valuesKey) as? [String: Double]) ?? [:]
        for (k, v) in pending { all[k] = v }
        UserDefaults.standard.set(all, forKey: valuesKey)
    }
}

/// A big number that rolls from the value you last saw to the value now (and says by how much). Still when equal.
struct RollingNumber: View {
    let key: String
    let value: Double
    let format: (Double) -> String
    let tint: Color
    @State private var shown: Double?
    @Environment(\.sceneActive) private var sceneActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the number is, said with its change ("14-day earnings, −₹520 since last look"), so the change can't be
    /// read as contradicting a sentence about something else.
    var deltaLabel: String? = nil

    private func delta(_ d: Double) -> some View {
        Text("\(deltaLabel.map { "\($0), " } ?? "")\(d > 0 ? "+" : "−")\(format(abs(d))) since last look")
            .font(.callout.weight(.semibold)).foregroundStyle(d > 0 ? Brand.good : Brand.caution)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        let before = LastSeen.value(scoped)
        // Side by side when it fits, else the change goes under the number (never cut off).
        ViewThatFits(in: .horizontal) {
            line(before, stacked: false)
            line(before, stacked: true)
        }
        .onAppear { roll() }
        .onChange(of: sceneActive) { _, on in if on { roll() } }
        .onChange(of: value) { _, _ in roll() }
    }

    @ViewBuilder private func line(_ before: Double?, stacked: Bool) -> some View {
        let number = Text(format(shown ?? before ?? value))
            .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(Kit.vibrant(tint))
            .contentTransition(.numericText(value: shown ?? value))
            .lineLimit(1).fixedSize()
        if stacked {
            VStack(alignment: .leading, spacing: 2) {
                number
                if let before, before != value { delta(value - before) }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                number
                if let before, before != value { delta(value - before).fixedSize() }
            }
        }
    }

    /// Each project remembers its own "last look", so switching projects never shows a false change.
    /// Sample data keeps its own too, so it's never compared with your real figures (or the other way round).
    private var scoped: String { (LastSeen.demo ? "demo." : "") + (ProjectStore.shared.selectedID ?? "all") + "." + key }

    private func roll() {
        LastSeen.showing(scoped, value)
        guard sceneActive else { return }
        // Roll from what is on screen now (after a refresh), or from the value last seen.
        let from = shown ?? LastSeen.value(scoped)
        guard !reduceMotion, let from, from != value else { shown = value; return }
        shown = from
        withAnimation(.smooth(duration: 0.45)) { shown = value }
    }
}

/// One story column: header, what changed in a sentence, the rolling number, a small trend, one footer line.
/// Click to open the full story in place.
struct StoryColumn<Detail: View>: View {
    let symbol: String
    let title: String
    let tint: Color
    let sentence: String
    let number: RollingNumber?
    let trend: [(Date, Double)]
    let trendLabel: String
    let footer: String?
    var info: String? = nil
    @ViewBuilder let detail: () -> Detail
    @Environment(DetailPresenter.self) private var presenter: DetailPresenter?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbol: symbol, title: title, tint: tint, caption: "Open")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Open \(title)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open() }   // VoiceOver reads it as a button, so pressing it must open the card
            Kit.glow(sentence, tint: tint).font(Kit.outcome).fixedSize(horizontal: false, vertical: true)
            if let number { number }
            if trend.count > 2 {
                VStack(alignment: .leading, spacing: 2) {
                    TrendChart(title: trendLabel, points: trend, tint: tint, height: 64, showAxis: false, showHeader: false, hoverOnly: true, zoomFlat: title == "Health",
                               format: title == "Health" ? { String(format: "%.2f%%", $0) } : { $0.formatted(.number.precision(.fractionLength(0...1))) })
                    Text(trendLabel).font(.callout).foregroundStyle(.secondary)
                }
            }
            if footer != nil || info != nil {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let footer { Text(footer).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    if let info { InfoTip(info) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { Color.clear.contentCard(cornerRadius: 22) }
        .hoverLift()
        .contentShape(.rect)
        .onTapGesture { open() }
        // The same action as a tap, offered to assistive tools as a button (it also opens the card from the keyboard).
        .accessibilityAction(named: Text("Open \(title)")) { open() }
    }

    private func open() {
        presenter?.show(view: AnyView(VStack(alignment: .leading, spacing: 22) { detail() }), from: .zero)
    }
}

struct MoneyStory: View {
    /// Units Apple reported per day and product in its newest report days: day -> "<product id>|<CUR>" -> units; nil until an
    /// App Store connection that sends them has run.
    static func unitsByDay(_ portals: [JSONValue]) -> [String: [String: Double]]? {
        guard let p = portals.first(where: { $0[path: "unit_counts"] != nil }), case .object(let o)? = p[path: "unit_counts"] else { return nil }
        return o.mapValues { d in if case .object(let x) = d { x.compactMapValues(\.number) } else { [:] } }
    }
    /// A table in the money snapshots ("<product id>|<CUR>" -> number), newest answer winning: `unit_proceeds` is what Apple
    /// paid per unit in US dollars, `unit_prices` the customer price that was for, `unit_months` the billing period.
    static func table(_ key: String, _ portals: [JSONValue]) -> [String: Double] {
        var t: [String: Double] = [:]
        for p in portals.reversed() { if case .object(let o)? = p[path: key] { for (k, v) in o { if let n = v.number { t[k] = n } } } }
        return t
    }

    let model: AppModel
    let facts: OverviewFacts
    let earned: Double
    let missing: Int
    let estimate: String?
    let since: Date

    var body: some View {
        // Two senders can report this (the script feed's 14 days, the App Store connection's 7): the longer window wins.
        let portals = model.snapshots("money.portal").map(\.payload)
        // The snapshot that states a window of 14 days wins; else the first one, and the days its own label states are shown.
        let portal = portals.first { $0[path: "window"]?.string?.contains("14") == true } ?? portals.first
        // A picked project counts only its own apps (the per-app shares), not every app's total.
        let shares = portal?[path: "shares"]?.array ?? []
        // Worked out from Apple's daily sales (one row per app and day, from the 60-day window: the 9-day event list can't
        // hold 14 report days): the 14 report days up to the newest one. A sender's ready-made total is only the fallback.
        let dailyRows = model.revenueDailyRows()
            .filter { ProjectStore.shared.selectedID == nil || ProjectStore.shared.shows($0.app) }
        let sharedUSD = ProjectStore.shared.selectedID != nil && !shares.isEmpty
            ? shares.filter { ProjectStore.shared.shows($0[path: "name"]?.string) }.compactMap { $0[path: "usd"]?.number }.reduce(0, +)
            : portal?[path: "proceeds_usd"]?.number
        // Live purchases (customer prices) are turned into Apple's net only through what Apple paid per unit before.
        let unitTable = Self.table("unit_proceeds", portals)
        let liveEvents = model.events.filter { LiveEarnings.kinds.contains($0.kind) && ProjectStore.shared.shows($0.app) }
        let won = MoneyWindow.earnings(dailyRows: dailyRows, portalWindow: portal?[path: "window"]?.string, portalUSD: sharedUSD,
                                       live: MoneyWindow.LiveInput(events: liveEvents, unitProceeds: unitTable, now: .now,
                                                                   unitPrices: Self.table("unit_prices", portals),
                                                                   reportedByDay: Self.unitsByDay(portals)))
        let usd = won.usd
        let days = won.days
        let windowName = won.liveApplied ? "14 days to today" : (days.map { "\($0)-day earnings" } ?? "earnings in the sales window")
        let windowPhrase = won.liveApplied ? "in the 14 days to today" : (days.map { "in the last \($0) days" } ?? "in the sales window")
        // The newest report day inside the number; older than 2 days it says so (Apple publishes nothing for a day without sales).
        let asOf = won.endDay.flatMap(MoneyWindow.asOfText)
        // With live purchases filling the days since the report, the report's age is no longer the number's age.
        let stale = !won.liveApplied && (won.endDay.map { MoneyWindow.isStale(endDay: $0, today: Money.localDay(.now)) } ?? false)
        let mrrNotes = model.mrr.map { m in
            MRRNotes.make(mrrRows: model.mrrRows().filter { ProjectStore.shared.shows($0.app) },
                          latest: m.total.latest, liveEvents: model.events.filter { ProjectStore.shared.shows($0.app) },
                          unitProceeds: unitTable, unitMonths: Self.table("unit_months", portals), now: .now)
        }
        let liveLabel = MoneyWindow.liveLabel(won, money: { v in Money.shared.convert(v, from: "USD").map { Money.shared.format($0, from: Money.shared.target, decimals: 0) } ?? Money.text(v, "USD", decimals: 0) },
                                              asOfTime: Date.now.formatted(date: .omitted, time: .shortened))
        let notConverted = won.notConverted.sorted { $0.key < $1.key }.map { Money.text($0.value, $0.key, decimals: 0) }.joined(separator: ", ")
        // Without exchange rates (first launch offline) the figure stays in dollars rather than showing 0.
        let converted = Money.shared.convert(usd, from: "USD")
        let code = converted == nil ? "USD" : Money.shared.target
        let proceeds = converted ?? usd
        // The newest count: Apple's subscription report (MRR's) when it's there, so this matches the MRR line below.
        let subs = model.mrr?.total.latest.map { Double($0.active) } ?? facts.subscribers.last?.1 ?? 0
        // The day that count belongs to (the report's newest day, else the newest bar's), so the sentence can name it.
        let subsDay: String? = model.mrr?.total.latest?.day ?? facts.subscribers.last.map { Money.localDay($0.0) }
        let coreFooter: String = proceeds > 0 || portal?[path: "proceeds_usd"] != nil
            ? (stale ? "Stale: newest report \(asOf ?? "old")" : "Net proceeds \(windowPhrase)")
                + (won.liveApplied ? " · live" : (asOf.map { " · \($0)" } ?? ""))
                + (won.partial ? " · partial" : "")
            : "Your earnings show here once App Store Connect is connected."
        let extraDetails: [String] = [
            "Gross revenue is what customers paid before Apple's cut (refunds deducted). The big number is your net proceeds after Apple's cut.",
            liveLabel,
            won.partial ? ("Partial: " + (notConverted.isEmpty ? "some days weren't fully read yet." : "\(notConverted) paid in currencies with no exchange rate, not converted.")) : nil,
            MoneyWindow.estimateNote(won.estimated, when: "the latest rate when it was read"),
            converted != nil ? Money.shared.ratesAgeNote.map { "Converted with \($0)." } : nil,
            { let m = MRRSummary.footer(model.mrr, notes: mrrNotes).trimmingCharacters(in: .whitespaces); return m.isEmpty ? nil : m }()
        ].compactMap { $0 }
        let moneyInfo = CardInfo.facts(model, extraDetails.joined(separator: "\n"),
                                       ["revenue.daily", "money.portal"] + (won.liveApplied ? Array(MenuBarFacts.saleKinds) : []),
                                       period: windowPhrase.hasPrefix("in the ") ? String(windowPhrase.dropFirst(7)) : windowPhrase)
        StoryColumn(symbol: "banknote.fill", title: "Money", tint: Brand.Category.money,
                    sentence: earned > 0 ? "Customers paid \(Money.shared.format(earned, from: Money.shared.target, decimals: 0)) gross \(LastSeen.spanText)\(LastSeen.todayNote(earned: earned, today: LastSeen.earnedToday(model).sum, span: LastSeen.spanText, joined: true))\(Money.notConvertedNote(max(missing, LastSeen.earnedToday(model).notConverted)))\(estimate.map { " (\($0))" } ?? "")."
                                         : (model.payingNow()?.sentence ?? StoryWords.payingSubscribers(Int(safe: subs), reportDay: subsDay)),
                    // Nothing earned and no report yet: no giant 0, the sentence says it.
                    number: proceeds > 0 || portal?[path: "proceeds_usd"] != nil
                        ? RollingNumber(key: MoneyWindow.rollingKey(won, code: code), value: proceeds.rounded(),
                                        format: { Money.text($0, code, decimals: 0) }, tint: Brand.Category.money,
                                        deltaLabel: windowName) : nil,
                    trend: facts.subscribers, trendLabel: StoryWords.spanLabel("Paying subscribers", facts.subscribers.map(\.0)),
                    footer: coreFooter,
                    info: proceeds > 0 || portal?[path: "proceeds_usd"] != nil ? moneyInfo : nil) {
            CardHeader(symbol: "banknote.fill", title: "Money", tint: Brand.Category.money, info: moneyInfo)
            MoneySummary(model: model)
            PurchasesCard(model: model)
            CustomSections(model: model, page: "revenue")
        }
    }
}

/// First-time downloads a day. The script feed's "downloads" is a running total: a day's figure is how much it rose.
@MainActor enum DailyDownloads {
    static func points(_ history: JSONValue?) -> [(Date, Double)] {
        MetricExtractor.daily(fromRunningTotal: TrendChart.points(history, "downloads"))
    }
    /// All apps together, oldest first.
    static func allApps(_ model: AppModel) -> [(Date, Double)] {
        var byDay: [Date: Double] = [:]
        for e in model.snapshots("history.series") { for (d, v) in points(e.payload) { byDay[d, default: 0] += v } }
        return byDay.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}

/// How often you were seen, and what that total leaves out.
@MainActor enum ReachTotal {
    /// The script feed's own flow when there is one, else what your connections measured (28 days). nil when nothing
    /// measured it: never a 0 that reads as "nobody".
    nonisolated static func seen(flow: JSONValue?, google: [JSONValue], bing: [JSONValue], youtube: [JSONValue]) -> Double? {
        let parts = flow?[path: "sources"]?.array.map { $0.compactMap { $0[path: "value"]?.number } }
            ?? (google + bing).compactMap { $0[path: "impressions_28d"]?.number } + youtube.compactMap { $0[path: "views_28d"]?.number }
        return parts.isEmpty ? nil : parts.reduce(0, +)
    }

    /// Your websites with their own weekly count, which can't be added to a 28-day total: named, so nobody thinks they're in it.
    static func leftOut(_ model: AppModel) -> String? {
        guard ProjectStore.shared.selected == nil else { return nil }
        let sites = Set(model.snapshots("growth.site").compactMap { $0.payload[path: "name"]?.string ?? $0.app }).sorted()
        return sites.isEmpty ? nil : "Not counted here: \(sites.formatted(.list(type: .and))), which \(sites.count == 1 ? "has its" : "have their") own page."
    }
}

private struct ReachStory: View {
    let model: AppModel

    var body: some View {
        let flow = model.snapshots("flow.snapshot").first?.payload
        let seen = ReachTotal.seen(flow: flow, google: model.snapshots("growth.search").map(\.payload),
                                   bing: model.snapshots("growth.bing").map(\.payload), youtube: model.snapshots("growth.youtube").map(\.payload))
        // First downloads, all apps, day by day.
        let downloads = StoryWords.last(28, of: DailyDownloads.allApps(model))
        // Nothing that measures how people find you is connected: say so instead of showing a 0 that reads as "nobody".
        let anyReach = flow != nil || ["growth.youtube", "growth.search", "growth.bing", "growth.x"].contains { !model.snapshots($0).isEmpty }
        let yt = model.snapshots("growth.youtube").first?.payload
        let google = SearchSites.merge(model.snapshots("growth.search").map(\.payload))
        // Same bar as Next steps: a quarter of the month in a week is ordinary, so "growing" needs over 35%, and at
        // least 50 in the month so 1 of 2 views isn't "50%".
        let ytShare = yt.flatMap { p in p[path: "views_7d"]?.number.flatMap { r in p[path: "views_28d"]?.number.flatMap { $0 >= 50 ? r / $0 : nil } } }
        let gShare = google.flatMap { p in p[path: "impressions_7d"]?.number.flatMap { r in p[path: "impressions_28d"]?.number.flatMap { $0 >= 50 ? r / $0 : nil } } }
        let fastest = [("YouTube", ytShare), ("Google", gShare)].compactMap { n, s in s.map { (n, $0) } }.filter { $0.1 > 0.35 }.max { $0.1 < $1.1 }
        let reachInfo = CardInfo.facts(model, StoryWords.reachInfo, ["growth.youtube", "growth.search", "growth.bing"], period: "last 28 days")
        let hasAppDownloads = downloads.contains { $0.1 > 0 }
        return StoryColumn(symbol: "chart.line.uptrend.xyaxis", title: "Reach", tint: Brand.Category.web,
                           sentence: !anyReach
                               ? (hasAppDownloads
                                  ? "Daily downloads from the App Store; connect Search Console, Bing or YouTube later for web & video."
                                  : "Connect Search Console, Bing or YouTube (Settings → Connections) to see how people find you.")
                               : fastest.map { "\($0.0) is growing fastest: \(Int(($0.1 * 100).rounded()))% of its month came this week." }
                               ?? StoryWords.reachSentence,
                           number: seen.map { RollingNumber(key: "reach.seen", value: $0, format: { Int(safe: $0).formatted() }, tint: Brand.Category.web) },
                           trend: downloads, trendLabel: "First-time downloads a day (all apps)",
                           footer: seen != nil ? [StoryWords.reachFooter, ReachTotal.leftOut(model)].compactMap { $0 }.joined(separator: ". ") : nil,
                           info: anyReach ? reachInfo : nil) {
            CardHeader(symbol: "chart.line.uptrend.xyaxis", title: "Reach", tint: Brand.Category.web, info: reachInfo)
            GrowthPage(model: model)
            CustomSections(model: model, page: "overview")
            CustomSections(model: model, page: "growth")
        }
    }
}

private struct HealthStory: View {
    let model: AppModel
    private struct Problem { let title: String, value: String }

    var body: some View {
        let checks = model.healthChecks
        // With sample data the Mac permissions belong to the setup checklist, not to the sample's health.
        // A connection that isn't working counts too: "everything else runs fine" must be true.
        let problems = checks.filter { $0.level != .good && !(model.isDemo && $0.id == "permissions") }.map { Problem(title: $0.title, value: $0.value) }
            + (model.isDemo ? [] : model.status.connections.filter { !$0.healthy || $0.waiting != nil }.map { Problem(title: $0.name, value: $0.waiting ?? "isn't working") })
        let trend = model.crashTrend
        let releases = ComingSoon.releases(model).prefix(2)
        // The big number is one day's; the check inside covers 7 days. Both say so.
        let crashFree = "Crash-free" + (trend.last.map { " on \($0.0.formatted(.dateTime.day().month(.abbreviated)))" } ?? "")
        StoryColumn(symbol: "heart.text.square.fill", title: "Health", tint: Brand.Category.users,
                    // The sentence says what the big number is; anything that needs a look goes in the footnote.
                    sentence: trend.last != nil ? (problems.isEmpty ? "\(crashFree); the rest runs fine." : (problems.count == 1 ? "\(crashFree); 1 thing to look at: \(problems[0].title)." : "\(crashFree); \(problems.count) things to look at, listed below."))
                        : model.truth.dot == .good || (model.isDemo && problems.isEmpty) ? "Everything is running fine." : problems.isEmpty ? model.truth.sentence : problemLine(problems),
                    number: trend.last.map { RollingNumber(key: "health.crashfree", value: ($0.1 * 10).rounded() / 10,
                                                           format: { String(format: "%.1f%%", $0) }, tint: Brand.Category.users) },
                    trend: trend, trendLabel: "Crash-free sessions a day (all apps)",
                    footer: footer(problems: trend.last != nil ? problems : [], releases: Array(releases)),
                    info: CardInfo.health(model)) {
            CardHeader(symbol: "heart.text.square.fill", title: "Health", tint: Brand.Category.users, info: CardInfo.health(model))
            HealthList(model: model).padding(20).contentCard(cornerRadius: 22)
            ComingSoon(model: model)
            CustomSections(model: model, page: "health")
        }
    }

    private func problemLine(_ problems: [Problem]) -> String {
        problems.prefix(2).map { "\($0.title): \($0.value)" }.joined(separator: " · ") + (problems.count > 2 ? " · +\(problems.count - 2) more" : "")
    }

    private func footer(problems: [Problem], releases: [ComingSoon.Release]) -> String? {
        var parts: [String] = []
        if !problems.isEmpty { parts.append(problemLine(problems) + ".") }
        if !releases.isEmpty {
            parts.append(releases.map { "\([$0.app, $0.version].compactMap { $0 }.joined(separator: " ")): \($0.status.prefix(1).lowercased() + $0.status.dropFirst())" }.joined(separator: " · ") + ".")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}


/// Today for a website project: found on search, visitors, and what people did, then every section the
/// project's sources send (AI reads, pages, posts).
private struct WebsiteStories: View {
    let model: AppModel

    /// A figure from any of the project's sections, by the start of its label ("Visitors", "WhatsApp taps").
    private func figure(_ prefix: String) -> Double? {
        for e in model.snapshots("section.snapshot") {
            for f in e.payload[path: "figures"]?.array ?? [] where (f[path: "label"]?.string ?? "").hasPrefix(prefix) {
                if let v = f[path: "value"]?.number { return v }
            }
        }
        return nil
    }

    /// How much a figure changed against the week before (0.52 = up 52%), when the section says so.
    private func figureChange(_ prefix: String) -> Double? {
        for e in model.snapshots("section.snapshot") {
            for f in e.payload[path: "figures"]?.array ?? [] where (f[path: "label"]?.string ?? "").hasPrefix(prefix) {
                if let c = f[path: "change"]?.number { return c }
            }
        }
        return nil
    }

    /// The one-line result a section states about itself (its "outcome"), by section id.
    private func sectionOutcome(_ id: String) -> String? {
        model.snapshots("section.snapshot").first { $0.payload[path: "id"]?.string == id }?.payload[path: "outcome"]?.string
    }

    private func upDown(_ c: Double?) -> String {
        guard let c, abs(c) >= 0.01 else { return "" }
        return ", \(c > 0 ? "up" : "down") \(Int((abs(c) * 100).rounded()))% on the week before"
    }

    var body: some View {
        let search = SearchSites.merge(model.snapshots("growth.search").map(\.payload)) ?? SiteFeed.current(model)?.payload
        let seen = search?[path: "impressions_28d"]?.number ?? search?[path: "impressions"]?.number
        let clicks = search?[path: "clicks_28d"]?.number ?? search?[path: "clicks"]?.number
        let position = search?[path: "position_28d"]?.number ?? search?[path: "position"]?.number
        let visitors = figure("Visitors")   // nil = no source counts it, which is not the same as nobody
        let taps = figure("WhatsApp") ?? figure("Contact") ?? figure("Enquir")
        let posts = SiteFeed.current(model)?.payload[path: "posts"]?.number
        VStack(alignment: .leading, spacing: 26) {
            EqualRowsGrid(minWidth: 300) {
                StoryColumn(symbol: "magnifyingglass", title: "Search", tint: Brand.Category.web,
                            sentence: clicks == nil ? "How often people find the site on Google." : (Int(safe: clicks!) == 1 ? "1 person clicked" : "\(Int(safe: clicks!)) people clicked") + " through from Google" + (position.map { ", average position \(String(format: "%.1f", $0))." } ?? "."),
                            number: seen.map { RollingNumber(key: "web.seen", value: $0, format: { Int(safe: $0).formatted() }, tint: Brand.Category.web) },
                            trend: [], trendLabel: "", footer: SiteFeed.seenFooter(search),
                            info: CardInfo.facts(model, "Times your pages were shown in search results (impressions), the clicks through to the site, and the average position.",
                                                 model.snapshots("growth.search").isEmpty ? ["growth.site"] : ["growth.search"], period: SiteFeed.seenFooter(search))) {
                    GrowthPage(model: model)
                }
                StoryColumn(symbol: "person.2.fill", title: "Visitors", tint: Brand.Category.users,
                            sentence: visitors.map { "\(Int(safe: $0)) \(Int(safe: $0) == 1 ? "person" : "people") visited the site this week\(upDown(figureChange("Visitors")))." } ?? "People who came to the site.",
                            number: visitors.map { RollingNumber(key: "web.visitors", value: $0, format: { Int(safe: $0).formatted() }, tint: Brand.Category.users) },
                            trend: [], trendLabel: "", footer: visitors == nil ? "Connect a source that counts visitors." : "Visitors in the last 7 days.",
                            info: CardInfo.facts(model, "People who came to the site, as your site's analytics counts them.", ["section.snapshot"], period: "last 7 days")) {
                    FigureDetail(model: model, symbol: "person.2.fill", title: "Visitors", tint: Brand.Category.users,
                                 caption: "People who came to the site, last 7 days", value: visitors,
                                 change: figureChange("Visitors"), prefixes: ["Visitors", "Visits", "Users", "Sessions"],
                                 noSource: "No source counts visitors yet. Connect your site's analytics (PostHog or a script feed section with a \"Visitors\" figure) and they show here.")
                }
                StoryColumn(symbol: "hand.tap.fill", title: "Enquiries", tint: Brand.Category.money,
                            sentence: taps.map { "\(Int(safe: $0)) \(Int(safe: $0) == 1 ? "person" : "people") tapped WhatsApp or contact this week\(upDown(figureChange("WhatsApp")))." } ?? "What people did on the site.",
                            number: taps.map { RollingNumber(key: "web.taps", value: $0, format: { Int(safe: $0).formatted() }, tint: Brand.Category.money) },
                            trend: [], trendLabel: "", footer: taps == nil ? "Connect a source that counts contact taps."
                                : "WhatsApp or contact taps in 7 days.",
                            info: CardInfo.facts(model, "Taps on WhatsApp, call, email or contact buttons. A tap is not yet a message.", ["section.snapshot"], period: "last 7 days")) {
                    FigureDetail(model: model, symbol: "hand.tap.fill", title: "Enquiries", tint: Brand.Category.money,
                                 caption: "WhatsApp or contact taps, last 7 days", value: taps, change: figureChange("WhatsApp"),
                                 prefixes: ["WhatsApp", "Contact", "Enquir", "Call", "Email tap", "Form"],
                                 noSource: "No source counts contact taps yet. Send WhatsApp or contact-button taps from your site's analytics (PostHog, or a script feed section with a \"WhatsApp taps\" figure) and they show here.")
                }
            }
            CustomSections(model: model, page: "growth")
        }
    }
}


/// What opens from a website figure card (Visitors, Enquiries): the number, its change on last week, then every
/// section that reports that figure (wherever its source put it), or how to get it. Never an empty panel.
private struct FigureDetail: View {
    let model: AppModel
    let symbol: String, title: String, tint: Color, caption: String
    let value: Double?
    let change: Double?
    let prefixes: [String]
    let noSource: String

    var body: some View {
        let sections = model.snapshots("section.snapshot").compactMap(CustomSection.init)
            .filter { s in s.figures.contains { f in prefixes.contains { f.label.hasPrefix($0) } } }
            .sorted { ($0.order, $0.title) < ($1.order, $1.title) }
        CardHeader(symbol: symbol, title: title, tint: tint, caption: value == nil ? nil : caption,
                   info: CardInfo.facts(model, caption + ".", ["section.snapshot"]))
        if let value {
            VStack(alignment: .leading, spacing: 6) {
                RollingNumber(key: "detail." + title, value: value, format: { Int(safe: $0).formatted() }, tint: tint)
                if let change, abs(change) >= 0.01 {
                    Text("\(change > 0 ? "Up" : "Down") \(Int((abs(change) * 100).rounded()))% on the week before.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        if sections.isEmpty {
            Text(value == nil ? noSource : "This is the total your site's source sends; it doesn't break it down further.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            EqualRowsGrid {
                ForEach(sections, id: \.id) { SectionCard(section: $0) }
            }
        }
    }
}

/// Witty lines, one per day (stable while you look, fresh tomorrow). Facts never change, only the wink.
enum Quips {
    static func pick(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0
        return lines[(day + lines.count * 7) % lines.count]
    }
}
