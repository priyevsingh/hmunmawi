import AppKit
import HmunmawiCore
import SwiftUI

/// Opens the app's windows from AppKit (Dock menu, notification taps) with SwiftUI's own action, captured once.
@MainActor enum WindowOpener {
    static var open: OpenWindowAction?
    static func show(page: String? = nil, app: String? = nil) {
        if let app, !app.isEmpty { AppDelegate.model?.requestedApp = app }
        if let page, let p = Page.named(page) { UserDefaults.standard.set(p.rawValue, forKey: "HMPage") }
        if page == "permissions" {
            UserDefaults.standard.set("permissions", forKey: "HMSettingsTab")
            open?(id: "settings")
        } else if page == "settings" {
            open?(id: "settings")
        } else {
            open?(id: "main")
        }
        NSApp.activate()
        // Opened from the menu bar panel: that panel closing hands focus back to the last app, so ask again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NSApp.activate() }
    }
}

/// The menu bar icon: an "H" with a health dot (green all good, amber a look, red broken, grey not set up or
/// paused), and one optional number. It pulses once on a new purchase (not with Reduce Motion).
struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = MenuBarSettings.shared

    var body: some View {
        let counts = ["waiting": model.waiting.count,
                      "problems": model.truth.dot == .idle ? 0 : model.truth.problems.count]  // same list as the dot
        let badge = MenuBarFacts.badge(settings.number.rawValue, events: model.events, isSample: model.isDemo, counts: counts,
                                       hideZero: settings.hideZero, showSymbol: settings.numberSymbol,
                                       amount: { Money.shared.amount($0) }, money: { Money.shared.format($0, from: Money.shared.target, decimals: 0) })
        let pulse = model.flash.map { PaymentMoment.canPlay($0) ? Int64(model.flashToken) : 0 } ?? 0
        HStack(spacing: 3) {
            // MenuBarExtra labels drop inline symbols in Text, so the symbol is drawn into the icon image.
            Image(nsImage: MenuBarIcon.image(model.truth.dot, symbol: badge?.symbol))
                .symbolEffect(.bounce, value: reduceMotion ? 0 : pulse)
            if let badge { Text(badge.text).monospacedDigit() }
        }
        .task(id: badge.map { "\(settings.number.title): \($0.text)" } ?? "Hmunmawi: \(model.truth.headline)") {
            // MenuBarExtra ignores .help, so the tooltip goes on the status item's own button.
            let tip = badge.map { "\(settings.number.title): \($0.text)" } ?? "Hmunmawi: \(model.truth.headline)"
            try? await Task.sleep(for: .milliseconds(300))
            MenuBarIcon.setTooltip(tip)
        }
        .accessibilityLabel("Hmunmawi, \(model.truth.headline)\(badge.map { ", \(settings.number.title): \($0.text)" } ?? "")")
        .onAppear { WindowOpener.open = openWindow }
    }
}

