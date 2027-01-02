import Charts
import HmunmawiCore
import SwiftUI

// MARK: Building blocks

struct GlassPanel<Content: View>: View {
    let title: String
    var count: Int?
    /// With a symbol the header is the Kit card header (gel icon, title in the section colour).
    var symbol: String? = nil
    var tint: Color = .primary
    var info: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let symbol {
                CardHeader(symbol: symbol, title: title, tint: tint, caption: count.flatMap { $0 > 0 ? "\($0)" : nil }, info: info)
            } else {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    if let count, count > 0 {
                        Text("\(count)").font(.callout).foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3).glassCapsule()
                    }
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentCard(cornerRadius: 22)
    }
}

struct EventRow: View {
    let symbol: String
    let tint: Color
    let title: String
    var detail: String = ""
    var at: Millis?
    var index = 0

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: symbol, tint: tint, size: 30)
                .arrivalBounce(index)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let at {
                AgoLabel(millis: at)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AllClearRow: View {
    let text: String

    var body: some View {
        EventRow(symbol: "checkmark", tint: Brand.good, title: text)
    }
}

private struct PanelGrid<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            content
        }
    }
}

/// Two balanced columns when the window is wide enough, one column otherwise. Single-pass layout (no two-pass width jump).
struct TwoColumns<Left: View, Right: View>: View {
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        TwoColumnLayout(spacing: 14, minWideWidth: 700) {
            VStack(alignment: .leading, spacing: 14) { left }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 14) { right }
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TwoColumnLayout: Layout {
    let spacing: CGFloat
    let minWideWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minWideWidth
        guard subviews.count == 2 else {
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }
        if width >= minWideWidth {
            let colW = max(1, (width - spacing) / 2)
            let leftSize = subviews[0].sizeThatFits(ProposedViewSize(width: colW, height: nil))
            let rightSize = subviews[1].sizeThatFits(ProposedViewSize(width: colW, height: nil))
            return CGSize(width: width, height: max(leftSize.height, rightSize.height))
        } else {
            let topSize = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let bottomSize = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: topSize.height + spacing + bottomSize.height)
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else {
            subviews.first?.place(at: bounds.origin, proposal: proposal)
            return
        }
        if bounds.width >= minWideWidth {
            let colW = max(1, (bounds.width - spacing) / 2)
            let colProposal = ProposedViewSize(width: colW, height: nil)
            subviews[0].place(at: bounds.origin, proposal: colProposal)
            subviews[1].place(at: CGPoint(x: bounds.minX + colW + spacing, y: bounds.minY), proposal: colProposal)
        } else {
            let fullProposal = ProposedViewSize(width: bounds.width, height: nil)
            let topSize = subviews[0].sizeThatFits(fullProposal)
            subviews[0].place(at: bounds.origin, proposal: fullProposal)
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + topSize.height + spacing), proposal: fullProposal)
        }
    }
}

enum EventStyle {
    static func symbol(_ kind: String) -> (String, Color) {
        switch kind {
        case "revenue.purchase": ("bag.fill", Brand.good)
        case "revenue.renewal": ("arrow.triangle.2.circlepath", Brand.good)
        case "revenue.free": ("gift.fill", .secondary)
        case "revenue.refund": ("arrow.uturn.backward", Brand.caution)
        case "revenue.cancelled", "revenue.expired": ("xmark.circle.fill", Brand.caution)
        case "revenue.billing_issue": ("creditcard.trianglebadge.exclamationmark", Brand.bad)
        case "crash.daily": ("bolt.trianglebadge.exclamationmark", Brand.bad)
        case "job.failed": ("gearshape.2.fill", Brand.bad)
        case "job.attention": ("exclamationmark.bubble.fill", Brand.caution)
        case "testflight.feedback": ("airplane.departure", Brand.Category.users)
        case "ci.build": ("hammer.fill", .secondary)
        case "site.down": ("globe", Brand.bad)
        case "disk.low": ("internaldrive", Brand.caution)
        case "mail.reply": ("envelope.fill", .secondary)
        case "outreach.due": ("megaphone.fill", .secondary)
        case "outreach.listing": ("list.bullet.rectangle", .secondary)
        case "plan.step": ("doc.text.magnifyingglass", .secondary)
        default: ("circle.fill", .secondary)
        }
    }

    static func row(_ event: StoredEvent, detail: String = "") -> EventRow {
        let (symbol, tint) = symbol(event.kind)
        return EventRow(symbol: symbol, tint: tint, title: EventText.describe(event), detail: detail, at: event.occurredAt)
    }
}

// MARK: Revenue

struct RevenuePage: View {
    let model: AppModel
    static let liveKinds: Set<String> = ["revenue.purchase", "revenue.renewal", "revenue.free", "revenue.refund",
                                         "revenue.cancelled", "revenue.expired", "revenue.billing_issue"]

    private struct DailyPoint: Identifiable {
        let app: String
        let date: Date
        let units: Double
        var id: String { "\(app)-\(date.timeIntervalSince1970)" }
    }

    private var daily: [DailyPoint] {
        // One row per app and day: the App Store Connect connection and a script feed can both send the same day.
        AppModel.oneSourcePerDay(model.events.filter { $0.kind == "revenue.daily" }).compactMap { event in
            guard let day = event.payload[path: "day"]?.string,
                  let date = try? Date(day + "T12:00:00Z", strategy: .iso8601) else { return nil }
            return DailyPoint(app: event.app ?? "App", date: date, units: event.payload[path: "units"]?.number ?? 0)
        }
    }

    var body: some View {
        let live = model.events.filter { Self.liveKinds.contains($0.kind) }
        VStack(alignment: .leading, spacing: 14) {
            MoneySummary(model: model)
            GlassPanel(title: "Daily sales from Apple's report") {
                if daily.isEmpty {
                    Text("No sales yet. Your first one is out there, warming up").foregroundStyle(.secondary)
                } else {
                    let byApp = Dictionary(grouping: daily, by: \.app)
                    SmallMultiples(series: byApp.map { app, points in
                        SmallMultiples.Series(name: app, points: points.sorted { $0.date < $1.date }.map { ($0.date, $0.units) })
                    }.sorted { $0.total > $1.total }, totalText: { "\(Int(safe: $0)) sales" })
                }
            }
            GlassPanel(title: "Live App Store events", count: live.count) {
                if live.isEmpty { AllClearRow(text: "No purchases or changes in the last 8 days") }
                ForEach(live) { event in
                    EventStyle.row(event, detail: event.payload[path: "detail"]?.string ?? "")
                }
            }
        }
    }
}

// MARK: Health

struct HealthPage: View {
    let model: AppModel

    private func latest(_ kind: String, within days: Millis = 2) -> [StoredEvent] {
        let cutoff = Millis(Date.now.timeIntervalSince1970 * 1000) - days * TodayBuilder.day
        let matching = model.events.filter { $0.kind == kind && $0.occurredAt > cutoff }
        return Dictionary(grouping: matching, by: { $0.app ?? "" }).compactMap { $0.value.max { $0.occurredAt < $1.occurredAt } }
            .sorted { ($0.app ?? "") < ($1.app ?? "") }
    }

    var body: some View {
        let rates = CrashFree.apps(model.events)   // the shared rule: production, 7 complete days, weighted
        let crashing = rates.filter(\.needsFixing)
        let failed = HealthCheck.stillFailing(latest("job.failed", within: 1), successes: model.events.filter { JobFailures.successKinds.contains($0.kind) })
        let down = SiteStatus.stillDown(latest("site.down", within: 1), closers: model.events)
        let web = WebsiteCheck.now(down: down, ups: latest(SiteStatus.upKind, within: 1))
        VStack(alignment: .leading, spacing: 14) {
            // Three equal status tiles: each says the outcome in a line, nothing stretched or empty.
            EqualRowsGrid(minWidth: 280) {
                HealthTile(title: "Crashes, last 7 days", ok: crashing.isEmpty,
                           headline: rates.isEmpty ? "No crash data yet" : crashing.isEmpty ? (rates.count == 1 ? "Your app is crash-free" : "All \(rates.count) apps crash-free")
                               : "\(crashing.count) app\(crashing.count == 1 ? "" : "s") crashing",
                           detail: crashing.isEmpty ? "No crash problem in production builds" : crashing.map(\.app).joined(separator: ", "),
                           apps: rates.map(\.app))
                HealthTile(title: "Mac jobs", ok: failed.isEmpty,
                           headline: failed.isEmpty ? "Every watched routine ran fine" : "\(failed.count) routine\(failed.count == 1 ? "" : "s") failed",
                           detail: failed.isEmpty ? "Checked through the day" : failed.map { EventText.describe($0) }.joined(separator: ", "), apps: [])
                HealthTile(title: "Website", ok: web.state != .down, unknown: web.state == .notChecked,
                           headline: web.state == .up ? "Your website is up" : web.state == .down ? "Your website is down" : "Not checked",
                           detail: web.detail, apps: [])
            }
            if let account = model.snapshots("account.snapshot").first?.payload {
                GlassPanel(title: "Apple Developer account") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 12) {
                        AccountFact(label: "Membership renews", value: Format.fullDay(MembershipDate.effective(typed: ExpiryWatch.shared.membership, feed: account[path: "renews"]?.string)
                                                                       .map { JSONValue.string(ISO8601DateFormatter().string(from: $0.date)) } ?? account[path: "renews"]),
                                    detail: account[path: "fee"]?.string)
                        AccountFact(label: "Next certificate expiry", value: Format.fullDay(HealthCheck.certificateExpiry(for: model, account: account)), detail: nil)
                        AccountFact(label: "Devices", value: Format.number(account[path: "devices"]),
                                    detail: "\(Format.number(account[path: "users"])) team members")
                    }
                }
            }
            if crashTrend.count > 1 {
                GlassPanel(title: "Crash-free sessions (Sentry), all apps together each day") {
                    TrendChart(title: "Crash-free", points: crashTrend, tint: Brand.Category.users, height: 150, showAxis: true, showHeader: false,
                               format: { String(format: "%.2f%%", $0) })
                }
            }
        }
    }

    private var crashTrend: [(Date, Double)] {
        HealthCheck.crashPoints(CrashFree.trend(model.events))
    }
}

