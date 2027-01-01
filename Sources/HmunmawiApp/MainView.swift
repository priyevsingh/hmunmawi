import HmunmawiCore
import SwiftUI

/// Detects two-finger horizontal trackpad swipes to switch tabs smoothly.
private struct TrackpadSwipeHandler: NSViewRepresentable {
    let onSwipe: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(on: view, onSwipe: onSwipe)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onSwipe = onSwipe
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var onSwipe: ((Int) -> Void)?
        private var monitor: Any?
        private var accumX: CGFloat = 0
        private var triggered = false

        func install(on view: NSView, onSwipe: @escaping (Int) -> Void) {
            self.onSwipe = onSwipe
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak view] event in
                guard let self, let view, event.window === view.window else { return event }
                if event.phase == .began {
                    self.accumX = 0
                    self.triggered = false
                }
                guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.4 else { return event }
                self.accumX += event.scrollingDeltaX
                if !self.triggered, abs(self.accumX) > 70 {
                    self.triggered = true
                    self.onSwipe?(self.accumX < 0 ? 1 : -1)
                }
                if event.phase == .ended || event.phase == .cancelled {
                    self.accumX = 0
                    self.triggered = false
                }
                return event
            }
        }

        isolated deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case today = "Today"
    case apps = "Apps"
    case log = "Log"
    case automations = "Automations"
    case studio = "Studio"

    /// The pages in the switch. Studio is there only while it is switched on.
    static var shown: [Page] { StudioPrefs.isOn ? allCases : allCases.filter { $0 != .studio } }
    /// A page by its name, when it is one you can open right now.
    static func named(_ raw: String) -> Page? { Page(rawValue: raw.capitalized).flatMap { shown.contains($0) ? $0 : nil } }

    var id: Self { self }

    var symbol: String {
        switch self {
        case .today: "mountain.2.fill"
        case .apps: "app.badge.fill"
        case .log: "tray.full.fill"
        case .automations: "point.3.connected.trianglepath.dotted"
        case .studio: "film.stack"
        }
    }

    var shortcut: KeyEquivalent { KeyEquivalent(Character("\(Page.allCases.firstIndex(of: self)! + 1)")) }
}

/// Today is one continuous story; each chapter gathers what used to be a separate dashboard.
enum Chapter: String, CaseIterable, Identifiable {
    case pulse = "Pulse", money = "Money", growth = "Growth"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .pulse: "waveform.path.ecg"
        case .money: "banknote.fill"
        case .growth: "chart.line.uptrend.xyaxis"
        }
    }

    /// Where sections sent by add-ons (their `page` value) appear.
    var sectionKeys: [String] {
        switch self {
        case .pulse: ["overview", "health"]
        case .money: ["revenue"]
        case .growth: ["growth"]
        }
    }
}

struct MainView: View {
    let model: AppModel
    // `open Hmunmawi.app --args -HMPage Revenue` opens a page directly (handy for screenshots).
    @AppStorage("HMPage") private var page: Page = .today
    @AppStorage(StudioPrefs.onKey) private var studioOn = false
    @State private var detail = DetailPresenter()
    @State private var permissions = Permissions.shared
    @AppStorage("HMSetupStep") private var setupStep = 0
    @AppStorage("HMSetupDone") private var setupDone = false
    @State private var refreshing = false
    @State private var visited: Set<Page> = [.today]
    @State private var appActive = NSApp.isActive
    @State private var todayDate = Date.now
    @Bindable private var whatsNew = WhatsNewState.shared

    var body: some View {
        // Developer design boards, only with the -HMStyleBoard launch option (see StyleBoard / OverviewConcepts).
        if UserDefaults.standard.string(forKey: "HMStyleBoard") == "overview" {
            OverviewConcepts(model: model)
        } else if UserDefaults.standard.bool(forKey: "HMStyleBoard") {
            StyleBoard(model: model)
        } else {
            mainBody
        }
    }

