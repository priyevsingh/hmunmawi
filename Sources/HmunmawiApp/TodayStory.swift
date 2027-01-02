import HmunmawiCore
import SwiftUI

/// Every purchase, by day. The newest show at once; older ones load on demand, a page at a time.
/// The greeting for the time of day (midnight to 5 counts as evening).
enum TodayStory {
    static var greeting: String {
        let h = Calendar.current.component(.hour, from: .now)
        // Between 10 pm and 5 am it's neither evening nor morning.
        return (5..<12).contains(h) ? "Good morning" : (12..<17).contains(h) ? "Good afternoon" : (17..<22).contains(h) ? "Good evening" : "Up late"
    }
}

struct PurchasesCard: View {
    let model: AppModel
    @State private var limit = 8
    @State private var rows: [StoredEvent] = []

    var body: some View {
        let days = Dictionary(grouping: rows) { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double($0.occurredAt) / 1000)) }
            .sorted { $0.key > $1.key }
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(symbol: "bag.fill", title: model.isDemo ? "Purchases · sample" : "Purchases", tint: Brand.Category.money,
                       info: CardFacts("Each sale, renewal, refund and review as it happens. An amount is what the customer paid, before Apple's cut and tax, so your share is smaller; ≈ is that amount at the latest exchange rate. It counts in your net proceeds once Apple's report has it, or earlier when the live estimate knows what Apple pays for that product.",
                                       events: rows, period: rows.isEmpty ? nil : "the newest \(rows.count) entries").text())
            ForEach(days, id: \.key) { day, list in
                VStack(alignment: .leading, spacing: 10) {
                    Text(Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday" : day.dayText)
                        .font(.callout).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 24, alignment: .top)], alignment: .leading, spacing: 10) {
                        ForEach(list) { PaymentRow(event: $0) }
                    }
                }
            }
            if rows.count >= limit {
                Button("Show earlier purchases") { limit += 20 }
                    .buttonStyle(.pill)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentCard(cornerRadius: 22)
        // Again on new purchases, a project switch, or sample <-> live data (not only "Show earlier").
        .task(id: "\(limit)|\(ProjectStore.shared.selectedID ?? "")|\(model.isDemo)|\(model.events.first?.id ?? 0)") {
            rows = await model.purchaseHistory(limit: limit)
        }
    }
}