/// One health status in a compact tile: a green or red seal, the outcome, a detail line, app icons if any.
private struct HealthTile: View {
    let title: String
    let ok: Bool
    /// Nothing measured it: grey, neither green nor red.
    var unknown = false
    let headline: String
    let detail: String
    let apps: [String]

    var body: some View {
        let tint = unknown ? Color.secondary : ok ? Brand.good : Brand.bad
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Image(systemName: unknown ? "circle.dashed" : ok ? "checkmark.seal.fill" : "exclamationmark.octagon.fill").font(.title)
                    .foregroundStyle(tint.gradient).symbolEffect(.bounce, value: ok)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HStack(spacing: -6) { ForEach(apps, id: \.self) { AppIcon(app: $0, size: 26) } }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentCard(cornerRadius: 20)
        .hoverLift()
    }
}

/// A labelled fact whose value is never cut off (dates shrink a little rather than truncate).
private struct AccountFact: View {
    let label: String
    let value: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.system(size: 24, weight: .bold)).foregroundStyle(Brand.Category.users.gradient)
                .lineLimit(1).minimumScaleFactor(0.6)
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

// MARK: Inbox

struct InboxPage: View {
    enum LogTab: String, CaseIterable, Identifiable {
        case needsOK = "Needs OK"
        case outreach = "Outreach"
        case activity = "Activity & World"
        var id: Self { self }
    }

    let model: AppModel
    @State private var tab: LogTab = .needsOK
    @State private var showOutreach = false
    @State private var showDeals = false
    @State private var showListing: OItem?
    @State private var expandListings = false
    @State private var expandFollowUps = false
    @State private var draftingFollowUp: String? = nil
    @State private var outreachNote: String? = nil

    /// Collapsed Listings rows plus the expand control, so the control stays on screen in the default Log window.
    static let listingsCollapsedLimit = 9

    struct FollowUp: Identifiable { let id: String; let outlet: String; let app: String; let due: String; let late: Bool }

    static func followUpInfo(_ model: AppModel) -> String {
        let counts = "Pitches whose follow-up date is near or has passed. Answered and closed pitches drop off."
        if let changed = Outreach.listChanged() {
            return CardFacts(counts, period: "due within 7 days, or late", sources: ["your outreach list"], asOf: changed).text()
        }
        return CardInfo.facts(model, counts, ["outreach.due"], period: "due within 7 days, or late")
    }

    /// Follow-ups due within a week. From your outreach list itself when one is connected (so a pitch you just closed
    /// drops off at once); otherwise from the "outreach.due" events another tool sends.
    static func followUps(_ model: AppModel) -> [FollowUp] {
        let today = DayNumber.of(Date.now.localDay) ?? 0
        if Outreach.file != nil {
            var byOutlet: [String: FollowUp] = [:]   // one follow-up per outlet, whatever apps it covered
            for i in Outreach.items() where i.open {
                guard let d = i.followUp, let n = DayNumber.of(d), n <= today + 7 else { continue }
                let key = i.outlet.lowercased()
                let app = i.app.replacingOccurrences(of: "+", with: " & ")
                if let old = byOutlet[key] { if d < old.due { byOutlet[key] = FollowUp(id: key, outlet: i.outlet, app: app, due: d, late: n < today) } }
                else { byOutlet[key] = FollowUp(id: key, outlet: i.outlet, app: app, due: d, late: n < today) }
            }
            return byOutlet.values.filter { ProjectStore.shared.shows($0.app) }.sorted { $0.due < $1.due }
        }
        return TodayBuilder.latestOutreach(model.events)
            .sorted { ($0.payload[path: "due"]?.string ?? "") < ($1.payload[path: "due"]?.string ?? "") }
            .map { e in FollowUp(id: "\(e.id)", outlet: e.payload[path: "outlet"]?.string ?? "Outlet", app: e.app ?? "",
                                 due: e.payload[path: "due"]?.string ?? "", late: e.payload[path: "overdue"] == .bool(true)) }
            .filter { ProjectStore.shared.shows($0.app) }
    }

    /// Directory and form listings with their status (submitted, merged, listed, rejected). From the connected
    /// outreach log when one is set; otherwise from "outreach.listing" events another tool sends.
    static func listings(_ model: AppModel) -> [OItem] {
        if Outreach.file != nil {
            return Outreach.items()
                .reversed()
                .filter { !$0.expectsReply && ProjectStore.shared.shows($0.app) }
                .sorted { $0.date > $1.date }
        }
        return TodayBuilder.latestListings(model.events)
            .map { e in
                OItem(id: "\(e.id)", outlet: e.payload[path: "outlet"]?.string ?? "Listing",
                      app: e.app ?? "", type: e.payload[path: "type"]?.string ?? e.payload[path: "channel_type"]?.string ?? "listing",
                      status: e.payload[path: "status"]?.string ?? "submitted",
                      date: e.payload[path: "date"]?.string ?? "",
                      followUp: e.payload[path: "follow_up"]?.string ?? e.payload[path: "follow_up_due"]?.string,
                      url: e.payload[path: "url"]?.string,
                      contact: e.payload[path: "contact"]?.string, subject: e.payload[path: "subject"]?.string,
                      notes: e.payload[path: "notes"]?.string, source: e.payload[path: "source"]?.string,
                      updated: e.payload[path: "updated"]?.string)
            }
            .filter { ProjectStore.shared.shows($0.app) }
    }

