import HmunmawiCore
import HmunmawiStudio
import SwiftUI

/// Settings → Studio: the switch and every choice, each in one place.
struct StudioForm: View {
    let model: AppModel
    @State private var studio = StudioModel.shared
    @AppStorage(StudioPrefs.onKey) private var on = false
    @AppStorage("HMStudioSite") private var site = ""
    @AppStorage("HMStudioWay") private var way = "site"
    @AppStorage("HMStudioSiteAddress") private var address = ""
    @AppStorage("HMStudioLanguage") private var language = "en-US"
    @AppStorage("HMStudioUsualLook") private var usualLook = ""
    @AppStorage("HMStudioFolder") private var folder = ""
    @AppStorage("HMStudioYouTube") private var youTube = false
    @State private var asking = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { on }, set: { studio.setOn($0) })) {
                    Text("Studio")
                    Text("Makes short vertical videos about your apps, with an AI presenter you choose. Adds a fifth page. Off: no page and no work at all.")
                }
                .accessibilityIdentifier("settings.studio")
            } footer: {
                Text("Use a video website with your own account there, or your own key. With a website Hmunmawi never pays for anything or buys credits. On Google Flow it can press the create button for you, which uses the credits you have there; choose \u{201C}By hand\u{201D} to do it yourself. With your key it pays only after your click or inside \u{201C}Make Shorts by itself\u{201D}, up to your monthly limit. A video goes to YouTube only after you click \u{201C}Yes, schedule it\u{201D} for it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if on { choices }
        }
        .formStyle(.grouped)
        .task(id: on) { if on { _ = try? await studio.ready() } }
        .confirmationDialog("Do you have the rights to use this picture?", isPresented: $asking) {
            Button("I have the rights to use this") { UserDefaults.standard.set(true, forKey: "HMStudioRights"); Task { await studio.choosePresenter() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Use a picture of yourself, of someone who agreed, or one you made.") }
    }

    /// A service's own hint shows only once that service is chosen.
    static func help(_ site: String, _ sites: StudioSites?) -> String {
        sites?.site(site)?.setupHelp ?? "Any website works: make the clips there and drop them in."
    }

    @ViewBuilder private var choices: some View {
        Section("How videos are made") {
            Picker("Make videos", selection: $way) { Text("On a website").tag("site"); Text("With my key").tag("key") }
                .onChange(of: way) { Task { await studio.readMoney(); studio.settingsChanged(); await studio.refresh() } }
            if way == "key" { StudioKeyRows(studio: studio) } else {
            LabeledContent {
                StudioSitePicker(studio: studio)
            } label: {
                Text("Video service")
                Text(Self.help(site, studio.sites))
            }
            if site == "other" {
                LabeledContent("Its address") { TextField("", text: $address, prompt: Text("https://")).multilineTextAlignment(.trailing).frame(width: 320).accessibilityLabel("Address of the video website") }
                if !address.isEmpty, InputCheck.httpsURL(address) == nil { Text("The address must start with https://").font(.callout).foregroundStyle(Brand.caution) }
            }
            if site == "flow" || site.isEmpty { StudioFlowRows(studio: studio) }
            StudioAccountRows(studio: studio)
            }
            LabeledContent {
                TextField("", text: $usualLook, prompt: Text("none"), axis: .vertical).lineLimit(2...4).multilineTextAlignment(.trailing).frame(width: 360).accessibilityLabel("Usual place and outfit")
            } label: {
                Text("Usual place and outfit")
                Text("Followed when you leave a Short's own field empty and its app has no mood below.")
            }
            StudioMoodRows(apps: StudioModel.apps(model))
            Picker("Spoken language", selection: $language) {
                ForEach(Self.languages, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) }
            }
        }
        if way == "key" { StudioSpending(studio: studio) }
        Section {
            LabeledContent {
                HStack(spacing: 12) {
                    if studio.hasPresenter { StudioPicture(url: StudioPrefs.presenter, label: "Your presenter", width: 40, turn: studio.presenterTurn) }
                    Button(studio.hasPresenter ? "Change" : "Choose picture") { asking = true }.disabled(studio.busy != nil)
                }
            } label: {
                Text("Presenter")
                Text("One picture you have the rights to use.")
            }
            if let m = studio.message { Text(m).font(.callout).foregroundStyle(Brand.caution) }
        }
        Section("YouTube") {
            StudioChannelRow(studio: studio)
            if youTube { StudioPosting(studio: studio) }
            StudioLinkRows(model: model)
        }
        Section {
            LabeledContent {
                Button("Change") { if let f = StudioModel.pickFile([], "Choose where new Shorts are kept", folder: true) { folder = f.path } }
            } label: {
                Text("Folder for videos")
                // Read from `folder`, so a newly chosen folder shows at once.
                Text(((folder.hasPrefix("/") ? folder : StudioPrefs.root.path) as NSString).abbreviatingWithTildeInPath)
            }
            LabeledContent {
                Button("Find folder") { Task { await studio.findFolder() } }
            } label: {
                Text("A Short is missing")
                Text("After a restore or a move: pick the Short's own folder.")
            }
        } footer: {
            Text("A new folder counts for new Shorts only. Videos are never part of Hmunmawi's backups.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    static let languages = ["en-US", "en-GB", "de-DE", "es-ES", "es-MX", "fr-FR", "it-IT", "ja-JP", "ko-KR", "pt-BR", "zh-CN"]
}

/// Settings → Studio: the accounts at the video website, and the chosen one's credits.
private struct StudioAccountRows: View {
    let studio: StudioModel
    @AppStorage(StudioPrefs.accountsKey) private var stored = Data()
    @AppStorage(StudioPrefs.accountKey) private var chosen = ""
    @State private var name = ""
    @State private var credits = ""

    var body: some View {
        // Read `stored` and `chosen`, so the rows follow a change.
        let _ = (stored, chosen)
        let all = StudioPrefs.accounts, account = StudioPrefs.account
        Group {
            LabeledContent {
                HStack {
                    if all.count > 1 { StudioAccountPicker(studio: studio) }
                    Button("Add account") { add(all) }.controlSize(.small)
                    if all.count > 1 { Button("Remove") { StudioPrefs.saveAccounts(all.filter { $0.id != account.id }); switched() }.controlSize(.small) }
                }
            } label: {
                Text("Video accounts")
                Text("Keep each account's credits here. You still sign in to it on the website.")
            }
            if all.count > 1 {
                LabeledContent("Name") {
                    TextField("", text: $name).multilineTextAlignment(.trailing).frame(width: 220).input(.name, $name).accessibilityLabel("Account name")
                        .onChange(of: name) { rename() }
                }
            }
            LabeledContent {
                HStack {
                    TextField("", text: $credits, prompt: Text("none")).multilineTextAlignment(.trailing).frame(width: 90).accessibilityLabel("Credits left")
                    Button("Save") { saveCredits() }.controlSize(.small)
                }
            } label: {
                Text("Credits left")
                Text(account.day.isEmpty ? "The number your video website shows. Only for the estimate on the page." : "As of \(account.day).")
            }
            LabeledContent {
                if account.resets > 0 {
                    HStack {
                        DatePicker("Credits reset on", selection: Binding(get: { Date(timeIntervalSince1970: account.resets) }, set: { reset($0.timeIntervalSince1970) }), displayedComponents: [.date, .hourAndMinute]).labelsHidden()
                        Button("Remove") { reset(0) }.controlSize(.small)
                    }
                } else {
                    Button("Add date") { reset((Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now).timeIntervalSince1970) }.controlSize(.small)
                }
            } label: {
                Text("Credits reset on")
                Text(account.resets > 0 ? StudioPrefs.resetText(Date(timeIntervalSince1970: account.resets)) : "The date and time your video website shows.")
            }
        }
        .onAppear { fill() }
        .onChange(of: chosen) { fill() }
    }

    private func fill() {
        let a = StudioPrefs.account
        name = a.name; credits = a.left.map { "\($0)" } ?? ""
    }

    private func add(_ all: [StudioAccount]) {
        let new = StudioAccount(id: UUID().uuidString, name: StudioPrefs.newAccountName(all))
        StudioPrefs.saveAccounts(all + [new]); StudioPrefs.use(new.id); switched()
    }

    private func switched() { fill(); studio.settingsChanged() }

    private func rename() {
        var a = StudioPrefs.account
        let clean = StudioScript.clean(name, 60)
        // Two accounts never share a name: the command picks them by it.
        guard !clean.isEmpty, clean != a.name, !StudioPrefs.accounts.contains(where: { $0.id != a.id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else { return }
        a.name = clean; StudioPrefs.save(a)
    }

    private func saveCredits() {
        var a = StudioPrefs.account
        if let n = Int(credits), (0...10_000_000).contains(n) { a.left = n; a.day = Date.now.localDay } else { a.left = nil; a.day = ""; credits = "" }
        // A reset day that has passed belongs to the old number.
        if a.resets > 0, a.resets <= Date.now.timeIntervalSince1970 { a.resets = 0 }
        StudioPrefs.save(a); studio.settingsChanged()
    }

    private func reset(_ at: Double) {
        var a = StudioPrefs.account
        // The number typed before a reset that has happened is not the new one.
        if a.resets > 0, a.resets <= Date.now.timeIntervalSince1970, at > Date.now.timeIntervalSince1970 { a.left = nil; a.day = ""; credits = "" }
        a.resets = at; StudioPrefs.save(a); studio.settingsChanged()
    }
}

/// Which account is in use: one click to switch.
struct StudioAccountPicker: View {
    let studio: StudioModel
    @AppStorage(StudioPrefs.accountsKey) private var stored = Data()
    @AppStorage(StudioPrefs.accountKey) private var chosen = ""
    var body: some View {
        // Read both, so a switch made anywhere else shows here too.
        let _ = (stored, chosen)
        Picker("Account", selection: Binding(get: { StudioPrefs.account.id }, set: { StudioPrefs.use($0); studio.settingsChanged() })) {
            ForEach(StudioPrefs.accounts) { Text($0.name).tag($0.id) }
        }.labelsHidden().fixedSize().accessibilityLabel("Video account").accessibilityIdentifier("studio.account")
    }
}

/// On the Studio page, once there are two accounts: which one to use, and a way to one that still has enough.
struct StudioAccountBar: View {
    let studio: StudioModel
    @AppStorage(StudioPrefs.accountsKey) private var stored = Data()
    @AppStorage(StudioPrefs.accountKey) private var chosen = ""

    var body: some View {
        let _ = (stored, chosen)
        let all = StudioPrefs.accounts
        if !StudioPrefs.withKey, all.count > 1 {
            HStack {
                Text("On the website use").foregroundStyle(.secondary)
                StudioAccountPicker(studio: studio)
                if let n = studio.sites?.credits(site: StudioPrefs.site), let other = StudioPrefs.otherAccount(all, than: StudioPrefs.account.id, needing: n) {
                    Button("Not enough here. Switch to \(other.name) (\(other.left ?? 0))") { StudioPrefs.use(other.id); studio.settingsChanged() }.buttonStyle(.pill)
                }
            }
        }
    }
}

/// One mood per app: Studio then picks a new place, outfit and pose for each Short.
private struct StudioMoodRows: View {
    let apps: [String]
    @AppStorage("HMStudioMoodsTurn") private var turn = 0
    var body: some View {
        ForEach(apps, id: \.self) { app in
            Picker(selection: Binding(get: { _ = turn; return StudioPrefs.mood(app) }, set: { StudioPrefs.setMood($0, app); turn += 1 })) {
                Text("My usual one").tag(StudioMood?.none)
                ForEach(StudioMood.allCases) { Text($0.name).tag(StudioMood?.some($0)) }
            } label: {
                Text("Mood for \(app)")
                if app == apps.first { Text("A new place, outfit and pose for each Short, without repeating the last ones.") }
            }
        }
    }
}
