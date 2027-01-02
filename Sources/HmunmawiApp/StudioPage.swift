import HmunmawiCore
import HmunmawiStudio
import SwiftUI
import UniformTypeIdentifiers

/// Studio: an idea becomes a short vertical video in three steps, with one main button at a time. The page only shows what
/// StudioModel holds; while another page is in front it has no player, no work and no timers.
struct StudioPage: View {
    let model: AppModel
    var isActiveTab = true
    @State private var studio = StudioModel.shared

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StudioPath(studio: studio, step: step).id("top")
                if let m = studio.message {
                    Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution).font(.callout)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("studio.message")
                }
                KitCard { hero.frame(minHeight: 430) }
                StudioHow(studio: studio)
                if !studio.rows.isEmpty || studio.money.auto != nil || !studio.elsewhere.isEmpty || !studio.emptyDays.isEmpty {
                    HStack(alignment: .top, spacing: 16) { StudioComing(studio: studio); StudioResults(studio: studio) }
                }
            }
            .readableWidth()
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        // Another Short starts at its top, not where the list was clicked.
        .onChange(of: studio.short?.id) { scroll.scrollTo("top", anchor: .top) }
        }
        .onChange(of: isActiveTab, initial: true) { _, on in studio.pageShown = on; if !on { StudioThumbs.shared.clear() } }
        .onDisappear { studio.pageShown = false }
        // Open since the app's start, or for hours: asked again. The engine keeps its own pause of an hour.
        .task(id: isActiveTab) {
            var wait = 20
            while isActiveTab, (try? await Task.sleep(for: .seconds(wait))) != nil { await studio.readChannel(); wait = 600 }
        }
    }

    private var step: Int {
        switch studio.short?.state {
        case nil, .idea: 0
        case .picture, .clips, .finishing: 1
        case .problem, .stopped: studio.short?.checks == nil ? 1 : 2
        default: 2
        }
    }

    @ViewBuilder private var hero: some View {
        if let s = studio.short {
            switch s.state {
            case .idea: StudioIdea(model: model, studio: studio, short: s).id(s.id)
            case .picture, .clips: StudioMake(studio: studio, short: s).id(s.id + s.state.rawValue)
            case .finishing: StudioWork(studio: studio, short: s, title: "Making your Short",
                                        text: "Checking the words, then adding captions and your app screen. You can close this page. Your Mac tells you when it's ready.")
            case .ready: StudioWatch(studio: studio, short: s, isActive: isActiveTab).id(s.id)
            case .approved, .uploading: StudioWork(studio: studio, short: s, title: "Uploading to YouTube", text: "It stays private until its time. Keep Hmunmawi open until this is done.")
            case .scheduled, .public, .saved, .stopped: StudioDone(studio: studio, short: s, isActive: isActiveTab).id(s.id)
            case .problem: StudioProblem(studio: studio, short: s)
            }
        } else if studio.setupOpen {
            StudioSetup(studio: studio)
        } else {
            StudioIdea(model: model, studio: studio, short: nil)
        }
    }
}

private struct StudioPath: View {
    let studio: StudioModel, step: Int
    var body: some View {
        HStack(spacing: 10) {
            if !studio.trail.isEmpty {
                Button("Back", systemImage: "chevron.left") { Task { await studio.back() } }
                    .buttonStyle(.pill).keyboardShortcut("[", modifiers: .command).help("The Short you were looking at before (⌘[)")
                    .accessibilityIdentifier("studio.back")
            }
            ForEach(Array(["Idea", "Make", "Watch"].enumerated()), id: \.offset) { i, name in
                if i > 0 { Rectangle().fill(.tertiary).frame(width: 34, height: 1) }
                Text(name).font(.callout.weight(i == step ? .semibold : .regular))
                    .foregroundStyle(i == step ? AnyShapeStyle(.primary) : i < step ? AnyShapeStyle(Brand.good) : AnyShapeStyle(.secondary))
                    .accessibilityLabel("Step \(i + 1), \(name)\(i == step ? ", now" : i < step ? ", done" : "")")
            }
            Spacer()
            StudioSettingsButton(title: "Studio settings")
        }
    }
}

struct StudioSettingsButton: View {
    let title: String
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button(title) { UserDefaults.standard.set("studio", forKey: "HMSettingsTab"); openWindow(id: "settings") }.controlSize(.small)
    }
}

/// Text on the left, the upright picture on the right.
private struct StudioSplit<Left: View, Right: View>: View {
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right
    var body: some View {
        HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) { left }.frame(maxWidth: .infinity, alignment: .leading)
            right
        }
    }
}

struct StudioTitle: View {
    let text: String
    var sub: String?
    var body: some View {
        Text(text).font(.largeTitle.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        if let sub { Text(sub).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 560, alignment: .leading) }
    }
}

private struct StudioEmpty: View {
    let text: String
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(20)
            .frame(width: 236, height: 236 * 16 / 9)
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.tertiary, style: .init(lineWidth: 1, dash: [5, 4])))
    }
}