    var body: some View {
        let mail = model.events.filter { $0.kind == "mail.reply" }
        let outreach = Self.followUps(model)
        let listings = Self.listings(model)
        let overdue = outreach.filter(\.late).count
        let steps = Self.planned(PlanFreshness.current(TodayBuilder.latestSnapshot(model.events, kind: "plan.step"), liveVersions: PlanFreshness.liveVersions(model.events)))

        VStack(alignment: .leading, spacing: 26) {
            // The page's headline, like Today's: what needs you, then what is late.
            VStack(alignment: .leading, spacing: 6) {
                Text("Everything that came in, and what is waiting on you")
                    .font(.callout).foregroundStyle(.secondary)
                Kit.glow(model.visibleWaiting.isEmpty ? "Nothing needs your OK. Inbox zero, hero mode."
                     : model.visibleWaiting.count == 1 ? "One thing needs your OK." : "\(model.visibleWaiting.count) things need your OK.",
                         tint: model.visibleWaiting.isEmpty ? Brand.good : Brand.caution)
                    .font(.largeTitle).fixedSize(horizontal: false, vertical: true)
                if overdue > 0 {
                    Kit.glow(overdue == 1 ? "One follow-up is overdue." : "\(overdue) follow-ups are overdue.", tint: Brand.caution)
                        .font(.title2)
                }
            }
            Picker("Log section", selection: $tab) {
                Text(model.visibleWaiting.isEmpty ? "Needs OK" : "Needs OK (\(model.visibleWaiting.count))").tag(LogTab.needsOK)
                Text(outreach.isEmpty ? "Outreach" : "Outreach (\(outreach.count))").tag(LogTab.outreach)
                Text("Activity & World").tag(LogTab.activity)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 460)

            switch tab {
            case .needsOK:
                NextSteps(model: model)
                if model.visibleWaiting.isEmpty {
                    KitCard {
                        AllClearRow(text: "Nothing needs your approval right now.")
                    }
                } else {
                    let nonCritical = model.visibleWaiting.filter { !AppModel.isCriticalWaiting($0.job) }
                    let nonCriticalCount = nonCritical.count
                    let batchApproving = nonCritical.contains { model.isWaitingApproving($0.job.id) }
                    let anyBusy = model.visibleWaiting.contains { model.isWaitingBusy($0.job.id) }
                    let displayRows = Self.groupWaiting(model.visibleWaiting)
                    KitCard {
                        HStack {
                            CardHeader(symbol: "hand.raised.fill", title: "Needs your OK", tint: Brand.caution, caption: "\(model.visibleWaiting.count)")
                            if let bp = model.batchApproveProgress {
                                HStack(spacing: 8) {
                                    ProgressView(value: Double(bp.completed), total: Double(max(bp.total, 1)))
                                        .frame(width: 80)
                                    Text("\(bp.completed)/\(bp.total)")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            } else if anyBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .help("Running your approved action and loading the next item…")
                            }
                            Spacer()
                            if nonCriticalCount > 0 {
                                Button {
                                    Task { await model.approveAllNonCritical() }
                                } label: {
                                    WaitingBusyLabel(title: "Approve all non-critical (\(nonCriticalCount))", busyTitle: "Approving…", busy: batchApproving)
                                }
                                .buttonStyle(.pill)
                                .disabled(batchApproving)
                            }
                        }
                        ForEach(displayRows) { entry in
                            switch entry {
                            case .setKeyBatch(let connection, let items):
                                SetKeyBatchWaitingRow(connection: connection, items: items, model: model)
                            case .single(let action):
                                if action.job.kind == "outreach.send" {
                                    OutreachWaitingRow(action: action, model: model)
                                } else if action.job.kind == "release.notify" {
                                    ReleaseNotifyWaitingRow(action: action, model: model)
                                } else if action.job.kind == "review.reply" {
                                    ReviewReplyWaitingRow(action: action, model: model)
                                } else if action.job.kind == "deal.pr" {
                                    DealPRWaitingRow(action: action, model: model)
                                } else if action.job.kind == "deal.email" {
                                    DealEmailWaitingRow(action: action, model: model)
                                } else {
                                    let isApproving = model.isWaitingApproving(action.job.id)
                                    let isSkipping = model.isWaitingSkipping(action.job.id)
                                    let isBusy = isApproving || isSkipping
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(alignment: .top) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                LogRow(title: action.title, detail: action.detail)
                                                if isApproving {
                                                    HStack(spacing: 6) {
                                                        ProgressView().controlSize(.small)
                                                        Text("Running and loading next items…").font(.caption).foregroundStyle(.secondary)
                                                    }
                                                } else if isSkipping {
                                                    HStack(spacing: 6) {
                                                        ProgressView().controlSize(.small)
                                                        Text("Skipping…").font(.caption).foregroundStyle(.secondary)
                                                    }
                                                }
                                            }
                                            Button { Task { await model.skip(action.job) } } label: {
                                                WaitingBusyLabel(title: "Skip", busyTitle: "Skipping…", busy: isSkipping)
                                            }.buttonStyle(.pill).disabled(isBusy)
                                            Button { Task { await model.approve(action.job, sendAgain: action.job.maySent) } } label: {
                                                WaitingBusyLabel(title: action.job.maySent ? "Send again" : AppModel.studioShort(action.job) == nil ? "Approve" : "Open Studio", busyTitle: "Working…", busy: isApproving)
                                            }.buttonStyle(.pillProminent).disabled(isBusy)
                                        }
                                        if action.job.maySent {
                                            MaybeSentNotice(action: action, model: model)
                                        } else if let err = model.jobErrors[action.job.id] {
                                            WaitingErrorBanner(text: err)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            case .outreach:
                let suggestionCount = Outreach.newCount(Outreach.side().suggestions) { ProjectStore.shared.shows($0) }
                let liveListedCount = listings.filter {
                    let s = $0.status.lowercased()
                    return s.contains("listed") || s.contains("merged") || s.contains("live")
                }.count
                KitCard {
                    HStack(spacing: 12) {
                        HStack(spacing: 10) {
                            pulseStat("Overdue", "\(overdue)", tint: overdue > 0 ? Brand.caution : Brand.good)
                            pulseStat("Suggestions", "\(suggestionCount)", tint: suggestionCount > 0 ? Brand.Category.users : .secondary)
                            pulseStat("Live listings", "\(liveListedCount)", tint: Brand.Category.money)
                        }
                        Spacer()
                        Button(suggestionCount > 0 ? "Open outreach · \(suggestionCount)" : "Open outreach") { showOutreach = true }
                            .buttonStyle(.pillProminent)
                        if let appName = model.snapshots("app.snapshot").first?.app {
                            Button("Deal directories") { showDeals = true }
                                .buttonStyle(.pill)
                                .sheet(isPresented: $showDeals) {
                                    DealListingsView(
                                        appName: ComingSoon.shortName(appName),
                                        appStoreID: nil,
                                        initialOfferCode: nil,
                                        initialRedeemURL: nil,
                                        initialEndDate: nil,
                                        model: model
                                    ).buttonStyle(.pill)
                                }
                        }
                    }
                    if let outreachNote {
                        Text(outreachNote).font(.caption).foregroundStyle(.secondary)
                    }
                }
                TwoColumns {
                    VStack(alignment: .leading, spacing: 16) {
                    GlassPanel(title: "Outreach follow-ups", count: outreach.count, symbol: "megaphone.fill", tint: Brand.Category.users,
                               info: Self.followUpInfo(model)) {
                        if outreach.isEmpty { LogRow(title: "No follow-ups due") }
                        if expandFollowUps {
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(outreach.enumerated()), id: \.element.id) { i, f in
                                        if i > 0 { Divider() }
                                        followUpRow(f)
                                    }
                                }
                            }
                            .frame(maxHeight: 360)
                        } else {
                            ForEach(Array(outreach.prefix(12).enumerated()), id: \.element.id) { i, f in
                                if i > 0 { Divider() }
                                followUpRow(f)
                            }
                        }
                        if outreach.count > 12 {
                            Button(expandFollowUps ? "Show fewer follow-ups" : "And \(outreach.count - 12) more") {
                                expandFollowUps.toggle()
                            }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(expandFollowUps ? "Show fewer follow-ups" : "Show all \(outreach.count) follow-ups")
                        }
                        Button(suggestionCount > 0 ? "Open outreach · \(suggestionCount) to look at" : "Open outreach") { showOutreach = true }
                            .buttonStyle(.pill)
                    }
                    .sheetFlow(isPresented: $showOutreach) { AnyView(OutreachSheet(model: model).buttonStyle(.pill)) }
                    GlassPanel(title: "Listings", count: listings.count, symbol: "list.bullet.rectangle", tint: Brand.Category.users) {
                        if listings.isEmpty { LogRow(title: "No directory listings yet") }
                        if expandListings {
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(listings.enumerated()), id: \.element.id) { i, row in
                                        if i > 0 { Divider() }
                                        ListingRow(item: row) { showListing = row }
                                    }
                                }
                            }
                            .frame(maxHeight: 360)
                        } else {
                            ForEach(Array(listings.prefix(Self.listingsCollapsedLimit).enumerated()), id: \.element.id) { i, row in
                                if i > 0 { Divider() }
                                ListingRow(item: row) { showListing = row }
                            }
                        }
                        if listings.count > Self.listingsCollapsedLimit {
                            Button(expandListings ? "Show fewer listings" : "And \(listings.count - Self.listingsCollapsedLimit) more") {
                                expandListings.toggle()
                            }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(expandListings ? "Show fewer listings" : "Show all \(listings.count) listings")
                        }
                    }
                    .sheet(item: $showListing) { item in ListingDetail(item: item).buttonStyle(.pill) }
                    }
                } right: {
                    GlassPanel(title: "Mail replies", count: mail.count, symbol: "envelope.fill", tint: Brand.Category.web) {
                        if mail.isEmpty { LogRow(title: "No replies in the last 8 days") }
                        // How old the newest mail is, so an old reply never looks like the latest news.
                        if let seen = model.events.filter({ $0.kind == "mail.seen" || $0.kind == "mail.reply" }).map(\.occurredAt).max() {
                            Text("Newest mail \(Ago.text(millis: seen))")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(Array(mail.prefix(12).enumerated()), id: \.element.id) { i, event in
                            if i > 0 { Divider() }
                            LogRow(title: event.payload[path: "subject"]?.string ?? "No subject",
                                   detail: event.app == "Mail" ? "" : event.app ?? "",
                                   trailing: Ago.text(millis: event.occurredAt))
                        }
                    }
                    // Only when your scripts send plan steps that are still open; Next steps above is the app's own advice.
                    if !steps.isEmpty {
                        GlassPanel(title: "Planned steps", count: steps.count, symbol: "list.bullet.clipboard.fill", tint: Brand.Category.money) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                                if i > 0 { Divider() }
                                LogRow(title: step.title, detail: step.detail)
                            }
                        }
                    }
                }
            case .activity:
                if ProjectStore.shared.selected.map({ $0.kind == .apps }) ?? true { WorldCard(model: model) }
                CustomSections(model: model, page: "inbox")
                let auditSteps = ProjectStore.shared.scopedAudit(model.audit)
                if !auditSteps.isEmpty { ActivityPage(entries: auditSteps) }
            }
        }
        .animation(.snappy(duration: 0.22), value: tab)
    }

    private func pulseStat(_ label: String, _ value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.quaternary.opacity(0.45), in: Capsule())
    }

    @ViewBuilder
    private func followUpRow(_ f: FollowUp) -> some View {
        HStack(alignment: .center, spacing: 10) {
            LogRow(title: f.outlet, detail: f.app,
                   trailing: "\(f.late ? "overdue since" : "due") \(Self.shortDate(f.due))",
                   trailingTint: f.late ? Brand.caution : Brand.secondaryText)
            if f.late, Outreach.file != nil {
                Button {
                    Task { await draftFollowUp(f) }
                } label: {
                    if draftingFollowUp == f.id {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("Draft")
                    }
                }
                .buttonStyle(.pill)
                .disabled(draftingFollowUp != nil)
                .help("Prepare a follow-up draft in Needs OK")
            }
        }
    }

    private func draftFollowUp(_ f: FollowUp) async {
        guard let store = model.liveStore,
              let item = Outreach.items().first(where: { $0.open && $0.outlet.caseInsensitiveCompare(f.outlet) == .orderedSame }) else {
            outreachNote = "Open Outreach to draft for \(f.outlet)."
            return
        }
        draftingFollowUp = f.id
        defer { draftingFollowUp = nil }
        var reserved = Outreach.reservedOfferCodes(in: model.waiting)
        let res = await Outreach.queueDraft(
            item: item,
            kind: "follow-up",
            events: model.events,
            versions: PlanFreshness.liveVersions(model.events),
            reservedCodes: &reserved,
            model: model,
            store: store
        )
        outreachNote = res.queued ? "Queued follow-up draft for \(item.outlet) in Needs OK." : (res.reason ?? "Could not queue draft.")
        if res.queued { await model.refresh() }
    }

    /// Plan steps, with steps that say the same thing (e.g. one plan filed under two pages) shown once.
    static func planned(_ events: [StoredEvent]) -> [(title: String, detail: String)] {
        var order: [String] = []
        var titles: [String: [String]] = [:]
        var details: [String: String] = [:]
        for event in events {
            let step = event.payload[path: "step"]?.string ?? ""
            let page = event.payload[path: "page"]?.string ?? "Page"
            if titles[step] == nil { order.append(step) }
            if !(titles[step]?.contains(page) ?? false) { titles[step, default: []].append(page) }
            if details[step] == nil {
                details[step] = step + (event.payload[path: "next_check"]?.string.map { "\nNext check: \(shortDate($0))" } ?? "")
            }
        }
        return order.map { step in
            let pages = titles[step] ?? []
            // "My App · weekly next step" + "My App · weekly worry step" → "My App · weekly next step, weekly worry step"
            let prefix = pages.first.flatMap { $0.components(separatedBy: " · ").first }
            let title = pages.count > 1 && pages.allSatisfy({ $0.hasPrefix((prefix ?? "") + " · ") })
                ? (prefix ?? "") + " · " + pages.map { $0.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }.joined(separator: ", ")
                : pages.joined(separator: ", ")
            return (title, details[step] ?? step)
        }
    }
}

