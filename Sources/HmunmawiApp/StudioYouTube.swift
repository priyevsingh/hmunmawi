import Charts
import HmunmawiCore
import HmunmawiStudio
import SwiftUI

/// The sign-in made for Studio with the user's own Google project. Keychain only: never a file, a preference or a backup.
/// The sign-in saved for the YouTube connection is another one and stays as it is.
enum StudioGoogle {
    static let area = "studio-google"
    static func saved() -> String? { (try? KeychainSecretStore().peekSecret(plugin: area, name: "signIn")) ?? nil }
    static func save(_ text: String) throws { try KeychainSecretStore().setSecret(text, plugin: area, name: "signIn") }
    /// Throws when something is saved but can't be read, which is not the same as nothing saved.
    static func read() throws -> String? { try KeychainSecretStore().peekSecret(plugin: area, name: "signIn") }
    /// False when the sign-in is still in the Keychain afterwards.
    static func forget() -> Bool {
        KeychainSecretStore().deleteSecret(plugin: area, name: "signIn")
        do { return try read() == nil } catch { return false }
    }

    /// Google's own pages for the three steps.
    static let project = URL(string: "https://console.cloud.google.com/auth/overview/personal")!
    static let library = URL(string: "https://console.cloud.google.com/apis/library")!
    static let help = URL(string: "https://github.com/priyevsingh/hmunmawi/blob/main/docs/GUIDE.md#studio")!
}

extension StudioPrefs {
    /// Studio uses its own sign-in instead of the one saved in Connections. Never both, and never one in place of the other.
    static var ownGoogle: Bool { UserDefaults.standard.string(forKey: "HMStudioGoogle") == "own" }
}

extension StudioModel {
    static let noSignIn = "No Google sign-in is saved yet, so videos are only saved for now."
    /// The owner allowed changing videos once; kept, so that signing in anew asks for it again.
    private static let changesKey = "HMStudioMayChange"
    private static let uploadingText = "A video is being uploaded. Wait until it is done."

    /// The sign-in Studio uses right now.
    nonisolated static func signInInUse() -> String? { StudioPrefs.ownGoogle ? StudioGoogle.saved() : savedSignIn() }

    /// Opens Google's page in the owner's browser and waits for the answer. True when connected, false when cancelled.
    func signIn(_ client: GoogleClient, changes: Bool = false, transport: any StudioTransport = StudioNetwork(), browse: @escaping @MainActor (URL) -> Bool = StudioModel.browse) async throws -> Bool {
        guard signTask == nil else { return false }
        guard !uploading else { throw StudioError(Self.uploadingText) }
        // A right that was allowed before is asked for again, so signing in anew never takes it away.
        let ask = changes || UserDefaults.standard.bool(forKey: Self.changesKey)
        // To add a right, the sign-in in use must be the same channel's; it stays as it is unless the new one can do all it can.
        var old: (channel: String, reports: Bool)?
        if changes {
            let now = YouTubeClient(signIn: { Self.signInInUse() }, transport: transport)
            do { old = (try await now.channel().id, try await now.mayReadReports()) } catch {
                throw StudioError("The sign-in you have can't be checked. \(Self.plain(error)) Sign in again in Settings → Studio first, then allow the changes.")
            }
            guard signTask == nil else { return false }
        }
        let t = Task { try await YouTubeSignIn(transport: transport).run(client, changes: ask) { url in await self.goToGoogle(url, browse) } }
        signTask = t
        defer { signTask = nil; signAddress = nil }
        do {
            let done = try await t.value
            guard !t.isCancelled, StudioPrefs.isOn else { return false }
            guard !uploading else { throw StudioError(Self.uploadingText) }
            if changes {
                guard done.mayChange else { throw StudioError("Changing videos wasn't allowed, so everything stays as it was.") }
                guard old?.channel == done.channel.id else { throw StudioError("That is another channel (“\(done.channel.title)”), so everything stays as it was. Choose the Google Account of your channel.") }
                guard done.readsWatched || old?.reports == false else { throw StudioError("The reports weren't allowed this time, so everything stays as it was. Sign in again and allow everything.") }
            }
            try await Task.detached { do { try StudioGoogle.save(done.signIn) } catch { throw StudioError("The sign-in can't be saved in your Keychain.") } }.value
            UserDefaults.standard.set("own", forKey: "HMStudioGoogle"); UserDefaults.standard.set(true, forKey: "HMStudioYouTube")
            channelName = done.channel.title; watchedState = .unknown; mayChange = done.mayChange
            UserDefaults.standard.set(done.mayChange, forKey: Self.changesKey)
            await engine?.newSignIn()
            settingsChanged()
            return true
        } catch {
            if t.isCancelled || error is CancellationError { return false }
            throw error
        }
    }