private struct StudioRow<V: View>: View {
    let title: String
    var sub: String?
    /// A picture as the value lines up by its middle, not by a text baseline.
    var align = VerticalAlignment.firstTextBaseline
    @ViewBuilder var value: V
    var body: some View {
        HStack(alignment: align, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) { Text(title); if let sub { Text(sub).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
            Spacer(minLength: 8)
            value
        }
        .padding(.vertical, 6)
        Divider()
    }
}

struct StudioStop: View {
    let studio: StudioModel, id: String
    var body: some View {
        Button("Stop") { Task { await studio.act { _ = try await $0.stop(id, byOwner: true) } } }.accessibilityIdentifier("studio.stop")
    }
}

struct StudioRemove: View {
    let studio: StudioModel, id: String
    var body: some View {
        Button("Remove from list") { Task { await studio.removeFromList(id) } }
            .help("Takes it off this list. The video files stay in its folder.")
            .accessibilityIdentifier("studio.remove")
    }
}

// MARK: First time

private struct StudioSetup: View {
    let studio: StudioModel
    @State private var asking = false
    @State private var youTube = false
    var body: some View {
        StudioSplit {
            StudioTitle(text: "Three things, then you can make your first Short")
            StudioRow(title: "Your presenter", sub: "One picture you have the rights to use") {
                if studio.hasPresenter { done } else { Button("Choose picture") { asking = true }.disabled(studio.busy != nil) }
            }
            StudioRow(title: "How videos are made", sub: StudioPrefs.withKey ? "With your own key. Add it and confirm your monthly limit in Studio settings" : "On a video website you already use, with your own account there, or with your own key") {
                if StudioPrefs.withKey ? studio.keyReady : StudioPrefs.siteChosen { done } else {
                    HStack { if !StudioPrefs.withKey { StudioSitePicker(studio: studio) }; StudioSettingsButton(title: StudioPrefs.withKey ? "Open settings" : "Use my key") }
                }
            }
            StudioRow(title: "Your YouTube channel", sub: "You can skip this and just save the videos") {
                if StudioPrefs.youTubeAnswered { done } else {
                    HStack { Button("Skip") { studio.withoutYouTube() }; Button("Connect") { youTube = true } }
                }
            }
            if let b = studio.busy { HStack { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) } }
        } right: {
            if studio.hasPresenter { StudioPicture(url: StudioPrefs.presenter, label: "Your presenter", turn: studio.presenterTurn) } else { StudioEmpty(text: "Your first Short will appear here") }
        }
        .confirmationDialog("Do you have the rights to use this picture?", isPresented: $asking) {
            Button("I have the rights to use this") { UserDefaults.standard.set(true, forKey: "HMStudioRights"); Task { await studio.choosePresenter() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Use a picture of yourself, of someone who agreed, or one you made.") }
        .sheet(isPresented: $youTube) { StudioYouTubeSheet(studio: studio) }
    }
    private var done: some View { Text("Done").foregroundStyle(Brand.good) }
}

struct StudioSitePicker: View {
    let studio: StudioModel
    @State private var site = StudioPrefs.siteChosen ? StudioPrefs.site : ""
    var body: some View {
        Picker("Video service", selection: $site) {
            if site.isEmpty { Text("Choose").tag("") }
            ForEach(studio.sites?.sites ?? []) { Text($0.name).tag($0.id) }
        }
        .labelsHidden().fixedSize()
        .onChange(of: site) { _, v in if !v.isEmpty { UserDefaults.standard.set(v, forKey: "HMStudioSite"); UserDefaults.standard.set("site", forKey: "HMStudioWay"); studio.settingsChanged() } }
    }
}

/// Made for kids, posting days and time.
struct StudioPosting: View {
    let studio: StudioModel
    @State private var kids = StudioPrefs.kids.map { $0 ? 1 : 0 } ?? -1
    @State private var days = StudioPrefs.days
    @State private var time = Calendar.current.date(bySettingHour: StudioPrefs.minute / 60, minute: StudioPrefs.minute % 60, second: 0, of: .now) ?? .now

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Are your videos made for kids?") {
                Picker("Made for kids", selection: $kids) { Text("No").tag(0); Text("Yes").tag(1); if kids < 0 { Text("Choose").tag(-1) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            LabeledContent("Shorts go public on") {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(Calendar.current.shortWeekdaySymbols[d - 1], isOn: Binding(get: { days.contains(d) }, set: { if $0 { days.insert(d) } else { days.remove(d) } }))
                            .toggleStyle(.pill)
                    }
                }
            }
            LabeledContent("At") { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden() }
        }
        .onChange(of: kids) { _, v in UserDefaults.standard.set(v == 1, forKey: "HMStudioKids"); studio.settingsChanged() }
        .onChange(of: days) { _, v in UserDefaults.standard.set(v.sorted(), forKey: "HMStudioDays"); studio.settingsChanged() }
        .onChange(of: time) { _, v in
            let c = Calendar.current.dateComponents([.hour, .minute], from: v)
            UserDefaults.standard.set((c.hour ?? 19) * 60 + (c.minute ?? 0), forKey: "HMStudioMinute"); studio.settingsChanged()
        }
    }
}

// MARK: 1. Idea

private struct StudioIdea: View {
    let model: AppModel
    let studio: StudioModel
    let short: Short?
    @State private var app = ""
    @State private var topic = ""
    @State private var look = ""
    @State private var lines: [String] = []
    @State private var typing = false
    @State private var own = false
    @State private var ownPrompt = ""
    @State private var turn = 0
    @State private var kind = ShortKind.talk
    /// The scene filled in here; typed text differs from it and is never replaced.
    @State private var scene = ""
    @State private var facts = ""
    @State private var filming = false
    // The credits line follows the chosen account and its numbers.
    @AppStorage(StudioPrefs.accountsKey) private var storedAccounts = Data()
    @AppStorage(StudioPrefs.accountKey) private var chosenAccount = ""