/// A plain list row for the Log: title, a grey detail line, and an optional note on the right.
struct LogRow: View {
    let title: String
    var detail: String = ""
    var trailing: String? = nil
    var trailingTint: Color = Brand.secondaryText

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.callout).foregroundStyle(trailingTint).fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension InboxPage {
    static func shortDate(_ day: String?) -> String {
        guard let day, let date = try? Date(day + "T12:00:00Z", strategy: .iso8601) else { return day ?? "" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: Activity

struct ActivityPage: View {
    let entries: [AuditEntry]

    var body: some View {
        GlassPanel(title: "Every step, newest first", symbol: "clock.arrow.circlepath", tint: Brand.Category.social) {
            let groups = ActivityGroup.make(entries)
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { i, group in
                    let date = Date(timeIntervalSince1970: Double(group.first.at) / 1000)
                    // One heading per day ("Today", "Yesterday", "26 Nov") instead of the date on every row.
                    if i == 0 || !Calendar.current.isDate(date, inSameDayAs: Date(timeIntervalSince1970: Double(groups[i - 1].first.at) / 1000)) {
                        Text(Self.dayHeading(date)).font(.callout.weight(.semibold)).padding(.top, i == 0 ? 0 : 8)
                    }
                    HStack(spacing: 12) {
                        Text(date, format: .dateTime.hour().minute())
                            .monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 80, alignment: .leading)
                        Text(group.label)
                        Spacer()
                        Text(group.subject).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.callout)
                }
            }
        }
    }

    static func dayHeading(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}

/// Two columns in a fixed ratio, each at its own natural height, top-aligned; below `stackBelow` they stack.
struct RatioColumns: Layout {
    var leading: CGFloat = 1
    var trailing: CGFloat = 2
    var spacing: CGFloat = 14
    var stackBelow: CGFloat = 900

    private func widths(_ total: CGFloat) -> (CGFloat, CGFloat)? {
        guard total >= stackBelow else { return nil }
        let usable = total - spacing
        let a = (usable * leading / (leading + trailing)).rounded()
        return (a, usable - a)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 1000
        guard subviews.count == 2 else {
            return CGSize(width: total, height: subviews.first?.sizeThatFits(.init(width: total, height: nil)).height ?? 0)
        }
        if let (a, b) = widths(total) {
            let h = max(subviews[0].sizeThatFits(.init(width: a, height: nil)).height,
                        subviews[1].sizeThatFits(.init(width: b, height: nil)).height)
            return CGSize(width: total, height: h)
        }
        let h = subviews.map { $0.sizeThatFits(.init(width: total, height: nil)).height }.reduce(0, +) + spacing
        return CGSize(width: total, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else {
            subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
            return
        }
        if let (a, b) = widths(bounds.width) {
            subviews[0].place(at: bounds.origin, proposal: .init(width: a, height: nil))
            subviews[1].place(at: CGPoint(x: bounds.minX + a + spacing, y: bounds.minY), proposal: .init(width: b, height: nil))
        } else {
            let first = subviews[0].sizeThatFits(.init(width: bounds.width, height: nil)).height
            subviews[0].place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + first + spacing), proposal: .init(width: bounds.width, height: nil))
        }
    }
}

/// A card grid where every card in a row is as tall as the row's tallest card (Apple's comparison rule),
/// with as many columns of at least `minWidth` as fit. A short last row widens its cards to fill the width,
/// like widgets stepping up a size, so the grid never ends in an empty hole.
/// A subview marked `.gridFullWidth()` (a table-bearing section card, for example) gets its own full row.
enum EqualRowsPlanning {
    static let fallbackWidth: CGFloat = 1200
    /// Upper bound so column math stays inside `Int` and a first unbounded layout pass stays cheap.
    static let maxWidth: CGFloat = 100_000

    /// Finite, non-negative width safe for column math. Nil, NaN, and infinite proposals
    /// (common on SwiftUI's first layout pass) fall back to `fallback`.
    static func saneWidth(_ width: CGFloat?, fallback: CGFloat = fallbackWidth) -> CGFloat {
        guard let width, width.isFinite else { return fallback }
        if width < 0 { return 0 }
        return min(width, maxWidth)
    }

    /// How many columns of at least `minWidth` fit in `width`. Never calls `Int(_:)` on a
    /// non-finite or out-of-range value, which traps (`EXC_BREAKPOINT`).
    static func columnCount(width: CGFloat, minWidth: CGFloat, spacing: CGFloat) -> Int {
        guard minWidth.isFinite, minWidth > 0 else { return 1 }
        let minW = minWidth
        let sp = (spacing.isFinite && spacing >= 0) ? spacing : 0
        let w = saneWidth(width)
        let denom = minW + sp
        guard denom > 0, denom.isFinite else { return 1 }
        let raw = (w + sp) / denom
        guard raw.isFinite, raw > 0 else { return 1 }
        if raw >= CGFloat(Int.max) { return Int.max }
        return max(1, Int(raw))
    }

    /// Width of one cell in a row of `itemCount` items. Always finite and ≥ 0.
    static func cellWidth(rowWidth: CGFloat, itemCount: Int, spacing: CGFloat) -> CGFloat {
        let n = max(1, itemCount)
        let w = saneWidth(rowWidth)
        let sp = (spacing.isFinite && spacing >= 0) ? spacing : 0
        let cell = (w - sp * CGFloat(n - 1)) / CGFloat(n)
        guard cell.isFinite else { return w }
        return max(0, cell)
    }

    /// Splits `count` items into row ranges. `fullWidth[i] == true` puts item i on its own row.
    static func rows(count: Int, fullWidth: [Bool], columns: Int) -> [Range<Int>] {
        let cols = max(1, columns)
        guard count > 0 else { return [] }
        var result: [Range<Int>] = []
        var start = 0
        var taken = 0
        for i in 0..<count {
            if i < fullWidth.count, fullWidth[i] {
                if taken > 0 { result.append(start..<(start + taken)) }
                result.append(i..<(i + 1))
                start = i + 1
                taken = 0
                continue
            }
            if taken == cols {
                result.append(start..<i)
                start = i
                taken = 0
            }
            taken += 1
        }
        if taken > 0 { result.append(start..<(start + taken)) }
        return result
    }
}

private struct GridFullWidthKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Place this subview on its own row in an `EqualRowsGrid`, using the full width.
    func gridFullWidth(_ on: Bool = true) -> some View {
        layoutValue(key: GridFullWidthKey.self, value: on)
    }
}