/// Apps: each app is one full page; swipe (or use the arrows) to move between them.
struct AppsPager: View {
    enum AppSection: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case stability = "Stability & Reviews"
        case growth = "Growth & Releases"
        var id: Self { self }
    }

    let model: AppModel
    @State private var current: String?
    @State private var section: AppSection = .overview

    /// What Apps says when the picked project has no App Store app. A website project (Hill Trails) has none by design:
    /// say where its numbers are instead of suggesting an app name is missing.
    static func emptyState(_ project: Project) -> (title: String, detail: String) {
        if project.kind == .website {
            return ("\(project.name) is a website",
                    "It has no App Store apps, so there is nothing to show here. Its search, visitors and enquiries are on Today, and its routines on Automations. Pick All projects or an apps project to see apps.")
        }
        return ("No apps in this project",
                "Apps belong to the project whose members include their name. Pick another project, or add the app's name under Settings → Projects.")
    }

    /// What Apps says with no project picked and no app pages yet: how to get them, never a blank page.
    static func emptyState(ascConnected: Bool, isSample: Bool) -> (title: String, detail: String, action: String?) {
        if !ascConnected {
            return ("Your apps will appear here",
                    "Connect App Store Connect and each of your apps gets its own page: sales, reviews, ratings, versions and what Apple is reviewing." + (isSample ? " Today shows sample numbers until then." : ""),
                    "Connect App Store Connect")
        }
        return ("Reading your apps…", "App Store Connect is connected. The first read takes a few minutes; each app's page appears here when it's done.", nil)
    }

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let apps = model.snapshots("app.snapshot")
        let parts = AppPart.all(model: model, apps: apps)
        VStack(spacing: 12) {
            if apps.isEmpty, let project = ProjectStore.shared.selected {
                let empty = Self.emptyState(project)
                ContentUnavailableView(empty.title, systemImage: project.kind == .website ? "globe" : "app.badge",
                                       description: Text(empty.detail))
                    .padding(.top, 40).frame(maxWidth: .infinity)
            } else if apps.isEmpty, ComingSoon.releases(model).isEmpty {
                let empty = Self.emptyState(ascConnected: SetupState.ascConnected(model), isSample: model.isDemo)
                ContentUnavailableView {
                    HStack(spacing: 8) {
                        if empty.action == nil { ProgressView().controlSize(.small) }
                        Label(empty.title, systemImage: "app.badge")
                    }
                } description: {
                    Text(empty.detail)
                } actions: {
                    if let action = empty.action {
                        Button(action) {
                            UserDefaults.standard.set("connections", forKey: "HMSettingsTab")
                            openWindow(id: "settings")
                        }
                        .buttonStyle(.pillProminent)
                    }
                }
                .padding(.top, 40).frame(maxWidth: .infinity)
            }
            if apps.count > 1 || model.isDemo {
                HStack(spacing: 10) {
                    if apps.count > 1 {
                        let crashApps = Set(CrashFree.apps(model.events).filter(\.needsFixing).map(\.app))
                        let attention = AttentionItem.all(model)
                        ForEach(apps) { app in
                            let selected = current == app.app || (current == nil && app.id == apps.first?.id)
                            let name = app.app ?? ""
                            let reason = AttentionItem.dotReason(name, in: attention)
                            let dotColor: Color = crashApps.contains(name) ? Brand.bad : reason != nil ? Brand.caution : Brand.good
                            let ver = app.payload[path: "version"]?.string
                            Button { withAnimation(.smooth(duration: 0.2)) { current = app.app } } label: {
                                HStack(spacing: 8) {
                                    AppIcon(app: app.app, size: 22)
                                    Text(app.app ?? "").font(.callout.weight(selected ? .semibold : .regular))
                                    if let ver {
                                        Text("v\(ver)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Circle().fill(dotColor).frame(width: 6, height: 6)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(selected ? Color.primary.opacity(0.10) : .clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(crashApps.contains(name) ? "Crashes to fix: see Stability & Reviews" : reason ?? "Nothing serious to fix")
                        }
                    }
                    if model.isDemo {
                        Label("Sample data", systemImage: "sparkles")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)   // fills the window (no fixed column)
                .padding(.horizontal, 28).padding(.top, 16)
                .background {
                    if apps.count > 1 {
                        Button("") { stepApp(-1, in: apps) }.keyboardShortcut("[", modifiers: .command).hidden()
                        Button("") { stepApp(1, in: apps) }.keyboardShortcut("]", modifiers: .command).hidden()
                    }
                }
            }
            ReviewsInboxBanner(model: model).padding(.horizontal, 28)
            // Apps not on the App Store yet have no page of their own, so their launch track sits above.
            let paged = Set(apps.compactMap(\.app))
            ComingSoonStrip(model: model, only: { !paged.contains($0.app) })
                .frame(maxWidth: .infinity)   // fills the window (no fixed column)
                .zIndex(1)   // above the pages' scroll area, which would otherwise take its clicks
                .padding(.horizontal, 28)
            let activeApp = apps.first { $0.app == current } ?? apps.first
            if let snapshot = activeApp {
                Picker("App section", selection: $section) {
                    ForEach(AppSection.allCases) { s in Text(s.rawValue).tag(s) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 460)
                .padding(.horizontal, 28)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        switch section {
                        case .overview:
                            if parts.contains(.header) {
                                AppPartView(part: .header, snapshot: snapshot, model: model, standalone: true, onOpen: {})
                                    .padding(22)
                                    .contentCard(cornerRadius: 24)
                            }
                            let attention = AttentionItem.all(model).filter { $0.app == snapshot.app }
                            if !attention.isEmpty, parts.contains(.attention) {
                                AppPartView(part: .attention, snapshot: snapshot, model: model, standalone: true, onOpen: {})
                                    .padding(22)
                                    .contentCard(cornerRadius: 24)
                            }
                            ForEach(parts.filter { if case .section = $0 { return true }; return false }) { part in
                                AppPartView(part: part, snapshot: snapshot, model: model, standalone: true, onOpen: {})
                                    .padding(22)
                                    .contentCard(cornerRadius: 24)
                            }
                            if parts.contains(.trends) {
                                AppPartView(part: .trends, snapshot: snapshot, model: model, standalone: true, onOpen: {})
                                    .padding(22)
                                    .contentCard(cornerRadius: 24)
                            }
                        case .stability:
                            if parts.contains(.stability) {
                                AppPartView(part: .stability, snapshot: snapshot, model: model, standalone: true, onOpen: {})
                                    .padding(22)
                                    .contentCard(cornerRadius: 24)
                            }
                        case .growth:
                            let upcoming = ComingSoon.releases(model).filter { $0.app == snapshot.app }
                            if !upcoming.isEmpty {
                                VStack(alignment: .leading, spacing: 14) {
                                    ForEach(upcoming) { r in
                                        CardHeader(symbol: "shippingbox.fill", title: "Next version", tint: Brand.Category.users)
                                        LaunchTrack(release: r)
                                    }
                                }
                                .padding(22)
                                .contentCard(cornerRadius: 24)
                            }
                            if parts.contains(.release) || parts.contains(.timeline) || parts.contains(.codes) {
                                VStack(alignment: .leading, spacing: 16) {
                                    if parts.contains(.release) { AppPartView(part: .release, snapshot: snapshot, model: model, standalone: true, onOpen: {}) }
                                    if parts.contains(.timeline) { AppPartView(part: .timeline, snapshot: snapshot, model: model, standalone: true, onOpen: {}) }
                                    if parts.contains(.codes) { AppPartView(part: .codes, snapshot: snapshot, model: model, standalone: true, onOpen: {}) }
                                }
                                .padding(22)
                                .contentCard(cornerRadius: 24)
                            }
                            if let name = snapshot.app {
                                AppDiscovery(model: model, app: name)
                                ReleaseSubscribersSection(model: model, app: ComingSoon.shortName(name))
                                    .padding(22)
                                    .contentCard(cornerRadius: 24)
                            }
                            CompetitorsCard(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 28).padding(.bottom, 28)
                    .animation(.snappy(duration: 0.22), value: section)
                }
                // `--args -HMScrollY 0.6` opens each app page scrolled that far down (for screenshots); top otherwise.
                .defaultScrollAnchor(UnitPoint(x: 0.5, y: min(1, max(0, UserDefaults.standard.double(forKey: "HMScrollY")))))
                .id("\(snapshot.app ?? "")-\(section.rawValue)")
            }
        }
        .onAppear {
            if let req = model.requestedApp, apps.contains(where: { $0.app == req }) {
                current = req
                model.requestedApp = nil
            } else if current == nil {
                current = apps.first?.app
            }
        }
        .onChange(of: model.requestedApp) { _, req in
            if let req, apps.contains(where: { $0.app == req }) {
                current = req
                model.requestedApp = nil
            }
        }
        .onChange(of: apps.map(\.app)) { _, names in
            if let c = current, names.contains(c) { return }
            current = apps.first?.app
        }
    }

    private func stepApp(_ delta: Int, in apps: [StoredEvent]) {
        guard apps.count > 1 else { return }
        let idx = apps.firstIndex { $0.app == current } ?? 0
        let next = (idx + delta + apps.count) % apps.count
        withAnimation(.smooth(duration: 0.2)) { current = apps[next].app }
    }
}

extension View {
    /// Content fills the window at any size, maximized included (no fixed-width column); only the
    /// margins grow a little with the window. Pass a `max` only for a view that must stay narrow.
    func readableWidth(max: CGFloat = .infinity) -> some View { modifier(ReadableWidth(maxWidth: max)) }
}

private struct ReadableWidth: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth, alignment: .topLeading)
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
    }
}

/// The ambient backdrop: the system window colour with a soft radial tint of the scene's mood colour.
/// Zero-CPU static gradient at rest (no per-frame Metal shader); brightens once when a new sale or review arrives.
struct SceneBackdrop: View {
    let tint: Color
    var pulse: Int64?
    @State private var boost = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let baseOpacity = (colorScheme == .dark ? 0.14 : 0.09) + boost
        ZStack {
            Rectangle().fill(Color(nsColor: .windowBackgroundColor))
            RadialGradient(
                colors: [tint.opacity(baseOpacity), tint.opacity(baseOpacity * 0.25), .clear],
                center: UnitPoint(x: 0.5, y: 0.08),
                startRadius: 20,
                endRadius: 680
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: tint)
        .onChange(of: pulse) { _, new in
            guard new != nil, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.35)) { boost = 0.12 }
            Task {
                try? await Task.sleep(for: .seconds(1.1))
                withAnimation(.easeInOut(duration: 1.8)) { boost = 0 }
            }
        }
    }
}

