import AppKit
import HmunmawiCore
import SwiftUI

/// Saving the X unfollows routine's switch and settings from the screens below.
@MainActor
enum XUnfollowRoutine {
    static func find(_ id: String) -> MyRoutine? { MyRoutines.read().first { $0.id == id } }

    /// Saves the plan's settings (signed: they are part of what the routine does) and leaves its switch as it was.
    static func saveSettings(_ id: String, _ s: XUnfollowPlan.Settings) {
        var list = MyRoutines.read()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        let off = list[i].off
        list[i].params = XUnfollowPlan.params(s, keeping: list[i].params ?? [:])
        list[i] = Routines.shared.signed(list[i])
        list[i].off = off
        MyRoutines.write(list)
    }

    /// On or off isn't signed, so switching never approves anything. Switching on is only done by `XUnfollowStartSheet`.
    static func setOff(_ id: String, _ off: Bool) {
        var list = MyRoutines.read()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].off = off ? true : nil
        MyRoutines.write(list)
    }
}

// MARK: - Turning it on: always asks

/// What to unfollow and how fast, asked every time X unfollows is turned on. Nothing is read or unfollowed until you
/// press the buttons: read your Following list (Safari comes to the front for about a minute), try three profiles
/// without unfollowing, then Start.
struct XUnfollowStartSheet: View {
    let routineID: String
    var onClose: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    @State private var criteria: XUnfollowPlan.Criteria = .nonFollowbacks
    @State private var randomCount = String(XUnfollowPlan.defaultRandom)
    @State private var includeMutuals = false
    @State private var perDay = String(XUnfollow.defaultPerDay)
    @State private var window = XUnfollow.defaultWindow
    @State private var keep = ""
    @State private var protect = String(XUnfollowPlan.defaultProtectRecent)
    @State private var busy = false
    @State private var note: String?
    @State private var builtHere = false
    @State private var state = XUnfollow.State()
    @State private var loaded = false

    private var problems: [String] { XUnfollowPlan.problems(perDay: perDay, window: window, randomCount: randomCount, protectRecent: protect) }
    private var settings: XUnfollowPlan.Settings {
        var s = XUnfollowPlan.Settings()
        s.criteria = criteria
        s.randomCount = min(max(Int(randomCount) ?? XUnfollowPlan.defaultRandom, 1), XUnfollowPlan.maxRandom)
        s.includeMutuals = includeMutuals
        s.perDay = XUnfollow.perDay(perDay)
        s.window = XUnfollow.window(window) != nil ? window : XUnfollow.defaultWindow
        s.keep = XUnfollow.keepSet(keep)
        s.protectRecent = min(max(Int(protect) ?? 0, 0), XUnfollowPlan.maxProtectRecent)
        return s
    }
    private var status: XUnfollowPlan.Status { XUnfollowPlan.status(state, on: true, keep: settings.keep) }
    /// A plan that already has accounts left can simply continue; anything else needs a fresh list.
    private var canContinue: Bool { status == .running && !builtHere }
    private var ready: Bool { problems.isEmpty && state.snapshotAt != nil && state.tryOutAt != nil && (builtHere || canContinue) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Start X unfollows").font(.title2.bold())
            Text("Hmunmawi unfollows accounts for you through your own Safari login: one tab per account, checked first (right person, signed in as you, no \"Follows you\", not a big account). X can limit accounts that unfollow too many too fast, so it starts small and never opens X more than it has to. It switches itself off for the day on any sign of trouble.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            XRulesNote()
            Form {
                Picker("Unfollow", selection: $criteria) {
                    Text("Only people who don't follow me back").tag(XUnfollowPlan.Criteria.nonFollowbacks)
                    Text("A number of accounts, chosen at random").tag(XUnfollowPlan.Criteria.random)
                }.pickerStyle(.radioGroup)
                if criteria == .random {
                    TextField("How many accounts", text: $randomCount, prompt: Text("\(XUnfollowPlan.defaultRandom)")).input(.number, $randomCount)
                    Toggle("Also pick from people who follow me back", isOn: $includeMutuals)
                    Text("Off by default: people who follow you back are left out of the draw.").font(.footnote).foregroundStyle(.secondary)
                }
                TextField("Unfollows a day (1–\(XUnfollow.maxPerDay))", text: $perDay, prompt: Text("\(XUnfollow.defaultPerDay)")).input(.number, $perDay)
                TextField("Only between", text: $window, prompt: Text(XUnfollow.defaultWindow)).input(.text(20), $window)
                TextField("Always keep", text: $keep, prompt: Text("handles, comma separated")).input(.list, $keep)
                TextField("Protect my most recent follows", text: $protect, prompt: Text("\(XUnfollowPlan.defaultProtectRecent)")).input(.number, $protect)
                Text("The newest follows on your Following page are never touched: you followed them on purpose, lately.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .formStyle(.grouped).scrollContentBackground(.hidden)
            if !problems.isEmpty {
                ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Brand.caution) }
            }
            if state.snapshotAt != nil {
                Text(XUnfollower.shared.status(draftRoutine)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button(busy ? "Working…" : "1. Read my Following list") { read() }
                    .buttonStyle(.pill).disabled(busy || !problems.isEmpty)
                    .help("Safari comes to the front for about a minute while your Following page is scrolled.")
                Button("2. Try 3 (no unfollow)") { tryThree() }.buttonStyle(.pill).disabled(busy || state.snapshotAt == nil || !problems.isEmpty)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss(); onClose() }.buttonStyle(.pill)
                Button(canContinue ? "Continue" : "3. Start") { start() }.buttonStyle(.pillProminent).disabled(busy || !ready)
            }
        }
        .padding(22)
        .frame(minWidth: 640, idealWidth: 680)
        .onAppear { load() }
    }