struct EqualRowsGrid: Layout {
    var minWidth: CGFloat = 400
    var spacing: CGFloat = 14

    struct Row { let range: Range<Int>; let cell: CGFloat; let height: CGFloat }

    /// The rows already measured, by width. Sizing and placing ask for the same ones, and a grid inside a grid doubled
    /// that at every level: opening Reach measured the same cards hundreds of times. SwiftUI empties it (the default
    /// `updateCache`) whenever a card changes, so a card is never cut off by an old height.
    struct Measured { var rows: [CGFloat: [Row]] = [:] }

    func makeCache(subviews: Subviews) -> Measured { Measured() }

    private func rows(_ width: CGFloat, _ subviews: Subviews, _ cache: inout Measured) -> [Row] {
        let w = EqualRowsPlanning.saneWidth(width)
        if let known = cache.rows[w] { return known }
        let made = measure(w, subviews)
        cache.rows[w] = made
        return made
    }

    private func measure(_ w: CGFloat, _ subviews: Subviews) -> [Row] {
        let cols = EqualRowsPlanning.columnCount(width: w, minWidth: minWidth, spacing: spacing)
        let flags = subviews.map { $0[GridFullWidthKey.self] }
        return EqualRowsPlanning.rows(count: subviews.count, fullWidth: flags, columns: cols).compactMap { range in
            guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= subviews.count else { return nil }
            let cell = EqualRowsPlanning.cellWidth(rowWidth: w, itemCount: range.count, spacing: spacing)
            let height = range.map { subviews[$0].sizeThatFits(.init(width: cell, height: nil)).height }
                .filter(\.isFinite)
                .max() ?? 0
            return Row(range: range, cell: cell, height: max(0, height))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Measured) -> CGSize {
        let width = EqualRowsPlanning.saneWidth(proposal.width)
        let r = rows(width, subviews, &cache)
        let height = r.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, r.count - 1))
        let safeHeight = height.isFinite ? max(0, height) : 0
        return CGSize(width: width, height: safeHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Measured) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews, &cache) {
            for (col, i) in row.range.enumerated() {
                guard subviews.indices.contains(i) else { continue }
                let x = bounds.minX + CGFloat(col) * (row.cell + spacing)
                let point = CGPoint(x: x.isFinite ? x : bounds.minX, y: y.isFinite ? y : bounds.minY)
                subviews[i].place(at: point, proposal: .init(width: row.cell, height: row.height))
            }
            if y.isFinite { y += row.height + spacing }
        }
    }
}

/// Rotating progress indicator + label shared across Log & Today waiting action buttons.
struct WaitingBusyLabel: View {
    let title: String
    let busyTitle: String
    let busy: Bool

    var body: some View {
        HStack(spacing: 6) {
            if busy {
                ProgressView()
                    .controlSize(.small)
            }
            Text(busy ? busyTitle : title)
        }
    }
}

/// Inline failure note shown directly inside a waiting card when sending or approving fails.
struct WaitingErrorBanner: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(Brand.bad)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Above an email that may already have gone out (the app stopped mid-send, or the mail server never answered): look
/// first, then say so or send it again. Hmunmawi never sends it again by itself.
private struct MaybeSentNotice: View {
    let action: WaitingAction
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(Job.maySentNote, systemImage: "questionmark.circle.fill")
                .font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true)
            Button("It was sent") { Task { await model.confirmSent(action.job) } }
                .buttonStyle(.pill).disabled(model.isWaitingBusy(action.job.id))
                .help("Finishes this card without sending anything")
        }
    }
}

/// Editable outbound outreach draft in Log → Waiting with pinned recipient and MailCheck DNS status.
private struct OutreachWaitingRow: View {
    let action: WaitingAction
    let model: AppModel
    @State private var editing = false
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var savedSubject = ""
    @State private var savedBody = ""
    @State private var savingDraft = false
    @State private var mailCheck: Outreach.MailCheck?

    private var toAddress: String { action.job.payload[path: "to"]?.string ?? "" }
    private var hasUnsavedChanges: Bool { subject != savedSubject || bodyText != savedBody }

    var body: some View {
        let isSending = model.isWaitingApproving(action.job.id)
        let isSkipping = model.isWaitingSkipping(action.job.id)
        let isBusy = isSending || isSkipping || savingDraft
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title).font(.body.weight(.medium))
                    Text("To: \(toAddress) · via \(MailSender.modeDescription)")
                        .font(.callout).foregroundStyle(.secondary)
                    if isSending {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Sending via \(MailSender.modeDescription)…")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if action.job.maySent {
                        MaybeSentNotice(action: action, model: model)
                    } else if let err = model.jobErrors[action.job.id] {
                        WaitingErrorBanner(text: err)
                    }
                    if let mc = mailCheck, !mc.ok {
                        Label("Mail DNS warning: \(mc.advice.first ?? "SPF/DKIM/DMARC incomplete")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(Brand.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button(editing ? "Hide" : "Edit") { editing.toggle() }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.skip(action.job) } } label: {
                    WaitingBusyLabel(title: "Skip", busyTitle: "Skipping…", busy: isSkipping)
                }.buttonStyle(.pill).disabled(isBusy)
                Button {
                    Task {
                        if editing && hasUnsavedChanges {
                            savingDraft = true
                            await model.updateOutreachDraft(action.job, subject: subject, body: bodyText)
                            savedSubject = subject
                            savedBody = bodyText
                            savingDraft = false
                        }
                        await model.approve(action.job, sendAgain: action.job.maySent)
                    }
                } label: {
                    WaitingBusyLabel(title: action.job.maySent ? "Send again" : "Send", busyTitle: "Sending…", busy: isSending)
                }.buttonStyle(.pillProminent).disabled(isBusy)
            }
            if editing {
                TextField("Subject", text: $subject).textFieldStyle(.roundedBorder).disabled(isBusy)
                TextEditor(text: $bodyText).font(.callout).frame(minHeight: 110, maxHeight: 200)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    .disabled(isBusy)
                HStack {
                    Spacer()
                    Button {
                        Task {
                            savingDraft = true
                            defer { savingDraft = false }
                            await model.updateOutreachDraft(action.job, subject: subject, body: bodyText)
                            savedSubject = subject
                            savedBody = bodyText
                        }
                    } label: {
                        WaitingBusyLabel(title: "Save draft", busyTitle: "Saving…", busy: savingDraft)
                    }
                    .buttonStyle(.pill)
                    .disabled(isBusy || !hasUnsavedChanges)
                }
            }
        }
        .onAppear {
            let s = action.job.payload[path: "subject"]?.string ?? ""
            let b = action.job.payload[path: "body"]?.string ?? ""
            subject = s; bodyText = b
            savedSubject = s; savedBody = b
        }
        .onChange(of: action.job.payload) { _, newPayload in
            let s = newPayload[path: "subject"]?.string ?? ""
            let b = newPayload[path: "body"]?.string ?? ""
            let wasDirty = hasUnsavedChanges
            savedSubject = s; savedBody = b
            if !wasDirty { subject = s; bodyText = b }
        }
        .task {
            let own = UserDefaults.standard.string(forKey: Outreach.ownKey) ?? ""
            if let domain = ReplyMatch.domain(own), mailCheck == nil {
                mailCheck = await Outreach.mailCheck(domain: domain)
            }
        }
    }
}

/// Editable outbound release notification job in Log → Waiting (all, subset, or single recipient) with
/// per-recipient overrides, live spam/wording lint, test sends, and MailCheck DNS status.
private struct ReleaseNotifyWaitingRow: View {
    let action: WaitingAction
    let model: AppModel
    @State private var subscribers = ReleaseSubscribers.shared
    @State private var editing = false
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var savedSubject = ""
    @State private var savedBody = ""
    @State private var selectedEmails: Set<String> = []
    @State private var useExplicitSelection = false
    @State private var savedTargetEmails: [String]? = nil
    @State private var overrides: [String: ReleaseSubscribersStore.RecipientOverride] = [:]
    @State private var savedOverrides: [String: ReleaseSubscribersStore.RecipientOverride] = [:]
    @State private var showRecipients = false
    @State private var editingRecipient: String? = nil
    @State private var overrideSubject = ""
    @State private var overrideBody = ""
    @State private var savingDraft = false
    @State private var mailCheck: Outreach.MailCheck?
    @State private var sendingTest = false
    @State private var sendingRecipientTest: String? = nil
    @State private var testNote: String?

    private var appName: String {
        action.job.payload[path: "app"]?.string?.trimmedNilIfEmpty ?? ""
    }

    private var appVersion: String {
        action.job.payload[path: "version"]?.string?.trimmedNilIfEmpty ?? ""
    }

    private var allowResend: Bool {
        action.job.payload[path: "allow_resend"] == .bool(true) && (savedTargetEmails?.count == 1 || (useExplicitSelection && selectedEmails.count == 1))
    }

    private var allAppActiveSubscribers: [ReleaseSubscriber] {
        subscribers.subscribers(forApp: appName).filter(\.isActive)
    }

