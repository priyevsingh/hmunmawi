import AppKit
import HmunmawiCore
import HmunmawiStudio
import SwiftUI

/// The Make step when Studio works in Google Flow itself: the first-time card, one button, how far it is, or why it stopped.
struct StudioFlowStep: View {
    let studio: StudioModel
    let short: Short
    let showWords: () -> Void
    @State private var flow = StudioFlow.shared
    @AppStorage(StudioPrefs.flowAgreedKey) private var agreed = false
    // The credits line follows the numbers read on Flow.
    @AppStorage(StudioPrefs.accountsKey) private var stored = Data()
    @AppStorage(StudioPrefs.accountKey) private var chosen = ""

    var body: some View {
        let _ = (stored, chosen)
        let account = StudioPrefs.account
        Group {
            if flow.running == short.id { working }
            else if !agreed || account.flowMark == nil || account.flowProject == nil { StudioFlowSetup(flow: flow) }
            else if let open = flow.open { waiting(open) }
            else { start }
        }
        .task { await flow.refresh() }
    }

    private var isPicture: Bool { short.state == .picture }

    @ViewBuilder private var working: some View {
        if flow.ask != nil { StudioFlowAsk(flow: flow) } else {
            StudioTitle(text: isPicture ? "Making the picture" : "Making the video", sub: flow.line)
            if flow.paused {
                Label("You are using the Mac, so Studio waits. Leave the mouse alone with Safari in front, and it goes on.", systemImage: "pause.circle").foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true)
            } else { ProgressView().controlSize(.small).accessibilityLabel("Working on Google Flow") }
            Text("Safari comes to the front for short moments and the mouse moves by itself then.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Stop") { flow.stop() }.accessibilityIdentifier("studio.flow.stop")
        }
    }

    @ViewBuilder private var start: some View {
        let clips = short.clipsMissing.count, one = short.redo != nil || short.clipsArrived > 0
        StudioTitle(text: isPicture ? "Make the picture" : short.redo.map { "Make clip \($0 + 1) again" } ?? "Now the video",
                    sub: "Studio opens Google Flow in Safari, adds the picture and the text, starts it and downloads the result. Leave the mouse alone while it clicks.")
        if !isPicture, let per = studio.site?.creditsPerClip { Text("Uses about \(per * (one ? 1 : clips)) credits\(StudioPrefs.credits.map { " of your \($0.left)" } ?? "").").foregroundStyle(.secondary) }
        problem
        HStack {
            Button(isPicture ? "Make it on Google Flow" : one ? "Make clip \((short.clipsMissing.first ?? 0) + 1)" : "Make the \(clips) clips") { flow.start(short.id) }
                .buttonStyle(.pillProminent).disabled(studio.busy != nil || flow.busy).accessibilityIdentifier("studio.flow.start")
            Button("Show the words", action: showWords)
            StudioKeepOld(studio: studio, short: short)
            StudioStop(studio: studio, id: short.id)
        }
        StudioAccountBar(studio: studio)
    }

    /// Something was sent and isn't here yet: it is looked for, never sent again by itself.
    @ViewBuilder private func waiting(_ open: FlowAttempt) -> some View {
        let mine = open.short == short.id, other = studio.rows.first { $0.id == open.short }?.title ?? "another Short"
        StudioTitle(text: mine ? "Flow was asked to make this" : "Flow still has “\(other)”",
                    sub: mine ? "Started \(open.started.formatted(.dateTime.day().month().hour().minute())). Studio looks for the result and never starts the same thing twice by itself."
                        : "Studio works on one thing at a time. Open that Short to fetch its result, or say that nothing was made.")
        problem
        HStack {
            if mine { Button("Look for it") { flow.start(short.id) }.buttonStyle(.pillProminent).disabled(flow.busy).accessibilityIdentifier("studio.flow.look") }
            else if studio.rows.contains(where: { $0.id == open.short && !$0.missing }) { Button("Open that Short") { Task { await studio.open_(open.short) } }.buttonStyle(.pillProminent) }
            ConfirmButton(title: "Don't wait for it", question: "Have you looked at your project on Flow?",
                          detail: "Studio then forgets this one. Starting again uses credits again, also if Flow did make it.") { flow.wasNotSent() }
            StudioStop(studio: studio, id: short.id)
        }
        if mine { Text("If it is on Flow already, you can also download it yourself and drop it here.").font(.callout).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var problem: some View {
        if let p = flow.problem, p.short == short.id {
            Label(p.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("studio.flow.problem")
            if p.text == SystemFlowMouse.needsAccess { Button("Open Accessibility settings") { Permissions.openSettings(MacPermissionCatalog.accessibilityURL) }.controlSize(.small) }
        }
    }
}

/// Before the first time: what it does, what could go wrong, and whether everything is there.
private struct StudioFlowSetup: View {
    let flow: StudioFlow
    @State private var permissions = Permissions.shared
    @State private var address = StudioPrefs.account.flowProject ?? ""

    var body: some View {
        StudioTitle(text: "Studio can work in Google Flow for you", sub: "It opens Flow in Safari, adds your picture and text, presses create and downloads the result. Safari comes to the front for that, and the mouse moves by itself.")
        Text("Google's terms don't clearly say whether a program may do this. Google could restrict your account. It uses your Flow credits, after reading how many are left, and never buys any. A sign-in, a robot check or new terms are always left to you.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        row("Hmunmawi may click (Accessibility)", permissions.accessibilityTrusted) { Permissions.openSettings(MacPermissionCatalog.accessibilityURL) }
        row("Hmunmawi may use Safari", permissions.safari == .granted) { Task { await permissions.askSafari() } }
        HStack {
            Text("Your project on Flow")
            TextField("Address of your project", text: $address, prompt: Text("https://flow.google.com/…/project/…")).textFieldStyle(.roundedBorder).accessibilityIdentifier("studio.flow.project")
        }
        if !address.isEmpty, FlowAddress.project(address) == nil { Text("Open your project on Flow and copy its whole address.").font(.callout).foregroundStyle(Brand.caution) }
        if let f = flow.found, !flow.checking {
            Text("Flow is signed in to \(f.name)\(f.credits.map { ", \($0) credits left" } ?? "").").font(.headline)
            if f.credits == nil { Text("The credits can't be read, so nothing could be started.").font(.callout).foregroundStyle(Brand.caution) }
        }
        if !flow.checking, flow.report?["create_button_reachable"] as? Bool == false { Text("The mouse can't reach Flow's create button in Safari. Make the window larger and check again.").font(.callout).foregroundStyle(Brand.caution) }
        if flow.checking { HStack { ProgressView().controlSize(.small); Text(flow.paused ? "You are using the Mac, so Studio waits." : flow.line).foregroundStyle(.secondary); Button("Stop") { flow.stop() } } }
        if let p = flow.checkProblem { Text(p).font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
        HStack {
            if ready { Button("Use this account") { flow.useFound() }.buttonStyle(.pillProminent).accessibilityIdentifier("studio.flow.use") }
            else { Button("Check Google Flow") { flow.check(project: FlowAddress.project(address)) }.buttonStyle(.pillProminent).disabled(flow.busy || FlowAddress.project(address) == nil).accessibilityIdentifier("studio.flow.check") }
            Button("Do it by hand") { UserDefaults.standard.set("hand", forKey: StudioPrefs.flowWayKey) }.disabled(flow.busy).accessibilityIdentifier("studio.flow.hand")
        }
        .task { await permissions.refresh() }
    }

    private var ready: Bool { !flow.busy && permissions.accessibilityTrusted && flow.found?.credits != nil && flow.found?.project != nil && FlowAddress.id(flow.found?.project ?? "") == FlowAddress.id(address) }

    private func row(_ title: String, _ done: Bool, _ open: @escaping () -> Void) -> some View {
        HStack { Text(title); Spacer(minLength: 8); if done { Text("Done").foregroundStyle(Brand.good) } else { Button("Allow", action: open).controlSize(.small); Button("Check again") { Task { await permissions.refresh() } }.controlSize(.small) } }
    }
}

/// Settings → Studio, only while Google Flow is the chosen website.
struct StudioFlowRows: View {
    let studio: StudioModel
    @AppStorage(StudioPrefs.flowWayKey) private var way = "auto"
    @AppStorage(StudioPrefs.flowQualityKey) private var quality = "1080"
    @AppStorage(StudioPrefs.flowAskKey) private var asks = true
    @AppStorage(StudioPrefs.accountsKey) private var stored = Data()
    @AppStorage(StudioPrefs.accountKey) private var chosen = ""

    var body: some View {
        let _ = (stored, chosen)
        let account = StudioPrefs.account
        Picker(selection: $way) { Text("Automatic").tag("auto"); Text("By hand").tag("hand") } label: {
            Text("Google Flow")
            Text("Automatic: Studio works in Flow in Safari itself, with real clicks. By hand: you paste, press create and download.")
        }
        .accessibilityIdentifier("studio.flow.way")
        .onChange(of: way) { if way == "hand" { StudioFlow.shared.stop() }; studio.settingsChanged() }
        if way != "hand" {
            Picker(selection: $quality) { Text("1080p").tag("1080"); Text("720p").tag("720") } label: {
                Text("Download quality")
                Text("1080p takes Flow a little longer.")
            }
            Toggle(isOn: $asks) {
                Text("Show me the picture first")
                Text("Off: the clips are made right after the picture, without asking, and use their credits.")
            }
            if account.flowMark != nil {
                LabeledContent {
                    Button("Choose again") { var a = StudioPrefs.account; a.flowMark = nil; a.flowProject = nil; StudioPrefs.save(a) }.controlSize(.small).disabled(StudioFlow.shared.busy)
                } label: {
                    Text("Flow account and project")
                    Text("Chosen. Studio stops when Flow is signed in to another one.")
                }
            }
        }
    }
}

/// What Flow needs from the owner, the same on the Studio page and in the note on the screen.
struct StudioFlowAsk: View {
    let flow: StudioFlow

    var body: some View {
        if let ask = flow.ask {
            VStack(alignment: .leading, spacing: 10) {
                Label("Studio needs you on Google Flow", systemImage: "hand.raised.fill").font(.headline).foregroundStyle(Brand.caution)
                Text(ask.text).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("studio.flow.ask")
                if ask.text == SystemFlowMouse.needsAccess { Button("Open Accessibility settings") { Permissions.openSettings(MacPermissionCatalog.accessibilityURL) }.controlSize(.small) }
                Text("Put it right, then press Continue. Nothing is started twice.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Continue") { flow.goOn() }.buttonStyle(.pillProminent).accessibilityIdentifier("studio.flow.goOn")
                    Button("Open Flow") { flow.openFlow() }.accessibilityIdentifier("studio.flow.open")
                    Button("Stop") { flow.stop() }.accessibilityIdentifier("studio.flow.askStop")
                }
            }
        }
    }
}

/// A small window above everything, in the top right corner, also while the app is in the back. It never takes the keyboard.
@MainActor enum StudioAskPanel {
    private static var panel: NSPanel?

    static func show(_ flow: StudioFlow) {
        guard NSApp != nil else { return }
        close()
        let view = NSHostingView(rootView: StudioFlowAsk(flow: flow).padding(18).frame(width: 380, alignment: .leading))
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: view.fittingSize), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "Studio"; p.contentView = view; p.isReleasedWhenClosed = false
        p.level = .floating; p.hidesOnDeactivate = false; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let area = NSScreen.main?.visibleFrame { p.setFrameTopLeftPoint(CGPoint(x: area.maxX - p.frame.width - 16, y: area.maxY - 16)) }
        p.orderFrontRegardless()
        panel = p
    }

    static func close() { panel?.close(); panel = nil }
}