    private func goToGoogle(_ url: URL, _ browse: @MainActor (URL) -> Bool) { signAddress = url; _ = browse(url) }

    /// Closes the door on this Mac; the page in the browser then leads nowhere.
    func cancelSignIn() { signTask?.cancel() }

    /// Studio's own sign-in goes. `revoke`: Google ends it too, and with it every other sign-in of the same project.
    func disconnect(revoke: Bool, transport: any StudioTransport = StudioNetwork()) async -> String? {
        guard !uploading else { return Self.uploadingText }
        if revoke {
            do {
                if let saved = try await Task.detached(operation: { try StudioGoogle.read() }).value { try await YouTubeSignIn(transport: transport).revoke(saved) }
            } catch {
                return (error is URLError ? "Google can't be reached right now." : Self.plain(error)) + " Nothing was changed. You can still forget it on this Mac only, and end it in your Google Account under third-party connections."
            }
        }
        guard !uploading else { return Self.uploadingText }
        let gone = await Task.detached { StudioGoogle.forget() }.value
        UserDefaults.standard.removeObject(forKey: "HMStudioGoogle"); UserDefaults.standard.removeObject(forKey: Self.changesKey)
        watchedState = .unknown; mayChange = false; elsewhere = []; emptyDays = []
        withoutYouTube()
        await engine?.newSignIn()
        return gone ? nil : "Studio no longer uses the sign-in, but it is still in your Keychain. End it in your Google Account under third-party connections."
    }

    /// Views and percent watched, each asked only as often as it can change.
    func readResults() async {
        guard StudioPrefs.youTube, let engine else { return }
        await engine.refreshViews()
        let state = await engine.refreshWatched()
        if self.engine != nil, state != watchedState { watchedState = state }
        await refresh()
    }
}

// MARK: Connecting

/// Connect, then the two answers YouTube needs: made for kids, and when Shorts go public.
struct StudioYouTubeSheet: View {
    let studio: StudioModel
    /// Straight to the steps, also when a sign-in is in use already.
    var guided = false
    /// Also asks for the right to change videos that are on YouTube already.
    var changes = false
    enum Stage { case asking, steps, connected }
    @State var stage = Stage.asking
    @State var problem: String?
    @State private var tried = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(changes ? "Let Studio change scheduled Shorts" : stage == .steps ? "Connect your YouTube channel" : "Your YouTube channel").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if changes, stage == .steps { Text("Google asks you once more, with one extra permission: to edit your YouTube videos. Studio uses it only when you press a button to change or unschedule a Short.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            switch stage {
            case .asking:
                HStack { ProgressView().controlSize(.small); Text("Asking YouTube…").foregroundStyle(.secondary) }
                HStack { Spacer(); Button("Cancel") { dismiss() } }
            case .steps:
                StudioGoogleSteps(studio: studio, changes: changes, problem: $problem, connected: { stage = .connected }, skip: guided ? nil : { studio.withoutYouTube(); dismiss() }, cancel: { dismiss() })
            case .connected:
                Label("\(studio.channelName ?? "Your channel") is connected", systemImage: "checkmark.circle.fill").foregroundStyle(Brand.good)
                StudioPosting(studio: studio)
                HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(.pillProminent) }
            }
        }
        .padding(22).frame(width: 580).buttonStyle(.pill)
        .task {
            guard !tried, stage == .asking else { return }
            tried = true
            if guided { stage = .steps; return }
            let why = await studio.connectYouTube()
            if why == nil, studio.channelName != nil { stage = .connected } else { problem = why == StudioModel.noSignIn ? nil : why; stage = .steps }
        }
        .onDisappear { studio.cancelSignIn() }
    }
}

/// Three steps at Google, then one button. Nothing is sent until that button is pressed.
struct StudioGoogleSteps: View {
    let studio: StudioModel
    var changes = false
    @Binding var problem: String?
    let connected: () -> Void
    var skip: (() -> Void)?
    let cancel: () -> Void
    @State private var id = ""
    @State private var secret = ""
    /// The client of the sign-in from before, so an expired one is renewed with one click.
    @State private var known: GoogleClient?
    @State private var other = false
    /// A “Desktop app” client file waiting in Downloads.
    @State private var found: GoogleClient?