extension EnvironmentValues {
    /// True while the scene holding this view is on screen; tiles, numbers and charts animate in when it turns on.
    @Entry var sceneActive: Bool = true
}

/// Content rises in when its scene arrives (and again each time you return to it).
struct Entrance: ViewModifier {
    let active: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active || reduceMotion ? 1 : 0)
            .offset(y: active || reduceMotion ? 0 : 26)
            .animation(.spring(response: 0.6, dampingFraction: 0.88).delay(active ? delay : 0), value: active)
    }
}

extension Chapter {
    /// Each scene's colour (category colours; green, orange and red stay for meaning).
    var tint: Color {
        switch self {
        case .pulse, .money: Brand.Category.money
        case .growth: Brand.Category.web
        }
    }
}

/// The day in one line: the top win, but the top worry (with the app named), and the counts.
@MainActor func storySummary(_ model: AppModel) -> (statement: String, number: String?, win: String?, worry: String?) {
        // A summary of the whole day (never a copy of one row): the top win, but the top worry.
        let names = StoryCards.ownNames(model)
        func short(_ f: Finding) -> String {
            let s = f.app.map { f.title.hasPrefix($0 + ": ") ? String(f.title.dropFirst($0.count + 2)) + " (" + $0 + ")" : f.title } ?? f.title
            return StoryCards.midSentence(s, names: [f.app].compactMap { $0 } + names)
        }
        let wins = model.findings.filter { $0.lane == .win }
        let worries = StoryBoard.rankedWorries(model)
        let worryText = worries.first.map(short)
        let statement: String
        switch (wins.first, worryText) {
        case let (w?, b?): statement = (short(w).prefix(1).uppercased() + short(w).dropFirst()) + ", but " + b
        case let (w?, nil): statement = short(w).prefix(1).uppercased() + short(w).dropFirst()
        case let (nil, b?): statement = b.prefix(1).uppercased() + b.dropFirst()
        default: statement = "A steady day: nothing out of the ordinary"
        }
        let counts = "\(min(wins.count, 3)) win\(wins.count == 1 ? "" : "s") · \(min(worries.count, 3)) worr\(worries.count == 1 ? "y" : "ies") · judged against each number's own normal · click any item for chart"
        let winText = wins.first.map { short($0).prefix(1).uppercased() + short($0).dropFirst() }
        return (statement, counts, winText, worryText.map { wins.isEmpty ? $0.prefix(1).uppercased() + $0.dropFirst() : $0 })}