    var body: some View {
        StudioSplit {
            StudioTitle(text: "What is this Short about?")
            LabeledContent("App") {
                let apps = StudioModel.apps(model)
                if apps.isEmpty { TextField("App name", text: $app).textFieldStyle(.roundedBorder).input(.name, $app) } else {
                    Picker("App", selection: $app) {
                        if !apps.contains(app) { Text(app.isEmpty ? "Choose" : app).tag(app) }
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().fixedSize()
                }
            }
            field("Topic", $topic)
            if !typing {
                Picker("Kind", selection: $kind) {
                    ForEach(ShortKind.allCases.filter { $0 != .news || kind == .news || StudioModel.news(app) }) { Text($0.name).tag($0) }
                }.fixedSize().accessibilityIdentifier("studio.kind")
            }
            field("Place and outfit", $look, most: 300, prompt: !StudioPrefs.usualLook.isEmpty ? "Leave empty to follow your usual one" : typing ? "" : "Leave empty and one is suggested")
            if StudioPrefs.mood(app) != nil {
                Button("Shuffle", systemImage: "shuffle") { scene = studio.scene(app, not: look) ?? ""; look = scene }
                    .controlSize(.small).help("Another place, outfit and pose for this app").accessibilityIdentifier("studio.shuffle")
            }
            if own {
                Text("Your video prompt. It is sent to the video website exactly as written; add your presenter's picture there.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $ownPrompt).font(.body).frame(minHeight: 120, maxHeight: 220).scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.35))).accessibilityLabel("Your video prompt").accessibilityIdentifier("studio.ownPrompt")
                if ownPrompt.count > StudioScript.promptMax { Text("The prompt can be \(StudioScript.promptMax) characters at most. This one has \(ownPrompt.count).").font(.callout).foregroundStyle(Brand.caution) }
            }
            if typing {
                Text(own ? "The words said in each clip, as in your prompt. Captions and the check use them." : "What the presenter says, one sentence for each clip of 8 seconds").foregroundStyle(.secondary)
                if !own, let o = short?.openings, o.count > 1, !lines.isEmpty {
                    Picker("First line", selection: $lines[0]) {
                        ForEach(o, id: \.self) { Text($0).tag($0) }
                        if !o.contains(lines[0]) { Text("Your own").tag(lines[0]) }
                    }.pickerStyle(.radioGroup).accessibilityIdentifier("studio.opening")
                }
                ForEach(lines.indices, id: \.self) { i in
                    TextField("Clip \(i + 1)", text: $lines[i], axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3).input(.text(400), $lines[i])
                }
                ForEach(studio.hints(lines, app: app, topic: topic, besides: short?.id, facts: facts) + (short?.warnings ?? []), id: \.self) {
                    Label($0, systemImage: "lightbulb").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if typing, let short, short.kind == ShortKind.demo.rawValue {
                HStack(spacing: 10) {
                    if let p = short.screen?.picture { StudioPicture(url: studio.folder?.appending(path: p), label: "Your app", width: 40) }
                    Button(short.screen == nil ? "Choose app recording" : "Choose another recording") { Task { _ = await StudioScreen.choose(studio, short) } }.disabled(studio.busy != nil).accessibilityIdentifier("studio.recording")
                    Text(short.screen?.video != nil ? "It fills the picture while lines 2 and 3 are said." : "Record your app on the iPhone for about 15 seconds. You can also add it before you publish.").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(typing ? "Make this Short" : "Write the words") { Task { await make() } }.buttonStyle(.pillProminent)
                    .disabled(studio.busy != nil || topic.isEmpty || app.isEmpty || (typing && ((look.isEmpty && StudioPrefs.usualLook.isEmpty && StudioPrefs.mood(app) == nil) || lines.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }))
                              || (own && (StudioScript.cleanPrompt(ownPrompt) == nil || ownPrompt.count > StudioScript.promptMax)))
                    .accessibilityIdentifier("studio.make")
                Button("Another idea") { turn += 1; suggest() }.disabled(studio.busy != nil)
                if !own { Button(typing ? "Let it write the words" : "Write the words myself") { typing.toggle(); openLines() } }
                // With the owner's key the app builds the request itself.
                if !StudioPrefs.withKey { Button(own ? "Use the standard prompt" : "Use my own prompt") { own.toggle(); typing = own; openLines() }.accessibilityIdentifier("studio.own") }
                if let short { StudioStop(studio: studio, id: short.id) } else if !typing {
                    Button("Use my own video") { filming = true }.accessibilityIdentifier("studio.ownVideo")
                }
            }
            .sheet(isPresented: $filming) { StudioOwnSheet(studio: studio, apps: StudioModel.apps(model), app: app) }
            if let b = studio.busy { HStack { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) } } else if let c = credits { Text(c).foregroundStyle(.secondary) }
            StudioAccountBar(studio: studio)
        } right: {
            StudioPicture(url: StudioPrefs.presenter, label: "Your presenter", turn: studio.presenterTurn)
        }
        .onAppear { if topic.isEmpty { fill() } }
        // Just written: they are shown to be read first. This view may have been made before the words came.
        .onChange(of: short?.lines.map(\.text)) { _, now in if !typing, now?.isEmpty == false { fill() } }
        .onChange(of: app, initial: true) { old, now in
            facts = StudioModel.facts(now)
            guard old != now else { return }
            if kind == .news, !StudioModel.news(now) { kind = .talk }
            if short == nil || look == scene { dress() }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, most: Int = 200, prompt: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            TextField(title, text: text, prompt: Text(prompt), axis: most > 200 ? .vertical : .horizontal).lineLimit(1...4).textFieldStyle(.roundedBorder).controlSize(.large).input(.text(most), text).accessibilityLabel(title)
        }
    }

    private var credits: String? {
        _ = (storedAccounts, chosenAccount)
        if StudioPrefs.withKey {
            return StudioPrefs.service.map { "Costs up to \(StudioMoney.whole($0).dollars) in two steps, each with its price. \(studio.money.left.dollars) of your limit is left this month." }
        }
        guard let n = studio.sites?.credits(site: StudioPrefs.site) else { return nil }
        return StudioPrefs.creditsLine(perShort: n, left: StudioPrefs.credits?.left, reset: StudioPrefs.creditsReset)
    }

    private func fill() {
        if let s = short {
            kind = s.kind.flatMap(ShortKind.init) ?? .talk
            app = s.app; topic = s.topic; look = s.look; lines = s.lines.map(\.text); typing = !lines.isEmpty || (s.ownPrompt != nil && !StudioPrefs.withKey)
            while typing, lines.count < Short.clipCount { lines.append("") }
            own = s.ownPrompt != nil && !StudioPrefs.withKey; ownPrompt = s.ownPrompt ?? ""
        } else { suggest() }
    }

    private func suggest() {
        let all = studio.ideas(model)
        if all.isEmpty { if app.isEmpty { app = StudioModel.apps(model).first ?? "" }; if !app.isEmpty { topic = "What \(app) does in 30 seconds" } } else {
            let i = all[turn % all.count]; app = i.app; topic = i.text
        }
        lines = []; typing = false; own = false
        kind = studio.kind(app: app, topic: topic)
        dress()
    }

    /// Fills in a scene for the app, unless the owner typed one.
    private func dress() {
        guard look.isEmpty || look == scene else { return }
        scene = studio.scene(app, not: look) ?? ""; look = scene
    }

    private func openLines() { if typing, lines.isEmpty { lines = Array(repeating: "", count: Short.clipCount) } }

    private func make() async {
        _ = await studio.make(app: app, topic: topic, look: look, lines: typing ? lines : nil, ownPrompt: own ? ownPrompt : nil, kind: typing ? nil : kind)
        // No AI to write them: the fields for your own words open.
        if let s = studio.short, s.state == .idea, s.lines.isEmpty, !typing { typing = true; lines = Array(repeating: "", count: Short.clipCount) }
    }
}

// MARK: 2. Make

private struct StudioMake: View {
    let studio: StudioModel
    let short: Short
    @State private var words = false
    @State private var texts = false
    @State private var over = false
    @AppStorage(StudioPrefs.flowWayKey) private var flowWay = "auto"

    /// With the owner's key; clips that are all there already are used the same way as from a website.
    private var paid: Bool { short.isMaking || (StudioPrefs.withKey && !(short.state == .clips && short.clipsMissing.isEmpty)) }
    private var picture: URL? { short.picture.flatMap { studio.folder?.appending(path: $0) } }
    private var add: URL? { StudioCommands.addPicture(short, studio.folder) }

    var body: some View {
        StudioSplit {
            if paid { StudioPaidStep(studio: studio, short: short) { words = true } } else if short.state == .picture, let p = short.picture { look(p) } else if short.state == .clips, short.clipsMissing.isEmpty { got } else if StudioPrefs.flowItself, flowWay != "hand" { StudioFlowStep(studio: studio, short: short) { words = true }; if short.state == .clips, short.clipsArrived > 0 { clips } } else { press }
            if !short.warnings.isEmpty { Label(short.warnings.joined(separator: " "), systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
            if !short.refused.isEmpty { Text(short.refused.joined(separator: "\n")).font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
            if let b = studio.busy { HStack { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) } }
        } right: {
            if let picture, short.state == .clips && (short.clipsArrived > 0 || over == false) || short.picture != nil && short.state == .picture {
                StudioPicture(url: picture, label: short.state == .picture ? "The new picture" : "The picture you chose")
            } else { StudioEmpty(text: paid ? "Your \(short.state == .picture ? "picture" : "video") will appear here" : "Drop the \(short.state == .picture ? "picture" : "clips") here\nif it doesn't appear by itself") }
        }
        .contentShape(.rect)
        .dropDestination(for: URL.self) { files, _ in
            let files = files.filter(\.isFileURL)
            guard !files.isEmpty, studio.busy == nil else { return false }
            Task { await studio.add(files) }; return true
        } isTargeted: { over = $0 }
        .overlay { if over { RoundedRectangle(cornerRadius: 18).strokeBorder(Brand.data, lineWidth: 2).allowsHitTesting(false) } }
        .sheet(isPresented: $words) { StudioWords(studio: studio, short: short) }
        .sheet(isPresented: $texts) { StudioTexts(studio: studio, short: short) }
    }

    @ViewBuilder private var press: some View {
        let isPicture = short.state == .picture, one = short.redo != nil || studio.site?.allClipsFirst != true || short.clipsArrived > 0
        StudioTitle(text: isPicture ? "Make the picture" : short.redo.map { "Make clip \($0 + 1) again" } ?? "Now the video",
                    sub: "The text is copied when you open your video website. Add \(isPicture ? "your presenter's picture" : "the picture you chose") there, paste the text and press its create button. If it asks before using credits, allow it. \(one && !isPicture && short.redo == nil ? "Do this once for each missing clip. " : "")The \(isPicture ? "picture" : "clips") will appear here once downloaded.")
        if !isPicture, !one, let help = studio.site?.agentHelp { Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        if !isPicture, short.redo == nil { Text("\(short.clipsArrived) of \(short.lines.count) clips have arrived").font(.headline) }
        HStack {
            if studio.siteAddress != nil { Button("Open website") { Task { await studio.openSite() } }.buttonStyle(.pillProminent).disabled(studio.busy != nil).accessibilityIdentifier("studio.open") }
            else { StudioSettingsButton(title: "Add the website's address") }
            Button("Choose files") { choose() }.disabled(studio.busy != nil)
            if !isPicture { Button("Copy one text per clip") { texts = true } } else { Button("Copy the text again") { if let t = studio.text(short) { StudioModel.copy(t) } } }
        }
        if let add {
            HStack(spacing: 12) {
                StudioPicture(url: add, label: "The picture to add there", width: 54, turn: studio.presenterTurn)
                    .onDrag { NSItemProvider(contentsOf: add) ?? NSItemProvider() }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Drag this picture to the website").font(.callout)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([add]) }.controlSize(.small)
                }
            }
        }
        StudioAccountBar(studio: studio)
        if short.clipsArrived > 0 { clips }
        HStack { if isPicture { Button("Show the words") { words = true } }; StudioKeepOld(studio: studio, short: short); StudioStop(studio: studio, id: short.id) }
    }

    @ViewBuilder private func look(_ p: String) -> some View {
        StudioTitle(text: "Does your presenter look right?", sub: "Check the face, hands, outfit and place.\(StudioPrefs.flowItself && StudioPrefs.flowAgreed ? studio.site?.creditsPerClip.map { " With your yes Studio makes the clips on Google Flow, for about \($0 * short.lines.count) credits." } ?? "" : "")")
        HStack {
            Button("Yes, make the video") { Task { if await studio.act(nil, { _ = try await $0.usePicture(short.id, p) }) { StudioFlow.shared.start(short.id) } } }.buttonStyle(.pillProminent).accessibilityIdentifier("studio.usePicture")
            Button("Try another") { Task { await studio.act { _ = try await $0.byOwner(short.id) { try $0.anotherPicture(short.id) } } } }
            Button("Show the words") { words = true }
            StudioStop(studio: studio, id: short.id)
        }.disabled(studio.busy != nil)
    }

    @ViewBuilder private var got: some View {
        StudioTitle(text: "Use these clips?", sub: "Is it your presenter, and the right place and outfit? The order has to fit the words.")
        clips
        HStack {
            Button("Use these clips") { let seen = short.clips.compactMap { $0?.picture }; Task { await studio.act { _ = try await $0.useClips(short.id, seen) } } }
                .buttonStyle(.pillProminent).accessibilityIdentifier("studio.useClips")
            StudioStop(studio: studio, id: short.id)
        }.disabled(studio.busy != nil)
    }

    private var clips: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(short.clips.indices, id: \.self) { i in
                if let c = short.clips[i] {
                    VStack(alignment: .leading, spacing: 6) {
                        StudioPicture(url: studio.folder?.appending(path: c.picture), label: "Clip \(i + 1)", width: 104)
                        Text("\(i + 1). \(short.lines.indices.contains(i) ? short.lines[i].text : "")").font(.caption).lineLimit(3).frame(width: 104, alignment: .leading)
                        HStack(spacing: 4) {
                            Button("Remove") { Task { await studio.act { _ = try await $0.byOwner(short.id) { try $0.removeClip(short.id, i) } } } }
                            if i > 0, short.clips[i - 1] != nil {
                                Button { Task { await studio.act { _ = try await $0.swapClips(short.id, i - 1, i) } } } label: { Image(systemName: "arrow.left") }
                                    .help("Swap with clip \(i)").accessibilityLabel("Swap clip \(i + 1) with clip \(i)")
                            }
                        }.controlSize(.small).disabled(studio.busy != nil)
                    }
                }
            }
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = short.state == .clips; p.canChooseDirectories = false
        p.allowedContentTypes = short.state == .picture ? [.png, .jpeg, .heic] : [.mpeg4Movie, .quickTimeMovie]
        if p.runModal() == .OK { let files = p.urls; Task { await studio.add(files) } }
    }
}

/// The words, to read or change before the picture is made.
private struct StudioWords: View {
    let studio: StudioModel, short: Short
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What the presenter says").font(.title2.weight(.semibold))
            if short.ownPrompt != nil { Text("You use your own prompt. Changing these words changes the captions, not your prompt: keep the two the same.").font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
            ForEach(lines.indices, id: \.self) { i in
                TextField("Clip \(i + 1)", text: $lines[i], axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3).input(.text(400), $lines[i])
            }
            if let w = StudioRules.healthWarning(lines) { Label(w, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
            if let m = studio.message { Text(m).font(.callout).foregroundStyle(Brand.caution) }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { if await studio.act(nil, { e in guard let s = StudioScript(title: "", lines: lines) else { throw StudioError("Every one of the \(Short.clipCount) clips needs words.") }; _ = try await e.byOwner(short.id) { try $0.setScript(short.id, s) } }) { dismiss() } } }
                    .buttonStyle(.pillProminent).disabled(lines == short.lines.map(\.text) || lines.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            }
        }
        .padding(22).frame(width: 560).buttonStyle(.pill)
        .onAppear { lines = short.lines.map(\.text); while lines.count < Short.clipCount { lines.append("") } }
    }
}

/// One text per clip, each with its own Copy: always works, whatever the website makes of one message.
private struct StudioTexts: View {
    let studio: StudioModel, short: Short
    @Environment(\.dismiss) private var dismiss
    @State private var copied: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One text per clip").font(.title2.weight(.semibold))
            Text("Paste one, add the picture, press create. Then do the next one.").foregroundStyle(.secondary)
            ForEach(short.clipsMissing, id: \.self) { n in
                HStack {
                    Text("Clip \(n + 1): \(short.lines.indices.contains(n) ? short.lines[n].text : "")").lineLimit(2)
                    Spacer()
                    Button(copied == n ? "Copied" : "Copy") { if let t = studio.text(short, clip: n) { StudioModel.copy(t); copied = n } }
                }
            }
            HStack {
                Spacer()
                if studio.siteAddress != nil { Button("Open website") { Task { await studio.openSite(copying: false) } } }
                Button("Done") { dismiss() }.buttonStyle(.pillProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 560).buttonStyle(.pill)
    }
}

private struct StudioWork: View {
    let studio: StudioModel, short: Short
    let title: String, text: String
    var body: some View {
        StudioSplit {
            StudioTitle(text: title, sub: text)
            ProgressView(value: studio.progress[short.id] ?? 0).frame(maxWidth: 440).accessibilityLabel(title)
            if let w = studio.waiting {
                Text(w).foregroundStyle(.secondary)
                Button("Finish now") { Task { await studio.act { try await $0.finishNow(short.id) } } }
            }
            StudioStop(studio: studio, id: short.id)
        } right: { StudioPicture(url: short.picture.flatMap { studio.folder?.appending(path: $0) }, label: "The picture you chose") }
    }
}

// MARK: 3. Watch

private struct StudioWatch: View {
    enum Change { case none, pick, screen, clip }
    let studio: StudioModel
    let short: Short
    let isActive: Bool
    @State private var change = Change.none
    @State private var texts = false
    @State private var words = false

    /// With a fixed version on screen, exactly its values are shown, and its button sends exactly those.
    private var shown: ShownShort? { studio.shown }

    private var newClip: String {
        if StudioPrefs.withKey, let s = StudioPrefs.service { return "A new clip costs up to \(StudioPrices.of(s).clip.dollars); you see the price again before it is made." }
        return studio.site?.creditsPerClip.map { "A new clip costs about \($0) credits." } ?? "A new clip is made on the video website."
    }

    var body: some View {
        StudioSplit {
            switch change {
            case .none: watch
            case .pick:
                StudioTitle(text: "What should change?", sub: short.own == true ? "Everything here is free." : "Title, text, time and app screen are free. \(newClip)")
                HStack { Button("Title, text or time") { texts = true }; Button("App screen") { change = .screen }
                    if short.own == true { Button("Captions") { words = true }; Button(short.aiMade == false ? "Mark as AI-made" : "Not made with AI") { Task { if await studio.act(nil, { _ = try await $0.setAIMade(short.id, short.aiMade == false) }) { change = .none } } } } else { Button("One clip") { change = .clip }
                    Button("The idea") { Task { await studio.act { _ = try await $0.backToIdea(short.id) } } } } }
                Button("Keep it as it is") { change = .none }.buttonStyle(.pillProminent)
            case .screen: StudioScreen(studio: studio, short: short) { change = .none }
            case .clip:
                StudioTitle(text: "Which clip should be made again?")
                HStack(alignment: .top, spacing: 12) {
                    ForEach(short.clips.indices, id: \.self) { i in
                        Button { Task { await studio.act { _ = try await $0.byOwner(short.id) { try $0.redoClip(short.id, i) } } } } label: {
                            VStack { StudioPicture(url: short.clips[i].flatMap { studio.folder?.appending(path: $0.picture) }, label: "Clip \(i + 1)", width: 104); Text("Clip \(i + 1)").font(.callout) }
                        }.buttonStyle(.plain).accessibilityLabel("Make clip \(i + 1) again")
                    }
                }
                Button("Back") { change = .pick }
            }
        } right: {
            if let folder = studio.folder, let files = studio.files, isActive {
                StudioPlayer(url: folder.appending(path: StudioFolder.videoName))
                    .id(files.video).frame(width: 236, height: 236 * 16 / 9).clipShape(.rect(cornerRadius: 18)).accessibilityLabel("The finished Short")
            } else { StudioEmpty(text: "") }
        }
        .sheet(isPresented: $texts) { StudioTextEdit(studio: studio, short: short) { change = .none } }
        .sheet(isPresented: $words) { StudioWordsEdit(studio: studio, short: short) { change = .none } }
    }

    @ViewBuilder private var watch: some View {
        let a = shown?.approval
        if let app = short.app as String?, !app.isEmpty { HStack(spacing: 9) { AppIcon(app: app, size: 28); Text(app) } }
        StudioTitle(text: "Ready. Watch it to the end.")
        checks
        VStack(spacing: 0) {
            StudioRow(title: "Title") { value(a?.title ?? short.title) }
            StudioFullText(title: "Description", text: a?.about ?? short.about)
            if let a {
                StudioRow(title: "Goes public") { value(Self.day(a.publicAt)) }
                StudioRow(title: "On") { value("\(a.channelTitle), \(a.aiMark ? "marked as AI-made" : "not marked as AI-made"), \(a.madeForKids ? "made for kids" : "not made for kids")") }
                StudioRow(title: "Cover", align: .center) { StudioPicture(url: shown?.cover, label: "The cover", width: 40, version: studio.files?.cover ?? "") }
            } else if !StudioPrefs.youTube { StudioRow(title: "YouTube") { value("Not connected, so it is saved on this Mac") } }
        }
        if studio.looking, a == nil { HStack { ProgressView().controlSize(.small); Text("Asking YouTube…").foregroundStyle(.secondary) } }
        if let p = studio.publishProblem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
        if let shown, shown.changed {
            Label(StudioEngine.changedText, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution)
            Button("I looked at it again") { Task { await studio.lookedAgain(shown) } }.accessibilityIdentifier("studio.looked")
        }
        HStack {
            if StudioPrefs.youTube {
                Button("Yes, schedule it") { if let shown { Task { await studio.yes(shown) } } }.buttonStyle(.pillProminent).disabled(!studio.mayApprove).accessibilityIdentifier("studio.yes")
                Button("Change something") { change = .pick }
                Button("Only save it") { save() }.buttonStyle(.link)
            } else {
                Button("Save it") { save() }.buttonStyle(.pillProminent).accessibilityIdentifier("studio.save")
                Button("Change something") { change = .pick }
            }
            StudioStop(studio: studio, id: short.id)
        }
    }

    @ViewBuilder private var checks: some View {
        let words = short.checks?.words ?? []
        if short.own == true {
            Label(short.lines.first?.text.isEmpty == false ? "The captions come from what was heard. Read them as you watch; “Change something” corrects them." : short.noCaptions == true ? "You chose no captions." : "No words were heard, so there are no captions. If you speak in it, check the spoken language in Studio settings.", systemImage: "captions.bubble")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if !words.isEmpty, words.allSatisfy({ $0 == .matches }) {
            Label("Words, captions and sound checked. The first picture is the cover.", systemImage: "checkmark").foregroundStyle(Brand.good).font(.callout)
        } else {
            ForEach(words.indices, id: \.self) { i in
                if words[i] == .differs { Label("Clip \(i + 1) sounds different: “\(short.checks?.heard[safeAt: i] ?? "")”", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution).font(.callout).fixedSize(horizontal: false, vertical: true) }
            }
            if words.isEmpty || words.contains(.notChecked) { Text("The words were not checked: this Mac can't recognise this language yet. Listen closely.").foregroundStyle(.secondary).font(.callout) }
        }
        if short.icon == nil { Text("No end card: there is no saved icon for this app yet.").foregroundStyle(.secondary).font(.callout) }
        if let n = short.note { Text(n).foregroundStyle(.secondary).font(.callout) }
    }

    private func value(_ t: String) -> some View { Text(t).foregroundStyle(.secondary).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
    private func save() { Task { await studio.act { _ = try await $0.save(short.id, byOwner: true) } } }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) }
}

private extension Array { subscript(safeAt i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// A text the owner's Yes covers: always all of it, however long; the page scrolls and the button comes after its end.
struct StudioFullText: View {
    let title: String, text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(text).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        Divider()
    }
}

private struct StudioTextEdit: View {
    let studio: StudioModel, short: Short
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var about = ""
    @State private var time = Date.now
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Title, text and time").font(.title2.weight(.semibold))
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).input(.text(100), $title)
            TextField("Description", text: $about, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(3...8)
            if StudioPrefs.youTube { DatePicker("Goes public", selection: $time, in: Date.now.addingTimeInterval(StudioRules.leadTime)...) }
            if let m = studio.message { Text(m).font(.callout).foregroundStyle(Brand.caution) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    let at = StudioPrefs.youTube && time != short.publicAt ? time : nil
                    Task { if await studio.act(nil, { _ = try await $0.edit(short.id, title: title, about: about, publicAt: at) }) { dismiss(); done() } }
                }.buttonStyle(.pillProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 520).buttonStyle(.pill)
        .onAppear { title = short.title; about = short.about; time = short.publicAt ?? Date.now.addingTimeInterval(86_400) }
    }
}

private struct StudioScreen: View {
    let studio: StudioModel, short: Short
    let close: () -> Void
    @State private var clip = 0
    @State private var until = 0
    @State private var word = ""
    @State private var start = 0.0
    private var film: Bool { short.screen?.video != nil }
    private var moved: Bool {
        guard let s = short.screen else { return false }
        return s.clip != clip || (s.word ?? "") != word || (film && ((s.until ?? s.clip) != max(clip, until) || (s.start ?? 0) != start))
    }

    var body: some View {
        StudioTitle(text: "Show your app", sub: "A screen recording plays, or a screenshot stands, while the presenter goes on talking. A recording's own sound is left out. Check that nothing private is in it.")
        HStack(alignment: .top, spacing: 14) {
            if let p = short.screen?.picture { StudioPicture(url: studio.folder?.appending(path: p), label: film ? "Chosen recording" : "Chosen app screen", width: 104) }
            if short.screen != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("In clip", selection: $clip) { ForEach(short.lines.indices, id: \.self) { Text("\($0 + 1)").tag($0) } }.fixedSize()
                    if film {
                        Picker("Until the end of clip", selection: Binding(get: { max(clip, until) }, set: { until = $0 })) { ForEach(Array(short.lines.indices.dropFirst(clip)), id: \.self) { Text("\($0 + 1)").tag($0) } }.fixedSize()
                    }
                    TextField(film ? "From this word on (empty: at once)" : "From this word on (optional)", text: $word).textFieldStyle(.roundedBorder).frame(width: 260).input(.short, $word)
                    if film, let all = short.screen?.seconds, all > 2 {
                        Stepper("Start at second \(Int(start)) of \(Int(all))", value: $start, in: 0...max(0, (all - 1).rounded(.down)), step: 1).fixedSize()
                    }
                }
            }
        }
        HStack {
            if moved {
                Button("Use it") { Task { if await studio.act(nil, { _ = try await $0.moveScreen(short.id, clip: clip, word: word.isEmpty && !film ? nil : word, until: film ? max(clip, until) : nil, start: film ? start : nil) }) { close() } } }.buttonStyle(.pillProminent)
            }
            if short.screen == nil { Button("Choose recording or screenshot", action: choose).buttonStyle(.pillProminent) } else { Button("Choose another", action: choose) }
            if short.screen != nil { Button("No app screen") { Task { if await studio.act(nil, { _ = try await $0.removeScreen(short.id) }) { close() } } } }
            Button("Back", action: close)
        }
        .disabled(studio.busy != nil)
        .onAppear(perform: fill)
    }

    private func fill() {
        clip = short.screen?.clip ?? max(0, short.lines.count - 2); until = short.screen?.until ?? clip
        word = short.screen?.word ?? ""; start = short.screen?.start ?? 0
    }

    private func choose() {
        Task { if await StudioScreen.choose(studio, short) { close() } }
    }

    /// Also used beside the words of an app demo. Where it shows follows the kind of Short and can be changed here.
    static func choose(_ studio: StudioModel, _ short: Short) async -> Bool {
        guard let f = StudioModel.pickFile([.png, .jpeg, .heic, .mpeg4Movie, .quickTimeMovie], "Choose a screen recording (at most 3 minutes) or a screenshot of your app") else { return false }
        return await studio.act("Checking the file…") { _ = try await $0.setPicture(short.id, f) }
    }
}

private struct StudioDone: View {
    let studio: StudioModel, short: Short, isActive: Bool
    var body: some View {
        StudioSplit {
            switch short.state {
            case .saved: StudioTitle(text: "Saved in your Shorts folder", sub: "Nothing was uploaded.")
            case .stopped: StudioTitle(text: "Stopped", sub: short.note ?? "You can carry on where you stopped.")
            case .public: StudioTitle(text: "It is public", sub: short.title)
            case .scheduled where short.held == true: StudioTitle(text: "Off the schedule", sub: "It is on YouTube, private and without a public time.")
            default: StudioTitle(text: short.publicAt.map { "Scheduled for \(StudioWatch.day($0))" } ?? "Scheduled", sub: studio.mayChange ? "It stays private until then." : "It stays private until then. To stop it, open it in YouTube Studio.")
            }
            if short.state != .stopped, let n = short.note { Text(n).foregroundStyle(.secondary) }
            if short.state == .public {
                if let r = studio.rows.first(where: { $0.id == short.id }), r.views != nil { Text(StudioResults.numbers(r)).font(.title3) }
                if StudioPrefs.youTube { StudioDropOff(studio: studio, id: short.id) }
            }
            if short.state.isOnYouTube, StudioPrefs.youTube { StudioAfter(studio: studio, short: short) }
            HStack {
                if short.state == .stopped { Button("Carry on") { Task { await studio.act { _ = try await $0.carryOn(short.id) } } }.buttonStyle(.pillProminent) }
                if short.state == .stopped { Button("Make a new one") { next() } } else { Button("Make the next one") { next() }.buttonStyle(.pillProminent) }
                if short.state == .saved {
                    Button("Show in Finder") { if let f = studio.folder { NSWorkspace.shared.activateFileViewerSelecting([f.appending(path: StudioFolder.videoName)]) } }
                    Button("Back") { Task { await studio.act { _ = try await $0.carryOn(short.id) } } }
                }
                if short.state == .stopped || short.state == .saved || short.held == true { StudioRemove(studio: studio, id: short.id) }
                if short.state.isOnYouTube || short.upload?.unknown == true { StudioTube(short: short) }
                if short.state.isOnYouTube, short.upload?.coverDone != true, !studio.settingCover { Button("Set the cover") { Task { await studio.act { _ = try await $0.setCover(short.id) } } } }
            }
        } right: {
            if short.checks != nil, isActive, let folder = studio.folder, let files = studio.files, !files.video.isEmpty {
                StudioPlayer(url: folder.appending(path: StudioFolder.videoName))
                    .id(files.video).frame(width: 236, height: 236 * 16 / 9).clipShape(.rect(cornerRadius: 18)).accessibilityLabel("The finished Short")
            } else {
                StudioPicture(url: short.checks == nil ? short.picture.flatMap { studio.folder?.appending(path: $0) } ?? StudioPrefs.presenter : studio.folder?.appending(path: StudioFolder.coverName), label: "The Short", turn: short.revision, version: studio.files?.cover ?? "")
            }
        }
    }
    private func next() { Task { await studio.open_(nil) } }
}

private struct StudioTube: View {
    let short: Short
    var body: some View {
        // Only a plain video id ever becomes part of the address.
        let id = short.upload?.videoID.flatMap { $0.wholeMatch(of: /[A-Za-z0-9_-]{6,20}/) != nil ? $0 : nil }
        Button("Open in YouTube Studio") { NSWorkspace.shared.open(URL(string: id.map { "https://studio.youtube.com/video/\($0)/edit" } ?? "https://studio.youtube.com")!) }
    }
}

private struct StudioProblem: View {
    let studio: StudioModel, short: Short
    var body: some View {
        StudioSplit {
            StudioTitle(text: "This Short needs you", sub: short.problem?.text)
            if short.problem?.way == .payAgain, StudioPrefs.withKey { StudioPaidWords(studio: studio) }
            HStack {
                switch short.problem?.way {
                case .redoClip: Button("Make clip \((short.problem?.clip ?? 0) + 1) again") { go { _ = try await $0.byOwner(short.id) { try $0.redoClip(short.id, short.problem?.clip ?? 0) } } }.buttonStyle(.pillProminent)
                case .openSettings: StudioSettingsButton(title: "Open settings").buttonStyle(.pillProminent)
                    Button("Try again") { go { _ = try await $0.carryOn(short.id) } }
                case .lookOnYouTube:
                    StudioTube(short: short).buttonStyle(.pillProminent)
                    Button("It is there") { go { _ = try await $0.settle(short.id, isThere: true) } }
                    Button("It isn't there") { go { _ = try await $0.settle(short.id, isThere: false) } }
                case .continueUpload: Button("Continue") { go { _ = try await $0.carryOn(short.id) } }.buttonStyle(.pillProminent)
                case .newTime: Button("Pick a new time") { go { _ = try await $0.carryOn(short.id) } }.buttonStyle(.pillProminent)
                case .payAgain:
                    if StudioPrefs.withKey { StudioPayButton(studio: studio, title: "Try again", offer: studio.offers.main, main: true) }
                    else { Button("Carry on") { go { _ = try await $0.carryOn(short.id) } }.buttonStyle(.pillProminent) }
                case .finishAgain, nil: Button("Try again") { go { _ = try await $0.carryOn(short.id) } }.buttonStyle(.pillProminent)
                }
                StudioKeepOld(studio: studio, short: short)
                StudioStop(studio: studio, id: short.id)
            }
            if short.problem?.way == .payAgain, let p = studio.offers.problem { Text(p).font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true); StudioSettingsButton(title: "Open Studio settings") }
        } right: { StudioPicture(url: short.picture.flatMap { studio.folder?.appending(path: $0) }, label: "The picture you chose") }
    }
    private func go(_ step: @escaping (StudioEngine) async throws -> Void) { Task { await studio.act(nil, step) } }
}

// MARK: Below

/// A Short in a list; the one on screen is marked.
private struct StudioRowName: View {
    let title: String, open: Bool
    var body: some View {
        HStack(spacing: 6) {
            if open { Image(systemName: "eye.fill").font(.caption).foregroundStyle(.tint).accessibilityHidden(true) }
            Text(title).fontWeight(open ? .semibold : .regular).lineLimit(1)
        }.accessibilityElement(children: .combine).accessibilityAddTraits(open ? .isSelected : [])
    }
}

private struct StudioComing: View {
    let studio: StudioModel
    @State private var all = false
    var body: some View {
        let rows = studio.rows.filter { $0.state != .public }.sorted { ($0.publicAt ?? .distantFuture, $1.updated) < ($1.publicAt ?? .distantFuture, $0.updated) }
        KitCard {
            CardHeader(symbol: "calendar", title: "Coming up", tint: Brand.Category.video,
                       info: "Every Short that isn't public yet: unfinished, ready, scheduled, saved or stopped.\nSource: your Shorts folder on this Mac\nAs of: now")
            StudioLostAuto(studio: studio)
            StudioEmptyDays(studio: studio)
            if rows.isEmpty, !studio.elsewhere.contains(where: { !$0.isPublic }) { Text("Nothing yet").foregroundStyle(.secondary) }
            ForEach(all ? rows : Array(rows.prefix(8))) { r in
                HStack { Button { Task { await studio.open_(r.id) } } label: {
                    HStack { StudioRowName(title: r.title.isEmpty ? "New Short" : r.title, open: studio.short?.id == r.id); if studio.money.auto?.id == r.id { Text("by itself").font(.callout).foregroundStyle(.secondary) }; Spacer(); Text(Self.state(r)).foregroundStyle(r.missing || r.state == .problem ? Brand.caution : Brand.secondaryText) }.contentShape(.rect)
                }.buttonStyle(.plain).disabled(r.missing)
                if !r.missing, r.state == .stopped || r.state == .saved { StudioRemove(studio: studio, id: r.id).controlSize(.small) } }
                if r.missing {
                    HStack { Button("Find folder") { Task { await studio.findFolder() } }; if !r.state.isOver { StudioStop(studio: studio, id: r.id) }; if r.state != .scheduled { StudioRemove(studio: studio, id: r.id) } }.controlSize(.small)
                }
            }
            if rows.count > 8 { Button(all ? "Show fewer" : "Show all \(rows.count)") { all.toggle() }.controlSize(.small) }
            StudioChannelComing(studio: studio)
            if !studio.old.isEmpty {
                HStack {
                    Text("\(studio.old.count) finished Short\(studio.old.count == 1 ? "" : "s") older than 30 days").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    ConfirmButton(title: "Move old clips to the Trash", question: "Move the raw clips to the Trash?", detail: "The finished videos stay. Only the single clips and the copy made for uploading go.") {
                        let ids = studio.old.map(\.id); Task { await studio.act { _ = await $0.clean(ids) } }
                    }.controlSize(.small)
                }
            }
            if studio.short != nil, !studio.setupOpen { Button("Start another Short") { Task { await studio.open_(nil) } }.controlSize(.small) }
        }
    }
    static func state(_ r: ShortRow) -> String {
        if r.missing { return "Folder not found" }
        switch r.state {
        case .scheduled: return r.publicAt?.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) ?? "No public time"
        case .idea: return "Idea"
        case .picture: return "At the picture"
        case .clips: return "At the clips"
        case .finishing: return "Being made"
        case .ready: return "Ready to watch"
        case .approved, .uploading: return "Uploading"
        case .saved: return "Saved"
        case .stopped: return "Stopped"
        case .problem: return "Needs you"
        case .public: return "Public"
        }
    }
}

struct StudioResults: View {
    let studio: StudioModel
    @State private var all = false
    var body: some View {
        let rows = studio.rows.filter { $0.state == .public }.sorted { ($0.publicAt ?? .distantPast) > ($1.publicAt ?? .distantPast) }
        KitCard {
            CardHeader(symbol: "chart.bar.fill", title: "How they did", tint: Brand.Category.video, caption: rows.compactMap(\.viewsAt).max().map { "as of \($0.formatted(.dateTime.day().month(.abbreviated).hour().minute()))" },
                       info: "Views of each public Short, and under “Also on your channel” those that weren't made here. For Shorts made here: views, all of them since it went public, and how much of it was watched on average. More than 100% is possible: Shorts play again by themselves. Open a Short to see where viewers stopped.\nSource: YouTube. Views are asked at most once an hour while this page is open; percent watched every six hours, and it runs two to three days behind")
            if rows.isEmpty { Text(studio.elsewhere.contains(where: \.isPublic) ? "No Short made here is public yet" : "Views and percent watched appear here once a Short is public").foregroundStyle(.secondary) }
            ForEach(all ? rows : Array(rows.prefix(8))) { r in
                Button { Task { await studio.open_(r.id) } } label: {
                    HStack { StudioRowName(title: r.title, open: studio.short?.id == r.id); Spacer(); Text(Self.numbers(r)).foregroundStyle(.secondary) }.contentShape(.rect)
                }.buttonStyle(.plain)
            }
            if rows.count > 8 { Button(all ? "Show fewer" : "Show all \(rows.count)") { all.toggle() }.controlSize(.small) }
            if StudioPrefs.youTube, !rows.isEmpty { StudioWatchedNote(studio: studio) }
            StudioChannelResults(studio: studio)
        }
    }

    static func numbers(_ r: ShortRow) -> String {
        guard let v = r.views else { return "No number yet" }
        return "\(v.formatted()) view\(v == 1 ? "" : "s")" + (r.watched.map { " · \(Int($0.rounded()))% watched" } ?? "")
    }
}