    var body: some View {
        if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("studio.google.problem") }
        if studio.signing { waiting } else if known != nil, !other { again } else { steps }
    }

    @ViewBuilder private var waiting: some View {
        HStack { ProgressView().controlSize(.small); Text("Finish in your browser").font(.headline) }
        Text("Choose the Google Account of your channel and allow everything that is asked: upload videos, view your YouTube account, and view its reports. This window goes on by itself.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Spacer()
            if let url = studio.signAddress { Button("Open the page again") { _ = StudioModel.browse(url) } }
            Button("Cancel") { studio.cancelSignIn() }
        }
    }

    @ViewBuilder private var again: some View {
        Text("Your Google project is known already. Sign in again to renew it or to allow more.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Use another project") { other = true }.buttonStyle(.link)
            Spacer()
            Button("Cancel", action: cancel)
            Button("Sign in with Google") { if let known { go(known) } }.buttonStyle(.pillProminent)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YouTube wants every app to have a Google project. You make a free one of your own once, so nobody shares your daily limit.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            step(1, "Make a project in Personal mode", "With the Google Account of your channel. Only that account can use it, and it keeps working. Make a client of the type “Desktop app”.") {
                Button("Open Google") { _ = StudioModel.browse(StudioGoogle.project) }
            }
            step(2, "Turn on two APIs in it", "Search for YouTube Data API v3 (uploads) and YouTube Analytics API (percent watched), and press Enable on each.") {
                Button("Open the library") { _ = StudioModel.browse(StudioGoogle.library) }
            }
            step(3, "Give Studio the client", "On Google's page press “Download JSON”: Studio finds that file in Downloads. Or choose it, or paste the two values.") {
                VStack(alignment: .trailing, spacing: 6) {
                    if let found { Button("Use the downloaded file") { id = found.id; secret = found.secret; problem = nil }.accessibilityIdentifier("studio.google.found") }
                    Button("Choose file") { choose() }
                }
            }
            VStack(spacing: 8) {
                TextField("Client ID", text: $id, prompt: Text("Client ID, ends with .apps.googleusercontent.com")).accessibilityIdentifier("studio.google.id")
                SecureField("Client secret", text: $secret, prompt: Text("Client secret")).accessibilityIdentifier("studio.google.secret")
            }
            .textFieldStyle(.roundedBorder).labelsHidden().padding(.leading, 34)
            DisclosureGroup("I have a Google project already") {
                Text("Use it if both APIs are on and it has a “Desktop app” client. While its status is “Testing”, Google ends the sign-in after 7 days; “Publish app” stops that. Google then shows a page that says the app isn't verified: it is your own, so you can go on.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
            HStack {
                Link("Help", destination: StudioGoogle.help)
                Spacer()
                Button("Cancel", action: cancel)
                if let skip { Button("Save only for now", action: skip) }
                Button("Sign in with Google") { do { go(try GoogleClient(id: id, secret: secret)) } catch { problem = StudioModel.plain(error) } }
                    .buttonStyle(.pillProminent).disabled(id.isEmpty || secret.isEmpty).accessibilityIdentifier("studio.google.signIn")
            }
        }
        .task {
            guard known == nil, !other else { return }
            let any = changes
            known = await Task.detached { (StudioGoogle.saved() ?? (any ? StudioModel.savedSignIn() : nil)).flatMap { try? GoogleClient(json: Data($0.utf8)) } }.value
        }
        .task { await look() }
        // Back from the browser, the file is there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }

    private func step(_ n: Int, _ title: String, _ sub: String, @ViewBuilder _ button: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.headline).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(sub).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 8)
            button()
        }
    }

    private func look() async {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        found = await Task.detached { GoogleClient.downloaded(in: downloads) }.value
    }

    private func choose() {
        guard let f = StudioModel.pickFile([.json], "Choose the client file from Google") else { return }
        do {
            guard ((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max) <= 20_000 else { throw StudioError("This file can't be read.") }
            let c = try GoogleClient(json: Data(contentsOf: f)); id = c.id; secret = c.secret; problem = nil
        } catch { problem = StudioModel.plain(error) }
    }

    private func go(_ client: GoogleClient) {
        problem = nil
        Task { do { if try await studio.signIn(client, changes: changes) { id = ""; secret = ""; connected() } } catch { problem = StudioModel.plain(error) } }
    }
}