    private var eligiblePool: [ReleaseSubscriber] {
        ReleaseSubscribersStore.eligibleRecipients(
            in: subscribers.book,
            app: appName,
            version: appVersion,
            allowResend: allowResend
        )
    }

    private var effectiveSelectedEmails: [String] {
        if useExplicitSelection {
            return selectedEmails.sorted()
        }
        return eligiblePool.map { $0.email.lowercased() }.sorted()
    }

    private var effectiveCount: Int {
        if useExplicitSelection { return selectedEmails.count }
        let eligibleCount = eligiblePool.count
        return eligibleCount > 0 ? eligibleCount : Int(safe: action.job.payload[path: "recipient_count"]?.number ?? 0)
    }

    private var sendButtonTitle: String {
        let count = effectiveCount
        if useExplicitSelection || savedTargetEmails != nil {
            return count == 1 ? "Send to 1" : "Send to \(count)"
        }
        return count > 0 ? "Send batch (\(count))" : "Send batch"
    }

    private var currentVersions: [String: String] {
        var versions: [String: String] = [:]
        for snap in model.snapshots("app.snapshot") {
            if let a = snap.app, let v = snap.payload[path: "version"]?.string?.trimmedNilIfEmpty {
                versions[a] = v
            }
        }
        if !appName.isEmpty, !appVersion.isEmpty {
            versions[appName] = appVersion
            versions[ComingSoon.shortName(appName)] = appVersion
        }
        return versions
    }

    private var targetSelectionChanged: Bool {
        let current: [String]? = useExplicitSelection ? selectedEmails.sorted() : nil
        return current != savedTargetEmails
    }

    private var overrideEditorDirty: Bool {
        guard let email = editingRecipient else { return false }
        let existing = overrides[email]
        let baseS = existing?.subject ?? subject
        let baseB = existing?.body ?? {
            let sub = allAppActiveSubscribers.first { $0.email.lowercased() == email }
            return ReleaseNotifyTemplate.personalizeBody(bodyText, subscriberName: sub?.name)
        }()
        return overrideSubject != baseS || overrideBody != baseB
    }

    private var hasUnsavedChanges: Bool {
        subject != savedSubject || bodyText != savedBody || targetSelectionChanged || overrides != savedOverrides || overrideEditorDirty
    }