enum MenuBarIcon {
    /// Drawn at display time so the "H" follows the menu bar's light or dark look; the dot keeps its colour.
    @MainActor static func image(_ dot: HealthTruth.Dot, symbol: String? = nil) -> NSImage {
        let key = "\(dot)|\(symbol ?? "")"
        if let cached = cache[key] { return cached }
        let sym = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        let size = NSSize(width: width(symbolWidth: sym?.size.width), height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            if let sym {
                // Tint the template symbol with the menu bar's label colour at draw time.
                let s = sym.size
                let r = NSRect(x: rect.width - s.width, y: (rect.height - s.height) / 2, width: s.width, height: s.height)
                let tinted = NSImage(size: s, flipped: false) { tr in
                    sym.draw(in: tr); NSColor.labelColor.set(); tr.fill(using: .sourceAtop); return true
                }
                tinted.draw(in: r)
            }
            let font = NSFont.systemFont(ofSize: 13, weight: .heavy)
            let h = NSAttributedString(string: "H", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            let hs = h.size()
            h.draw(at: NSPoint(x: 0, y: (rect.height - hs.height) / 2))
            let color: NSColor = switch dot {
            case .good: .systemGreen
            case .attention: .systemOrange
            case .broken: .systemRed
            case .idle: .systemGray
            }
            let d = NSRect(x: baseWidth - 6.5, y: 1, width: 6, height: 6)
            NSColor.windowBackgroundColor.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: d.insetBy(dx: -1, dy: -1)).fill()
            color.setFill()
            NSBezierPath(ovalIn: d).fill()
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "Hmunmawi"
        cache[key] = img
        return img
    }
    @MainActor private static var cache: [String: NSImage] = [:]

    /// The "H" and its dot, in points. Slim on purpose: a full menu bar beside the notch hides the widest-placed icons.
    static let baseWidth: CGFloat = 16
    /// The whole image: the "H" plus an optional symbol before the number.
    static func width(symbolWidth: CGFloat?) -> CGFloat { baseWidth + (symbolWidth.map { $0 + 3 } ?? 0) }

    /// Puts the hover text on this app's menu bar button (found in the status bar windows; no private API).
    @MainActor static func setTooltip(_ tip: String) {
        func buttons(_ v: NSView) -> [NSStatusBarButton] {
            (v as? NSStatusBarButton).map { [$0] } ?? v.subviews.flatMap(buttons)
        }
        for w in NSApp.windows where String(describing: type(of: w)).contains("StatusBar") {
            if let v = w.contentView { buttons(v).forEach { $0.toolTip = tip } }
        }
    }
}

/// The panel under the icon: today, connections (problems first), the live feed, quick numbers, the AI pause
/// (view only), what waits for you, and Open / Check all / Pause / Settings / Quit.
struct MenuBarPanel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.panelClose) private var panelClose
    @State private var settings = MenuBarSettings.shared
    @State private var policy = AIPolicyService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Closes this panel (the menu-bar extra or the floating copy) so what happens next is not hidden behind it.
    private func closePanel() {
        if let panelClose {
            panelClose()   // the floating copy (shortcut / window button): its openWindow isn't a scene's, keep the saved one
        } else {
            WindowOpener.open = openWindow
            dismiss()   // the panel closes once it hands you to a window, instead of floating over it
        }
    }

    private func open(_ page: String, app: String? = nil) {
        closePanel()
        WindowOpener.show(page: page, app: app)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.isDemo {
                Label("Sample numbers until you connect App Store Connect", systemImage: "eye")
                    .font(.callout).foregroundStyle(.secondary)
            }
            // The number beside the icon leads: clicking "3 problems" opens on those problems, "2 waiting" on what waits.
            if settings.number == .problems { connections; needsALook }
            if settings.number == .waiting { waiting }
            let _ = model.shownDay
            let t = MenuBarFacts.today(model.events, amount: { Money.shared.amount($0) })
            Button { open(model.waiting.isEmpty ? "today" : "log") } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TODAY").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Image(systemName: "info.circle").font(.caption2).foregroundStyle(.secondary)
                            .help(CardInfo.menuBar(model))
                        Spacer()
                        if !model.waiting.isEmpty {
                            Text("\(model.waiting.count) waiting")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Brand.caution.opacity(0.18), in: Capsule())
                                .foregroundStyle(Brand.caution)
                        }
                    }
                    Text(MenuBarFacts.headline(t, money: { Money.shared.format($0, from: Money.shared.target, decimals: 0) }))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(model.truth.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(model.truth.color.opacity(0.18), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            if !Routines.shared.runningSince.isEmpty {
                let titles = Routines.shared.runningSince.keys.sorted().map { id in
                    MyRoutines.read().first { $0.id == id }?.title ?? id
                }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Running: \(titles.joined(separator: ", "))")
                        .font(.caption.weight(.medium)).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if settings.number != .problems { connections; needsALook }
            feed
            if settings.showQuickNumbers { quickNumbers }
            outreachNudge
            aiPause
            macPermissions
            if settings.number != .waiting { waiting }
            if let p = settings.pauseText { Label(p, systemImage: "bell.slash").font(.callout).foregroundStyle(.secondary) }
            replayRow
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: MenuBarIcon.image(model.truth.dot))
            Text("Hmunmawi").font(.headline)
            Spacer()
            Label(model.truth.headline, systemImage: model.truth.symbol)
                .font(.callout.weight(.medium)).foregroundStyle(model.truth.color)
        }
    }

    @ViewBuilder private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content()
        }
    }

    @ViewBuilder private var connections: some View {
        let rows = model.status.connections.sorted { (!$0.healthy ? 0 : 1, $0.name) < (!$1.healthy ? 0 : 1, $1.name) }
        if !rows.isEmpty {
            section("Connections") {
                if rows.allSatisfy({ $0.healthy && $0.waiting == nil }) {
                    HStack(spacing: 4) {
                        // No .help on these dots: a hover tooltip sits over the Latest rows directly underneath.
                        ForEach(rows) { c in Circle().fill(Brand.good).frame(width: 7, height: 7) }
                        Text("All \(rows.count) working").font(.callout).foregroundStyle(.secondary).padding(.leading, 4)
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(Self.connectionsSummaryLabel(names: rows.map(\.name)))
                } else {
                    let broken = rows.filter { !$0.healthy || $0.waiting != nil }
                    Text("\(rows.count - broken.count) of \(rows.count) working").font(.callout).foregroundStyle(.secondary)
                    ForEach(broken.prefix(5)) { c in
                        Button { open("settings") } label: {
                            HStack(spacing: 6) {
                                Circle().fill(c.color).frame(width: 7, height: 7)
                                Text(c.name).font(.callout)
                                Spacer()
                                if let w = c.waiting { Text(w).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                                if !c.healthy { Text("Fix").font(.callout).foregroundStyle(.secondary) }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if broken.count > 5 { Text("and \(broken.count - 5) more in Settings").font(.caption).foregroundStyle(.secondary) }
                }
            }
        } else if !model.isDemo {
            EmptyView()
        }
    }

    /// What makes the dot amber or red, named (the header only counts it). Connections and permissions have their
    /// own rows, so only the rest is listed here.
    @ViewBuilder private var needsALook: some View {
        let shown = Set(model.status.connections.filter { !$0.healthy || $0.waiting != nil }.map(\.name))
        let rest = model.truth.dot == .attention || model.truth.dot == .broken
            ? model.truth.problems.filter { p in !shown.contains { p.hasPrefix($0) } } : []
        if !rest.isEmpty {
            section(model.truth.dot == .broken ? "Needs fixing" : "Needs a look") {
                ForEach(rest.prefix(3), id: \.self) { p in
                    Button { open("today") } label: {
                        Label(p, systemImage: "exclamationmark.circle").font(.callout).lineLimit(2)
                            .foregroundStyle(model.truth.color)
                    }
                    .buttonStyle(.plain)
                }
                if rest.count > 3 { Text("and \(rest.count - 3) more on Today").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var feed: some View {
        let items = MenuBarFacts.feed(model.events, limit: settings.feedCount)
        if !items.isEmpty {
            section(model.isDemo ? "Latest (sample)" : "Latest") {
                ForEach(items) { e in
                    Button {
                        let targetPage = e.kind == "review.new" || e.kind == "asc.webhook" || e.kind == "ci.build" || e.kind == "release.stage" ? "apps" : "today"
                        open(targetPage, app: targetPage == "apps" ? e.app : nil)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: icon(e.kind)).foregroundStyle(tint(e)).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Self.heading(e)).font(.callout.weight(.medium)).lineLimit(1)
                                Text(Self.line(e)).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Text(Ago.text(millis: e.occurredAt))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MenuBarRowStyle())
                }
            }
        }
    }

    /// VoiceOver name list for the compact "all working" dots (no hover tooltip).
    static func connectionsSummaryLabel(names: [String]) -> String {
        "All \(names.count) connections working: " + names.joined(separator: ", ")
    }

    /// Who the moment is about. App Store Connect's version updates carry no app of their own (the version line names
    /// it), so they read "App Store Connect" instead of "Hmunmawi", which made one app's review look like this app's.
    static func heading(_ e: StoredEvent) -> String {
        if let app = e.app, !app.isEmpty { return app }
        switch e.kind {
        case "asc.webhook", "release.stage": return "App Store Connect"
        case "ci.build": return "Build"
        default: return "Hmunmawi"
        }
    }

    /// The feed line without repeating the app name already shown above it; old raw ping titles read plainly.
    static func line(_ e: StoredEvent) -> String {
        var s = EventText.describe(e)
        if s.hasPrefix("webhookPingCreated") { return "Apple's test ping arrived: live updates work" }
        if let app = e.app, s.hasSuffix(" for \(app)") { s.removeLast(" for \(app)".count) }
        return s
    }

    private func icon(_ kind: String) -> String {
        switch kind {
        case "revenue.purchase": "bag.fill"
        case "revenue.renewal": "arrow.triangle.2.circlepath"
        case "revenue.refund", "revenue.cancelled": "arrow.uturn.backward"
        case "review.new": "star.fill"
        default: "shippingbox.fill"
        }
    }
    private func tint(_ e: StoredEvent) -> Color {
        if MenuBarFacts.isAdverse(e) { return Brand.bad }
        if e.kind == "review.new" { return (e.payload[path: "rating"]?.number ?? 5) <= 2 ? Brand.caution : Brand.Category.users }
        return e.kind.hasPrefix("revenue.") ? Brand.good : .secondary
    }

    @ViewBuilder private var quickNumbers: some View {
        let ev = model.isDemo ? [] : model.events
        let x = OwnerConfig.current.usesXFileFeed || !XFileFeed.shared.effectivePath.isEmpty || XSafariReader.shared.apiActive ? MenuBarFacts.latest(ev, kind: "growth.x", field: "followers") : nil
        let yt = MenuBarFacts.latest(ev, kind: "growth.youtube", field: "subscribers")
        let visitors = MenuBarFacts.latest(ev, kind: "analytics.daily_users", field: "users")
        let subs = model.isDemo ? nil : model.payingNow().map { Double($0.now) }
        let items: [(String, String, Double)] = [("Subscribers", "creditcard", subs), ("On X", "person.2", x), ("On YouTube", "play.rectangle", yt),
                                                 ("Visitors, 1 day", "person.3", visitors)].compactMap { a in a.2.map { (a.0, a.1, $0) } }
        if !items.isEmpty {
            section("Numbers") {
                // Equal columns, so the gaps match whatever the numbers and labels are.
                HStack(alignment: .top, spacing: 8) {
                    ForEach(items, id: \.0) { i in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(MenuBarFacts.compact(i.2) ?? Int(i.2).formatted()).font(.headline).monospacedDigit()
                            Text(i.0).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    @ViewBuilder private var aiPause: some View {
        if Extras.current.aiPauseCard.on {
            let snap = AIPolicyDisplay.parse(policy.statusJSON, loadFailed: policy.lastError != nil && policy.statusJSON.isEmpty)
            section("AI routines") {
                Text(UsageWatch.pauseHeadline(blocked: snap.blocked, policyHeadline: AIPolicyDisplay.headline(snap),
                                             readings: UsageWatch.shared.readings))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            .task {
                await policy.refresh()
                await UsageWatch.shared.refresh()
            }
        }
    }

    @ViewBuilder private var macPermissions: some View {
        let missing = Permissions.shared.snapshot.requiredMissing
        if !missing.isEmpty {
            section("Needs permission") {
                ForEach(missing) { item in
                    Button { open("permissions") } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "lock.shield").foregroundStyle(Brand.caution)
                            Text("Needs permission: \(item.title)").font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Text("Fix").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var outreachNudge: some View {
        let count = model.isDemo ? 0 : Outreach.newCount(Outreach.side().suggestions) { ProjectStore.shared.shows($0) }
        if count > 0 {
            Button { open("log") } label: {
                HStack(spacing: 8) {
                    Image(systemName: "megaphone.fill").foregroundStyle(Brand.Category.users)
                    Text("\(count) outreach suggestion\(count == 1 ? "" : "s") ready")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Text("Review").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6).padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(MenuBarRowStyle())
        }
    }

    @ViewBuilder private var waiting: some View {
        if !model.waiting.isEmpty {
            let nonCritical = model.waiting.filter { !AppModel.isCriticalWaiting($0.job) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("WAITING FOR YOU").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let bp = model.batchApproveProgress {
                        ProgressView(value: Double(bp.completed), total: Double(max(bp.total, 1)))
                            .controlSize(.mini).frame(width: 56)
                    } else if nonCritical.count >= 2 {
                        Button("Approve all (\(nonCritical.count))") {
                            Task { await model.approveAllNonCritical() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                ForEach(model.waiting.prefix(3)) { w in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button { open("log") } label: {
                            Label(w.title, systemImage: "hand.raised.fill")
                                .font(.callout)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        let busy = model.isWaitingApproving(w.job.id)
                        if let short = AppModel.studioShort(w.job) {
                            Button("Open") { closePanel(); StudioModel.shared.reveal(short) }.buttonStyle(.bordered).controlSize(.small)
                        } else {
                            Button {
                                Task { await model.approve(w.job) }
                            } label: {
                                if busy {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("Approve")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(busy)
                        }
                    }
                }
                if model.waiting.count > 3 { Text("and \(model.waiting.count - 3) more in Log").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var replayRow: some View {
        let last = model.lastReplayableMoment()
        Button("Replay last purchase animation") {
            closePanel()
            if let last { model.replaySaleMoment(last) }
        }
        .disabled(last == nil || reduceMotion)
        .help(reduceMotion
              ? "Turn off Reduce Motion in System Settings to play this."
              : last == nil
                ? "A purchase, trial, refund or other payment has to be in the list first."
                : "Play that payment's moment again. It uses the real row and doesn't add an entry or send a notification.")
        .controlSize(.small)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let p = model.checkProgress {
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: Double(p.completed), total: Double(max(p.total, 1)))
                        .controlSize(.small)
                    Text("Checking \(p.currentName) (\(p.completed)/\(p.total))…")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                Button("Open") { open("today") }.keyboardShortcut("o")
                Button(model.checkProgress != nil ? "Checking…" : "Check all") {
                    Task { await model.checkAll() }
                }
                .disabled(model.checkProgress != nil || model.isDemo)
            Menu(settings.notificationsPaused ? "Paused" : "Pause") {
                if settings.notificationsPaused { Button("Resume notifications") { settings.resume(); model.updateTruth() } }
                Button("For 1 hour") { settings.pause(.hour); model.updateTruth() }
                Button("Until tomorrow") { settings.pause(.untilTomorrow, quiet: model.quietHours); model.updateTruth() }
                Button("Until I switch them on") { settings.pause(.untilOn); model.updateTruth() }
            }
            .fixedSize()
            Spacer()
            Button { open("settings") } label: { Image(systemName: "gearshape") }.help("Settings").accessibilityLabel("Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.help("Quit Hmunmawi").accessibilityLabel("Quit Hmunmawi")
            }
        }
        .controlSize(.small)
    }
}

private struct MenuBarRowStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.10) : hovering ? Color.primary.opacity(0.06) : .clear)
            )
            .onHover { hovering = $0 }
    }
}