    private var draftRoutine: MyRoutine {
        var r = XUnfollowRoutine.find(routineID) ?? MyRoutine(id: routineID, title: "X unfollows", who: "mac", at: "09:00", days: [], detail: "")
        r.params = XUnfollowPlan.params(settings, keeping: r.params ?? [:])
        return r
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let r = XUnfollowRoutine.find(routineID)
        let s = XUnfollowPlan.settings(r?.params)
        criteria = s.criteria; randomCount = String(s.randomCount); includeMutuals = s.includeMutuals
        perDay = String(s.perDay); window = s.window; keep = s.keep.sorted().joined(separator: ", "); protect = String(s.protectRecent)
        state = XUnfollower.load(routineID)
        if status == .complete { note = "Your last plan is complete. Choose what to unfollow next, then read your Following list again." }
    }

    private func read() {
        busy = true; note = nil
        XUnfollowRoutine.saveSettings(routineID, settings)
        Task {
            note = await XUnfollower.shared.rebuild(draftRoutine)
            state = XUnfollower.load(routineID)
            builtHere = state.snapshotAt != nil && !(note ?? "").hasPrefix("X didn't") && !(note ?? "").hasPrefix("Couldn't") && !(note ?? "").hasPrefix("Safari is busy")
            busy = false
        }
    }

    private func tryThree() {
        busy = true; note = nil
        XUnfollowRoutine.saveSettings(routineID, settings)
        Task {
            note = await XUnfollower.shared.tryOut(draftRoutine, count: 3)
            state = XUnfollower.load(routineID)
            busy = false
        }
    }

    private func start() {
        XUnfollowRoutine.saveSettings(routineID, settings)
        var s = XUnfollower.load(routineID)
        s.hold = nil
        s.days[Date.now.localDay]?.stopped = nil
        XUnfollower.save(s, routineID)
        XUnfollowRoutine.setOff(routineID, false)
        dismiss(); onClose()
    }
}

// MARK: - The list: what was done, what comes next

/// What X unfollows has done and will do: the status, the progress, and the lists (done, next up, skipped, keep), with
/// Pause/Resume, a new plan, and a way to bring in the progress of an earlier run.
struct XUnfollowsView: View {
    let routineID: String
    var onClose: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    private enum Tab: String, CaseIterable { case done = "Done", next = "Next up", skipped = "Skipped", keep = "Keep" }
    @State private var tab: Tab = .next
    @State private var state = XUnfollow.State()
    @State private var routine: MyRoutine?
    @State private var importPath = ""
    @State private var note: String?
    @State private var adding = ""
    @State private var starting = false