    private var selfTestAddress: String? {
        let candidates = [
            UserDefaults.standard.string(forKey: Outreach.ownKey) ?? "",
            MailSender.smtpConfig.from,
        ]
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if SMTPConfig.isSingleEmail(trimmed) { return trimmed }
        }
        return nil
    }

    private func otherWaitingDraftEmails() -> Set<String> {
        var out = Set<String>()
        for other in model.waiting where other.job.id != action.job.id && other.job.kind == "release.notify" {
            guard (other.job.payload[path: "app"]?.string ?? "").caseInsensitiveCompare(appName) == .orderedSame,
                  (other.job.payload[path: "version"]?.string ?? "") == appVersion else { continue }
            if let targets = ReleaseSubscribersStore.decodeTargetEmails(from: other.job.payload) {
                out.formUnion(targets)
            }
        }
        return out
    }

    var body: some View {
        let isSendingBatch = model.isWaitingApproving(action.job.id)
        let isSkipping = model.isWaitingSkipping(action.job.id)
        let isBusy = isSendingBatch || isSkipping || savingDraft
        let customCount = effectiveSelectedEmails.filter { overrides[$0] != nil }.count
        let subtitleParts = [
            "\(effectiveCount) recipient\(effectiveCount == 1 ? "" : "s")",
            customCount > 0 ? "\(customCount) custom" : nil,
            "via \(MailSender.modeDescription)"
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title).font(.body.weight(.medium))
                    Text(subtitleParts.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                    if !editing {
                        if !subject.isEmpty {
                            Text(subject)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                        }
                        if !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(bodyText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    if isSendingBatch {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Sending release notifications…")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let err = model.jobErrors[action.job.id] {
                        WaitingErrorBanner(text: err)
                    }
                    if let mc = mailCheck, !mc.ok {
                        Label("Mail DNS warning: \(mc.advice.first ?? "SPF/DKIM/DMARC incomplete")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(Brand.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button(editing ? "Hide" : "Edit") { editing.toggle() }.buttonStyle(.pill).disabled(isBusy)
                Button {
                    Task { await sendTest(subject: subject, body: bodyText, recipientName: nil, tag: nil) }
                } label: {
                    WaitingBusyLabel(title: "Send test", busyTitle: "Sending…", busy: sendingTest && sendingRecipientTest == nil)
                }
                .buttonStyle(.pill)
                .disabled(isBusy || sendingTest || selfTestAddress == nil)
                .help(selfTestAddress.map { "Send a test copy to \($0)" } ?? "Set your sending email in Outreach → Setup first")
                Button { Task { await model.skip(action.job) } } label: {
                    WaitingBusyLabel(title: "Skip", busyTitle: "Skipping…", busy: isSkipping)
                }.buttonStyle(.pill).disabled(isBusy)
                Button {
                    Task {
                        if hasUnsavedChanges {
                            savingDraft = true
                            commitEditingOverrideIfOpen()
                            await persistDraft()
                            savingDraft = false
                        }
                        await model.approve(action.job)
                    }
                } label: {
                    WaitingBusyLabel(title: sendButtonTitle, busyTitle: "Sending…", busy: isSendingBatch)
                }.buttonStyle(.pillProminent).disabled(isBusy || effectiveCount == 0)
            }
            if let testNote {
                Text(testNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if editing {
                TextField("Subject", text: $subject).textFieldStyle(.roundedBorder).disabled(isBusy)
                TextEditor(text: $bodyText).font(.callout).frame(minHeight: 110, maxHeight: 200)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    .disabled(isBusy)
                if let lintProblem = ReleaseNotifySpamLint.problem(bodyText, subject: subject, wording: Wording.rules, versions: currentVersions) {
                    Label(lintProblem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Brand.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }

                DisclosureGroup("Recipients (\(effectiveCount) selected\(customCount > 0 ? " · \(customCount) custom" : ""))", isExpanded: $showRecipients) {
                    recipientsEditor(isBusy: isBusy)
                        .padding(.top, 6)
                }
                .font(.callout.weight(.medium))

                HStack {
                    Spacer()
                    Button {
                        Task {
                            savingDraft = true
                            defer { savingDraft = false }
                            commitEditingOverrideIfOpen()
                            await persistDraft()
                        }
                    } label: {
                        WaitingBusyLabel(title: "Save draft", busyTitle: "Saving…", busy: savingDraft)
                    }
                    .buttonStyle(.pill)
                    .disabled(isBusy || !hasUnsavedChanges)
                }
            }
        }
        .onAppear { loadFromPayload(action.job.payload, force: true) }
        .onChange(of: action.job.payload) { _, newPayload in
            loadFromPayload(newPayload, force: false)
        }
        .task {
            let own = UserDefaults.standard.string(forKey: Outreach.ownKey) ?? ""
            let fallback = own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? MailSender.smtpConfig.from : own
            if let domain = ReplyMatch.domain(fallback), mailCheck == nil {
                mailCheck = await Outreach.mailCheck(domain: domain)
            }
        }
    }

    @ViewBuilder
    private func recipientsEditor(isBusy: Bool) -> some View {
        let pool = allAppActiveSubscribers
        let overlap = otherWaitingDraftEmails()
        let poolEmails = Set(eligiblePool.map { $0.email.lowercased() })
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("All") {
                    useExplicitSelection = false
                    selectedEmails = poolEmails
                }
                .buttonStyle(.pill)
                .disabled(isBusy || eligiblePool.isEmpty)
                Button("None") {
                    useExplicitSelection = true
                    selectedEmails.removeAll()
                }
                .buttonStyle(.pill)
                .disabled(isBusy)
                Spacer()
                Text("Customize any person's note without affecting others.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if pool.isEmpty {
                Text("No active subscribers for \(appName).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(pool) { sub in
                    let email = sub.email.lowercased()
                    let alreadySentOn = ReleaseSubscribersStore.sentDate(in: subscribers.book, app: appName, version: appVersion, email: email)
                    let isBlockedAlreadySent = alreadySentOn != nil && !allowResend
                    let isIncluded = !isBlockedAlreadySent && (useExplicitSelection ? selectedEmails.contains(email) : poolEmails.contains(email))
                    let hasOverride = overrides[email] != nil
                    let isExpanded = editingRecipient == email
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Button {
                                guard !isBlockedAlreadySent else { return }
                                if !useExplicitSelection {
                                    useExplicitSelection = true
                                    selectedEmails = poolEmails
                                }
                                if selectedEmails.contains(email) { selectedEmails.remove(email) }
                                else { selectedEmails.insert(email) }
                            } label: {
                                Image(systemName: isIncluded ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(isIncluded ? Brand.Category.users : .secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(isBusy || isBlockedAlreadySent)

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(sub.name?.trimmedNilIfEmpty ?? sub.email)
                                        .font(.callout.weight(.medium))
                                    if sub.name?.trimmedNilIfEmpty != nil {
                                        Text(sub.email)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if isBlockedAlreadySent {
                                        Text("Already sent")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.16), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    } else if hasOverride {
                                        Text("Custom")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Brand.Category.web.opacity(0.16), in: Capsule())
                                            .foregroundStyle(Brand.Category.web)
                                    } else {
                                        Text("Default")
                                            .font(.caption2)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.12), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if overlap.contains(email) {
                                    Text("Also in another waiting draft for \(appName) \(appVersion)")
                                        .font(.caption2)
                                        .foregroundStyle(Brand.caution)
                                }
                            }
                            Spacer()
                            if !isBlockedAlreadySent {
                                Button("Send only") {
                                    useExplicitSelection = true
                                    selectedEmails = [email]
                                }
                                .buttonStyle(.pill)
                                .disabled(isBusy || (useExplicitSelection && selectedEmails == [email]))
                                Button(isExpanded ? "Done" : "Customize") {
                                    if isExpanded {
                                        commitEditingOverrideIfOpen()
                                        editingRecipient = nil
                                    } else {
                                        commitEditingOverrideIfOpen()
                                        let existing = overrides[email]
                                        overrideSubject = existing?.subject ?? subject
                                        overrideBody = existing?.body ?? ReleaseNotifyTemplate.personalizeBody(bodyText, subscriberName: sub.name)
                                        editingRecipient = email
                                    }
                                }
                                .buttonStyle(.pill)
                                .disabled(isBusy)
                            }
                        }

                        if isExpanded {
                            VStack(alignment: .leading, spacing: 6) {
                                TextField("Subject for \(sub.name?.trimmedNilIfEmpty ?? sub.email)", text: $overrideSubject)
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(isBusy)
                                TextEditor(text: $overrideBody)
                                    .font(.callout)
                                    .frame(minHeight: 90, maxHeight: 170)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                                    .disabled(isBusy)
                                let personalizedPreview = ReleaseNotifyTemplate.personalizeBody(overrideBody, subscriberName: sub.name)
                                if let ovLint = ReleaseNotifySpamLint.problem(personalizedPreview, subject: overrideSubject, wording: Wording.rules, versions: currentVersions) {
                                    Label(ovLint, systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Brand.caution)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                HStack(spacing: 8) {
                                    Button("Reset to shared") {
                                        overrides[email] = nil
                                        editingRecipient = nil
                                    }
                                    .buttonStyle(.pill)
                                    .disabled(isBusy)
                                    Button {
                                        Task { await sendTest(subject: overrideSubject, body: overrideBody, recipientName: sub.name, tag: email) }
                                    } label: {
                                        WaitingBusyLabel(title: "Send test", busyTitle: "Sending…", busy: sendingTest && sendingRecipientTest == email)
                                    }
                                    .buttonStyle(.pill)
                                    .disabled(isBusy || sendingTest || selfTestAddress == nil)
                                    Spacer()
                                    Button("Save note") {
                                        commitEditingOverrideIfOpen()
                                        editingRecipient = nil
                                    }
                                    .buttonStyle(.pillProminent)
                                    .disabled(isBusy)
                                }
                            }
                            .padding(8)
                            .background(Brand.Category.web.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
    }

    private func commitEditingOverrideIfOpen() {
        guard let email = editingRecipient else { return }
        let sTrim = overrideSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        let bTrim = overrideBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let sub = allAppActiveSubscribers.first { $0.email.lowercased() == email }
        let sharedPersonal = ReleaseNotifyTemplate.personalizeBody(bodyText, subscriberName: sub?.name).trimmingCharacters(in: .whitespacesAndNewlines)
        let sharedSubj = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let sameAsShared = (sTrim == sharedSubj && bTrim == sharedPersonal)
        if sameAsShared || (sTrim.isEmpty && bTrim.isEmpty) {
            overrides[email] = nil
        } else {
            overrides[email] = ReleaseSubscribersStore.RecipientOverride(
                subject: sTrim == sharedSubj ? nil : sTrim.trimmedNilIfEmpty,
                body: bTrim == sharedPersonal ? nil : bTrim.trimmedNilIfEmpty
            )
        }
    }

    private func loadFromPayload(_ payload: JSONValue, force: Bool) {
        let s = payload[path: "subject"]?.string ?? ""
        let b = payload[path: "body"]?.string ?? ""
        let targets = ReleaseSubscribersStore.decodeTargetEmails(from: payload)
        let ov = ReleaseSubscribersStore.decodeOverrides(from: payload)
        let wasDirty = !force && hasUnsavedChanges
        savedSubject = s; savedBody = b
        savedTargetEmails = targets
        savedOverrides = ov
        if !wasDirty {
            subject = s; bodyText = b
            overrides = ov
            if let targets {
                useExplicitSelection = true
                selectedEmails = Set(targets)
            } else {
                useExplicitSelection = false
                selectedEmails = Set(eligiblePool.map { $0.email.lowercased() })
            }
        }
    }

    private func persistDraft() async {
        let targetsToSave: [String] = useExplicitSelection ? selectedEmails.sorted() : []
        let singleLabel: String? = targetsToSave.count == 1
            ? (allAppActiveSubscribers.first { $0.email.lowercased() == targetsToSave[0] }?.name?.trimmedNilIfEmpty ?? targetsToSave[0])
            : nil
        let count = useExplicitSelection ? targetsToSave.count : eligiblePool.count
        await model.updateReleaseNotifyDraft(
            action.job,
            subject: subject,
            body: bodyText,
            targetEmails: targetsToSave,
            targetLabel: singleLabel,
            overrides: overrides,
            recipientCount: count
        )
        savedSubject = subject
        savedBody = bodyText
        savedTargetEmails = targetsToSave.isEmpty ? nil : targetsToSave
        savedOverrides = overrides
    }

    private func sendTest(subject rawSubject: String, body rawBody: String, recipientName: String?, tag: String?) async {
        guard let to = selfTestAddress else {
            testNote = "Set your sending email in Outreach → Setup first."
            return
        }
        let testSubject = rawSubject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (action.job.payload[path: "subject"]?.string ?? "Release update test")
            : rawSubject
        let testBody = rawBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (action.job.payload[path: "body"]?.string ?? "")
            : rawBody
        sendingTest = true
        sendingRecipientTest = tag
        defer { sendingTest = false; sendingRecipientTest = nil }
        let personalBody = ReleaseNotifyTemplate.personalizeBody(testBody, subscriberName: recipientName)
        let res = await MailSender.send(
            to: to,
            subject: "[Test] \(testSubject)",
            body: personalBody
        )
        testNote = "Test to \(to): \(res.note)"
    }
}

private extension InboxPage {
    enum WaitingDisplayRow: Identifiable {
        case setKeyBatch(connection: String, items: [WaitingAction])
        case single(WaitingAction)

        var id: String {
            switch self {
            case .setKeyBatch(let conn, let items): return "batch|\(conn)|\(items.map { String($0.id) }.joined(separator: ","))"
            case .single(let a): return "single|\(a.id)"
            }
        }
    }

    static func groupWaiting(_ actions: [WaitingAction]) -> [WaitingDisplayRow] {
        var batchedByConn: [String: [WaitingAction]] = [:]
        var connOrder: [String] = []
        var others: [WaitingAction] = []
        for a in actions {
            if a.job.kind == "agent.request",
               a.job.payload[path: "command"]?.string == "set-key",
               let conn = a.job.payload[path: "args.connection"]?.string, !conn.isEmpty {
                if batchedByConn[conn] == nil { connOrder.append(conn) }
                batchedByConn[conn, default: []].append(a)
            } else {
                others.append(a)
            }
        }
        var out: [WaitingDisplayRow] = []
        for conn in connOrder {
            if let list = batchedByConn[conn], list.count > 1 {
                out.append(.setKeyBatch(connection: conn, items: list))
            } else if let only = batchedByConn[conn]?.first {
                out.append(.single(only))
            }
        }
        out += others.map { .single($0) }
        return out
    }
}

/// Formats grouped `set-key` lines cleanly, revealing plain values only when the connection's manifest explicitly marks the field non-secret.
enum SetKeyBatchPreview {
    static func displayLine(job: Job, connection: String, addOns: [AddOnRow]) -> String {
        let field = job.payload[path: "args.field"]?.string ?? "field"
        let value = previewValue(job: job, connection: connection, field: field, addOns: addOns)
        return "\(field) = \(value ?? "•••")"
    }

    static func previewValue(job: Job, connection: String, field: String, addOns: [AddOnRow]) -> String? {
        guard let setting = addOns.first(where: { $0.id == connection })?.manifest.settings.first(where: { $0.key == field }),
              !setting.type.hasPrefix("secret") else { return nil }
        if let v = job.payload[path: "args.value"]?.string, !v.isEmpty { return v }
        guard let summary = job.payload[path: "summary"]?.string,
              let range = summary.range(of: " value=") else { return nil }
        let extracted = String(summary[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return extracted.isEmpty || extracted == "•••" ? nil : extracted
    }
}

/// One Waiting card grouping multi-field `set-key` setups for a single connection (secrets masked as •••).
private struct SetKeyBatchWaitingRow: View {
    let connection: String
    let items: [WaitingAction]
    let model: AppModel
    @State private var expanded = false

    private func fieldLine(_ action: WaitingAction) -> String {
        SetKeyBatchPreview.displayLine(job: action.job, connection: connection, addOns: model.addOns)
    }

    var body: some View {
        let isApproving = items.contains { model.isWaitingApproving($0.job.id) }
        let isSkipping = items.contains { model.isWaitingSkipping($0.job.id) }
        let isBusy = isApproving || isSkipping
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Configure \(connection) (\(items.count) fields)").font(.body.weight(.medium))
                    Text(items.map(fieldLine).joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(expanded ? nil : 2)
                }
                Spacer()
                Button(expanded ? "Less" : "Details") { expanded.toggle() }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.skipBatch(items.map(\.job)) } } label: {
                    WaitingBusyLabel(title: "Skip all", busyTitle: "Skipping…", busy: isSkipping)
                }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.approveBatch(items.map(\.job)) } } label: {
                    WaitingBusyLabel(title: "Approve all", busyTitle: "Approving…", busy: isApproving)
                }.buttonStyle(.pillProminent).disabled(isBusy)
            }
        }
    }
}

/// Editable proactive App Store review reply in Log → Waiting (alwaysAsk).
private struct ReviewReplyWaitingRow: View {
    let action: WaitingAction
    let model: AppModel
    @State private var editing = false
    @State private var replyText = ""
    @State private var savedReply = ""
    @State private var savingDraft = false

    private var hasUnsavedChanges: Bool { replyText != savedReply }

    private var reviewSummary: String {
        let title = action.job.payload[path: "review_title"]?.string ?? ""
        let body = action.job.payload[path: "review_body"]?.string ?? ""
        return title.isEmpty ? body : "“\(title)” — \(body)"
    }

    var body: some View {
        let isPosting = model.isWaitingApproving(action.job.id)
        let isSkipping = model.isWaitingSkipping(action.job.id)
        let isBusy = isPosting || isSkipping || savingDraft
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title).font(.body.weight(.medium))
                    Text(reviewSummary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text(replyText).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if isPosting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Posting review reply…").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let err = model.jobErrors[action.job.id] {
                        WaitingErrorBanner(text: err)
                    }
                }
                Spacer()
                Button(editing ? "Hide" : "Edit") { editing.toggle() }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.skip(action.job) } } label: {
                    WaitingBusyLabel(title: "Skip", busyTitle: "Skipping…", busy: isSkipping)
                }.buttonStyle(.pill).disabled(isBusy)
                Button {
                    Task {
                        if editing && hasUnsavedChanges {
                            savingDraft = true
                            await model.updateReviewReplyDraft(action.job, reply: replyText)
                            savedReply = replyText
                            savingDraft = false
                        }
                        await model.approve(action.job)
                    }
                } label: {
                    WaitingBusyLabel(title: "Post reply", busyTitle: "Posting…", busy: isPosting)
                }.buttonStyle(.pillProminent).disabled(isBusy)
            }
            if editing {
                TextEditor(text: $replyText).font(.callout).frame(minHeight: 90, maxHeight: 160)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    .disabled(isBusy)
                HStack {
                    Spacer()
                    Button {
                        Task {
                            savingDraft = true
                            defer { savingDraft = false }
                            await model.updateReviewReplyDraft(action.job, reply: replyText)
                            savedReply = replyText
                        }
                    } label: {
                        WaitingBusyLabel(title: "Save draft", busyTitle: "Saving…", busy: savingDraft)
                    }
                    .buttonStyle(.pill)
                    .disabled(isBusy || !hasUnsavedChanges)
                }
            }
        }
        .onAppear {
            let r = action.job.payload[path: "reply"]?.string ?? ""
            replyText = r; savedReply = r
        }
        .onChange(of: action.job.payload) { _, newPayload in
            let r = newPayload[path: "reply"]?.string ?? ""
            let wasDirty = hasUnsavedChanges
            savedReply = r
            if !wasDirty { replyText = r }
        }
    }
}

