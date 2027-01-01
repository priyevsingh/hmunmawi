import HmunmawiCore
import HmunmawiStudio
import SwiftUI

/// Settings → Studio: the switch and every choice, each in one place.
struct StudioForm: View {
    let model: AppModel
    @State private var studio = StudioModel.shared
    @AppStorage(StudioPrefs.onKey) private var on = false
    @AppStorage("HMStudioSite") private var site = ""
    @AppStorage("HMStudioSiteAddress") private var address = ""
    @AppStorage("HMStudioLanguage") private var language = "en-US"
    @AppStorage("HMStudioFolder") private var folder = ""
    @AppStorage("HMStudioYouTube") private var youTube = false
    @AppStorage("HMStudioCreditsDay") private var creditsDay = ""
    @State private var credits = StudioPrefs.credits.map { "\($0.left)" } ?? ""
    @State private var asking = false
    @State private var connecting = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { on }, set: { studio.setOn($0) })) {
                    Text("Studio")
                    Text("Makes short vertical videos about your apps, with an AI presenter you choose. Adds a fifth page. Off: no page and no work at all.")
                }
                .accessibilityIdentifier("settings.studio")
            } footer: {
                Text("This version uses a video website with your own account there. Hmunmawi never pays for anything and never presses its create button. A video goes to YouTube only after you click \u{201C}Yes, schedule it\u{201D} for it.")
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
        .sheet(isPresented: $connecting) { StudioYouTubeSheet(studio: studio) }
    }

    /// A service's own hint shows only once that service is chosen.
    static func help(_ site: String, _ sites: StudioSites?) -> String {
        sites?.site(site)?.setupHelp ?? "Any website works: make the clips there and drop them in."
    }

    @ViewBuilder private var choices: some View {
        Section("How videos are made") {
            LabeledContent("Make videos") { Text("On a website").foregroundStyle(.secondary) }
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
            LabeledContent {
                HStack {
                    TextField("", text: $credits, prompt: Text("none")).multilineTextAlignment(.trailing).frame(width: 90).accessibilityLabel("Credits left")
                    Button("Save") {
                        let d = UserDefaults.standard
                        if let n = Int(credits), (0...10_000_000).contains(n) { d.set(n, forKey: "HMStudioCredits"); creditsDay = Date.now.localDay } else { d.removeObject(forKey: "HMStudioCredits"); creditsDay = ""; credits = "" }
                    }.controlSize(.small)
                }
            } label: {
                Text("Credits left")
                Text(creditsDay.isEmpty ? "The number your video website shows. Only for the estimate on the page." : "You typed this on \(creditsDay).")
            }
            Picker("Spoken language", selection: $language) {
                ForEach(Self.languages, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) }
            }
        }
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
            LabeledContent {
                if youTube { Button("Stop using it") { studio.withoutYouTube() } } else { Button("Connect") { connecting = true } }
            } label: {
                Text("Your channel")
                Text(youTube ? (studio.channelName ?? "Uses the Google sign-in saved in Connections.") : "Videos are only saved on this Mac.")
            }
            if youTube { StudioPosting(studio: studio) }
        }
        Section {
            LabeledContent {
                Button("Change") { if let f = StudioModel.pickFile([], "Choose where new Shorts are kept", folder: true) { folder = f.path } }
            } label: {
                Text("Folder for videos")
                Text((StudioPrefs.root.path as NSString).abbreviatingWithTildeInPath)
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