    private var mainBody: some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if visited.contains(.today) {
                    FrontPage(model: model, isActiveTab: page == .today)
                        .opacity(page == .today ? 1 : 0)
                        .allowsHitTesting(page == .today)
                        .accessibilityHidden(page != .today)
                        .zIndex(page == .today ? 1 : 0)
                }
                if visited.contains(.apps) {
                    AppsPager(model: model)
                        .opacity(page == .apps ? 1 : 0)
                        .allowsHitTesting(page == .apps)
                        .accessibilityHidden(page != .apps)
                        .zIndex(page == .apps ? 1 : 0)
                }
                if visited.contains(.automations) {
                    AutomationsPage(model: model, isActiveTab: page == .automations)
                        .opacity(page == .automations ? 1 : 0)
                        .allowsHitTesting(page == .automations)
                        .accessibilityHidden(page != .automations)
                        .zIndex(page == .automations ? 1 : 0)
                }
                if studioOn, visited.contains(.studio) {
                    StudioPage(model: model, isActiveTab: page == .studio)
                        .opacity(page == .studio ? 1 : 0)
                        .allowsHitTesting(page == .studio)
                        .accessibilityHidden(page != .studio)
                        .zIndex(page == .studio ? 1 : 0)
                }
                if visited.contains(.log) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            InboxPage(model: model)
                        }
                        .readableWidth()
                    }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .opacity(page == .log ? 1 : 0)
                    .allowsHitTesting(page == .log)
                    .accessibilityHidden(page != .log)
                    .zIndex(page == .log ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(TrackpadSwipeHandler { direction in
                let all = Page.shown
                guard let idx = all.firstIndex(of: page) else { return }
                let next = idx + direction
                guard all.indices.contains(next) else { return }
                page = all[next]
            })
            // One button look across every page and the sheets they open: a button that doesn't pick its own
            // style is a pill (toolbar buttons sit outside this, so they keep the system look).
            .buttonStyle(.pill)
        }
        // Startup problems, connections waiting for your OK, or a slow launch step: said plainly at the top.
        // Above the page, never over it (it used to cover the greeting line).
        .safeAreaInset(edge: .top, spacing: 0) { VStack(spacing: 0) { StartupBanners(model: model); HiddenIconHint() } }
        .overlay { ZoomedDetail(presenter: detail).buttonStyle(.pill) }
        // After the zoomed card so a live or replayed payment moment is visible even when a story is open
        // (Purchases lives inside Open Money; a moment under that card would be hidden).
        .overlay { SaleMoment(event: model.flash, token: model.flashToken, replay: model.flashReplays) }
        .environment(detail)
        .environment(model)
        .onAppear {
            if !studioOn, page == .studio { page = .today }   // remembered from before Studio was switched off
            visited.insert(page)
            if model.requestedApp != nil { page = .apps }
        }
        .onChange(of: page, initial: true) { _, new in
            Doing.page(new.rawValue)
            Doing.step("opening a page")
        }
        .onChange(of: page) { _, new in
            visited.insert(new)
            detail.closeAll()
        }
        .onChange(of: studioOn) { _, on in if !on, page == .studio { page = .today } }
        .onChange(of: model.requestedApp) { _, new in
            if new != nil { page = .apps }
        }

        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in LastSeen.markLeft() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            appActive = false
            LastSeen.markLeft()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            todayDate = .now
        }
        // The Mac going to sleep or locking also ends a look, whichever app is in front.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in LastSeen.markLeft() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in LastSeen.markLeft() }
        // Quiet for a few minutes with the app in front counts as having left (the clock starts when you stopped).
        .task(id: appActive) {
            LastSeen.recoverFromUnexpectedEnd()
            guard appActive else { return }
            while !Task.isCancelled {
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                LastSeen.tick(idle: idle, appActive: true)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        // Back on screen after running in the background: catch up if stale instead of stalling the first click.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appActive = true
            todayDate = .now
            Task { await model.refreshIfStale(minInterval: 15) }
        }
        .navigationTitle(page == .today ? "Hmunmawi" : page.rawValue)
        .navigationSubtitle(todayDate.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .sheet(isPresented: $whatsNew.showingHistory) {
            WhatsNewHistorySheet()
        }
        .toolbar {
            // Three spaces in one Liquid Glass switch; the story itself carries the rest.
            ToolbarItem(placement: .principal) {
                Picker("Space", selection: $page) {
                    ForEach(studioOn ? Page.allCases : Page.shown) { p in
                        Text(p == .log && model.visibleWaiting.count > 0 ? "Log (\(model.visibleWaiting.count))" : p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minWidth: studioOn ? 520 : 440, idealWidth: studioOn ? 560 : 480)
                .background {
                    // ⌘1-⌘4 (and ⌘5 with Studio on) switch spaces (shortcuts only: one way to each page, no extra menu).
                    ForEach(studioOn ? Page.allCases : Page.shown) { p in
                        Button("") { page = p }.keyboardShortcut(p.shortcut, modifiers: .command).hidden()
                    }
                }
            }
            ToolbarItem(placement: .navigation) { ProjectSwitcher(detail: detail) }
            ToolbarItem {
                // On Overview the ticker already shows new moments; elsewhere the pill announces them briefly.
                StatusPill(status: model.status, truth: model.truth, flash: page == .today ? nil : model.flash)
                    .environment(model)
            }
            ToolbarItem {
                // Today's story zooms open from here: the day in one line, then Win / Worry / Next.
                Button {
                    let rect = NSApp.keyWindow.map { CGRect(x: $0.frame.width - 300, y: 20, width: 120, height: 30) } ?? .zero
                    detail.closeAll()   // the toolbar always starts a fresh story, never stacked on an open card
                    detail.show(view: AnyView(TodaysStoryCard(model: model).environment(model).environment(detail)), from: rect)
                } label: {
                    Label("Today's story", systemImage: "text.book.closed.fill")
                }
                .help("Today's story")
            }
            ToolbarItem {
                Button {
                    Task {
                        refreshing = true
                        await model.refreshSmart()
                        refreshing = false
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .symbolEffect(.rotate, isActive: refreshing || model.checkProgress != nil)
                }
                .keyboardShortcut("r", modifiers: .command)   // ⌘R smart refresh
                .help("Refresh now (⌘R) · Hold Shift (⇧⌘R) to check all sources")
                .background {
                    Button("") {
                        Task { await model.checkAll() }
                    }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .hidden()
                }
            }
            ToolbarItem { PanelButton() }
            ToolbarItem {
                OpenSettingsButton { Label("Settings", systemImage: "gearshape") }
            }
        }
        .task { ScrollGate.install(); await model.load() }
        .sheet(isPresented: Binding(get: { setupDone && model.showApproveAgain }, set: { model.showApproveAgain = $0 })) {
            ApproveAgainSheet(model: model).buttonStyle(.pill)
        }
        .sheet(isPresented: Binding(get: { !setupDone }, set: { setupDone = !$0 })) {
            SetupFlow(model: model, permissions: permissions, start: setupStep) { setupDone = true; setupStep = 0 }
        }
    }
}

/// One notice at a time across the top of the window: a failed start (with Retry), approved connections that
/// changed and need your OK again (instead of silently showing sample data), or a slow launch step.
private struct StartupBanners: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let problem = model.startError {
            banner(symbol: "exclamationmark.triangle.fill", tint: Brand.bad, text: problem) {
                Button("Retry") { Task { await model.retryStart() } }.buttonStyle(.pillProminent)
            }
        } else if model.lowDisk {
            banner(symbol: "externaldrive.badge.exclamationmark", tint: Brand.bad,
                   text: "Your disk is almost full (under 1 GB free). New data may not be saved until you free some space.") { EmptyView() }
        } else if !model.changedAddOns.isEmpty {
            let names = model.changedAddOns
            let who = names.count == 1 ? "\(names[0]) was" : "\(names.count) connections were"
            banner(symbol: "checkmark.shield", tint: Brand.caution,
                   text: "\(who) updated and \(names.count == 1 ? "needs" : "need") your OK again. Your data is safe; \(names.count == 1 ? "its" : "their") numbers pause until then.") {
                Button("Review") {
                    UserDefaults.standard.set("connections", forKey: "HMSettingsTab")
                    openWindow(id: "settings")
                }.buttonStyle(.pillProminent)
            }
        } else if let p = model.checkProgress {
            HStack(spacing: 10) {
                ProgressView(value: Double(p.completed), total: Double(max(p.total, 1)))
                    .frame(width: 90)
                Text("Checking \(p.currentName) (\(p.completed)/\(p.total))…")
                    .font(.callout.weight(.medium))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule()).padding(.top, 10)
        } else if let note = model.busyNote {
            Label { Text(note) } icon: { ProgressView().controlSize(.small) }
                .font(.callout.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule()).padding(.top, 10)
        }
    }

    private func banner<A: View>(symbol: String, tint: Color, text: String, @ViewBuilder action: () -> A) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            action()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.top, 10).padding(.horizontal, 40)
    }
}