// MARK: Settings

/// Settings → Studio → YouTube: which sign-in is used, and how to end it.
struct StudioChannelRow: View {
    let studio: StudioModel
    @AppStorage("HMStudioYouTube") private var youTube = false
    @AppStorage("HMStudioGoogle") private var google = ""
    @State private var connecting = false
    @State private var guided = false
    @State private var ending = false
    @State private var problem: String?

    private var own: Bool { google == "own" }

    var body: some View {
        LabeledContent {
            HStack {
                if !youTube { Button("Connect") { guided = false; connecting = true } } else {
                    Button(own ? "Sign in again" : "Sign in for Studio") { guided = true; connecting = true }
                    if own { Button("Disconnect") { ending = true } } else { Button("Stop using it") { studio.withoutYouTube() } }
                }
            }
        } label: {
            Text("Your channel")
            Text(!youTube ? "Videos are only saved on this Mac." : studio.channelName ?? (own ? "Signed in with your own Google project." : "Uses the Google sign-in saved in Connections."))
        }
        .sheet(isPresented: $connecting) { StudioYouTubeSheet(studio: studio, guided: guided) }
        .confirmationDialog("Disconnect YouTube from Studio?", isPresented: $ending) {
            Button("Forget it on this Mac only") { end(false) }
            Button("End it at Google too", role: .destructive) { end(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ending it at Google also ends every other sign-in of the same Google project, for example the one in Connections if it uses that project. Scheduled videos stay on YouTube.")
        }
        if let problem { Text(problem).font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
    }

    private func end(_ revoke: Bool) { Task { problem = await studio.disconnect(revoke: revoke) } }
}

// MARK: How a Short did

/// Under "How they did": why there are only views, with the one thing that helps.
struct StudioWatchedNote: View {
    let studio: StudioModel
    @State private var connecting = false
    var body: some View {
        switch studio.watchedState {
        case .noRight:
            HStack {
                Text("Percent watched needs one more permission from Google.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Allow it") { connecting = true }.controlSize(.small)
            }
            .sheet(isPresented: $connecting) { StudioYouTubeSheet(studio: studio, guided: true) }
        case .problem(let why): Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .unknown, .fine: EmptyView()
        }
    }
}

/// Where viewers stopped, for the public Short on the page. Asked once when it is opened, never in the background.
struct StudioDropOff: View {
    let studio: StudioModel, id: String
    @State private var curve: WatchCurve?
    @State private var note: String?

    var body: some View {
        Group {
            if let curve { StudioCurve(curve: curve) } else if let note { Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .task(id: "\(id) \(studio.pageShown)") {
            guard studio.pageShown, StudioPrefs.youTube, let e = studio.engine else { return }
            do {
                let c = try await e.whereTheyStopped(id)
                guard !Task.isCancelled else { return }
                curve = c; note = c == nil ? "YouTube has no numbers yet on where viewers stopped. It takes two to three days, and a Short with few views may never get them." : nil
            } catch { if !Task.isCancelled { curve = nil; note = StudioModel.plain(error) } }
        }
    }
}

struct StudioCurve: View {
    let curve: WatchCurve
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where viewers stopped").font(.headline)
            Chart {
                if let d = curve.drop { RectangleMark(xStart: .value("From", d.lowerBound), xEnd: .value("To", d.upperBound)).foregroundStyle(Brand.caution.opacity(0.16)) }
                ForEach(curve.points) { LineMark(x: .value("Second", $0.second), y: .value("Still watching", $0.share)).foregroundStyle(Brand.Category.video).lineStyle(.init(lineWidth: 2)) }
            }
            .chartYScale(domain: 0...max(1, curve.points.map(\.share).max() ?? 1))
            .chartYAxis { AxisMarks(values: [0, 0.5, 1]) { AxisGridLine(); AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { v in AxisValueLabel { if let s = v.as(Double.self) { Text("\(Int(s)) s") } } } }
            .frame(height: 110).accessibilityElement().accessibilityLabel("Viewers still watching during the Short").accessibilityValue(curve.text)
            Text(curve.text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("Compared with the start of the video. From YouTube, two to three days behind.").font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 560, alignment: .leading)
    }
}