    private var settings: XUnfollowPlan.Settings { XUnfollowPlan.settings(routine?.params) }
    private var on: Bool { routine?.off != true }
    private var status: XUnfollowPlan.Status { XUnfollowPlan.status(state, on: on, keep: settings.keep) }
    private var progress: XUnfollowPlan.Progress { XUnfollowPlan.progress(state, keep: settings.keep) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("X unfollows").font(.title2.bold())
                Text(status.rawValue).font(.callout.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(chipColor.opacity(0.18), in: Capsule()).foregroundStyle(chipColor)
                    .accessibilityIdentifier("xunfollows.status")
                Spacer()
                Button("Close") { dismiss(); onClose() }.buttonStyle(.pill)
            }
            if state.snapshotAt != nil {
                ProgressView(value: progress.fraction).tint(chipColor)
                Text(headline).font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Nothing has run yet. Press Start to choose what to unfollow.").foregroundStyle(.secondary)
            }
            HStack {
                switch status {
                case .running, .held:
                    Button("Pause") { XUnfollowRoutine.setOff(routineID, true); reload() }.buttonStyle(.pill)
                    if status == .held { Button("Resume") { XUnfollower.shared.resume(current); reload() }.buttonStyle(.pill) }
                case .paused:
                    Button("Resume…") { starting = true }.buttonStyle(.pillProminent)
                case .complete, .notStarted:
                    Button(status == .complete ? "Start a new plan…" : "Start…") { starting = true }.buttonStyle(.pillProminent)
                }
                if status == .running || status == .paused || status == .held {
                    Button("Change what it unfollows…") { starting = true }.buttonStyle(.pill)
                }
            }
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            list.frame(minHeight: 220)
            Divider()
            HStack {
                PathField(label: "Bring in progress", prompt: "A file from an earlier run (its done and skipped accounts)", text: $importPath, folders: false)
                Button("Import") { importProgress() }.buttonStyle(.pill).disabled(importPath.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding(22)
        .frame(minWidth: 680, idealWidth: 720, minHeight: 560)
        .onAppear { reload() }
        .onChange(of: Routines.shared.isRunning(routineID)) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .sheet(isPresented: $starting) { XUnfollowStartSheet(routineID: routineID) { reload() } }
    }

    private var current: MyRoutine { routine ?? MyRoutine(id: routineID, title: "X unfollows", who: "mac", at: "09:00", days: [], detail: "") }

    private var chipColor: Color {
        switch status { case .running: Brand.good; case .complete: Brand.good; case .held: Brand.bad; case .paused: Brand.caution; case .notStarted: .secondary }
    }

    private var headline: String {
        var t = "\(progress.done) unfollowed · \(progress.skipped) skipped · \(progress.left) left"
        if status == .complete, let c = state.completedAt { t += " · finished \(c.formatted(date: .abbreviated, time: .omitted))" }
        if let d = state.days[Date.now.localDay] { t += " · today \(d.done) done" + (d.stopped.map { ", stopped: \($0)" } ?? "") }
        if let h = state.hold { t += " · held: \(h)" }
        let how = settings.criteria == .random ? "random, \(settings.randomCount) accounts" : "people who don't follow back"
        return t + "\n\(how) · up to \(settings.perDay) a day between \(settings.window)"
    }

    @ViewBuilder private var list: some View {
        switch tab {
        case .done:
            let rows = state.done.sorted { $0.at > $1.at }
            if rows.isEmpty { empty("Nobody unfollowed yet.") } else {
                List(rows.prefix(500), id: \.key) { r in
                    HStack { profile(r.handle); Text(r.note).foregroundStyle(.secondary).lineLimit(1); Spacer()
                        Text(r.at.formatted(date: .abbreviated, time: .shortened)).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
        case .next:
            let rows = XUnfollowPlan.nextUp(state, keep: settings.keep, count: 25)
            if rows.isEmpty { empty(status == .complete ? "The list is finished." : "Nothing queued. Start a plan to read your Following list.") } else {
                List(rows, id: \.key) { a in
                    HStack { profile(a.handle); Spacer()
                        Button("Keep") { keepAccount(a.handle) }.buttonStyle(.pill).help("Never unfollow @\(a.handle)") }
                }
            }
        case .skipped:
            let rows = state.skipped.sorted { $0.at > $1.at }
            if rows.isEmpty { empty("Nobody skipped.") } else {
                List(rows.prefix(500), id: \.key) { r in
                    HStack { profile(r.handle); Text(r.note).foregroundStyle(.secondary).lineLimit(2); Spacer()
                        Text(r.at.formatted(date: .abbreviated, time: .omitted)).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
        case .keep:
            VStack(alignment: .leading) {
                HStack {
                    TextField("Add a handle to keep", text: $adding).input(.identifier, $adding).onSubmit { keepAccount(adding); adding = "" }
                    Button("Add") { keepAccount(adding); adding = "" }.buttonStyle(.pill).disabled(XNative.validHandle(adding) == nil)
                }
                let keeps = settings.keep.sorted()
                if keeps.isEmpty { empty("Nobody on your Keep list yet.") } else {
                    List(keeps, id: \.self) { h in
                        HStack { profile(h); Spacer(); Button("Remove") { unkeep(h) }.buttonStyle(.pill) }
                    }
                }
            }
        }
    }

    private func profile(_ h: String) -> some View {
        Link("@\(h)", destination: URL(string: "https://x.com/\(h)") ?? URL(string: "https://x.com")!).fontWeight(.medium)
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
    }

    private func reload() {
        routine = XUnfollowRoutine.find(routineID)
        state = XUnfollower.load(routineID)
    }

    private func keepAccount(_ handle: String) {
        guard let h = XNative.validHandle(handle) else { return }
        var s = settings; s.keep.insert(h.lowercased())
        XUnfollowRoutine.saveSettings(routineID, s); reload()
    }

    private func unkeep(_ handle: String) {
        var s = settings; s.keep.remove(handle.lowercased())
        XUnfollowRoutine.saveSettings(routineID, s); reload()
    }

    private func importProgress() {
        let path = (importPath.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        guard let d = FileManager.default.contents(atPath: path), d.count < 20_000_000,
              let any = try? JSONSerialization.jsonObject(with: d) else { note = "That file couldn't be read as JSON."; return }
        var s = XUnfollower.load(routineID)
        let r = XUnfollowPlan.importProgress(any, into: &s)
        XUnfollower.save(s, routineID)
        reload()
        note = r.done + r.skipped == 0 ? "Nothing new in that file (everyone in it is already here, or it has no done or skipped accounts)."
            : "Brought in \(r.done) unfollowed and \(r.skipped) skipped accounts. They won't be offered again."
    }
}