/// Waiting row for a `deal.pr` item: shows target repo/path + exact diff preview before opening a GitHub PR.
private struct DealPRWaitingRow: View {
    let action: WaitingAction
    let model: AppModel
    @State private var showPreview = true

    private var repo: String { action.job.payload[path: "repo"]?.string ?? "" }
    private var targetPath: String { action.job.payload[path: "target_path"]?.string ?? "" }
    private var preview: String { action.job.payload[path: "preview"]?.string ?? "" }

    var body: some View {
        let isApproving = model.isWaitingApproving(action.job.id)
        let isSkipping = model.isWaitingSkipping(action.job.id)
        let isBusy = isApproving || isSkipping
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title).font(.body.weight(.medium))
                    Text("\(repo) · \(targetPath)")
                        .font(.callout).foregroundStyle(.secondary)
                    if isApproving {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Opening GitHub pull request…").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let err = model.jobErrors[action.job.id] {
                        WaitingErrorBanner(text: err)
                    }
                }
                Spacer()
                Button(showPreview ? "Hide diff" : "Preview") { showPreview.toggle() }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.skip(action.job) } } label: {
                    WaitingBusyLabel(title: "Skip", busyTitle: "Skipping…", busy: isSkipping)
                }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.approve(action.job) } } label: {
                    WaitingBusyLabel(title: "Open PR", busyTitle: "Opening…", busy: isApproving)
                }.buttonStyle(.pillProminent).disabled(isBusy)
            }
            if showPreview && !preview.isEmpty {
                Text(preview)
                    .font(.caption.monospaced())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.4)))
                    .textSelection(.enabled)
            }
        }
    }
}

/// Waiting row for a `deal.email` item: supports inline Subject/Body editing with dirty-state Save draft before sending.
private struct DealEmailWaitingRow: View {
    let action: WaitingAction
    let model: AppModel
    @State private var editing = false
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var savedSubject = ""
    @State private var savedBody = ""
    @State private var savingDraft = false

    private var hasUnsavedChanges: Bool { subject != savedSubject || bodyText != savedBody }
    private var recipient: String { action.job.payload[path: "to"]?.string ?? "" }

    var body: some View {
        let isSending = model.isWaitingApproving(action.job.id)
        let isSkipping = model.isWaitingSkipping(action.job.id)
        let isBusy = isSending || isSkipping || savingDraft
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title).font(.body.weight(.medium))
                    Text("To \(recipient) · via \(MailSender.modeDescription)")
                        .font(.callout).foregroundStyle(.secondary)
                    if isSending {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Sending deal pitch…").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if action.job.maySent {
                        MaybeSentNotice(action: action, model: model)
                    } else if let err = model.jobErrors[action.job.id] {
                        WaitingErrorBanner(text: err)
                    }
                }
                Spacer()
                Button(editing ? "Hide" : "Edit") { editing.toggle() }.buttonStyle(.pill).disabled(isBusy)
                Button { Task { await model.skip(action.job) } } label: {
                    WaitingBusyLabel(title: "Skip", busyTitle: "Skipping…", busy: isSkipping)
                }.buttonStyle(.pill).disabled(isBusy)
                Button {
                    Task {
                        if editing && hasUnsavedChanges {
                            savingDraft = true
                            await model.updateDealEmailDraft(action.job, subject: subject, body: bodyText)
                            savedSubject = subject; savedBody = bodyText
                            savingDraft = false
                        }
                        await model.approve(action.job, sendAgain: action.job.maySent)
                    }
                } label: {
                    WaitingBusyLabel(title: action.job.maySent ? "Send again" : "Send", busyTitle: "Sending…", busy: isSending)
                }.buttonStyle(.pillProminent).disabled(isBusy)
            }
            if editing {
                TextField("Subject", text: $subject).textFieldStyle(.roundedBorder).disabled(isBusy)
                TextEditor(text: $bodyText).font(.callout).frame(minHeight: 110, maxHeight: 200)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    .disabled(isBusy)
                HStack {
                    Spacer()
                    Button {
                        Task {
                            savingDraft = true
                            defer { savingDraft = false }
                            await model.updateDealEmailDraft(action.job, subject: subject, body: bodyText)
                            savedSubject = subject; savedBody = bodyText
                        }
                    } label: {
                        WaitingBusyLabel(title: "Save draft", busyTitle: "Saving…", busy: savingDraft)
                    }
                    .buttonStyle(.pill)
                    .disabled(isBusy || !hasUnsavedChanges)
                }
            }
        }
        .onAppear {
            let s = action.job.payload[path: "subject"]?.string ?? ""
            let b = action.job.payload[path: "body"]?.string ?? ""
            subject = s; bodyText = b; savedSubject = s; savedBody = b
        }
        .onChange(of: action.job.payload) { _, newPayload in
            let s = newPayload[path: "subject"]?.string ?? ""
            let b = newPayload[path: "body"]?.string ?? ""
            let wasDirty = hasUnsavedChanges
            savedSubject = s; savedBody = b
            if !wasDirty { subject = s; bodyText = b }
        }
    }
}
