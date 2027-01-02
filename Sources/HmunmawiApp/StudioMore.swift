import AppKit
import HmunmawiCore
import HmunmawiStudio
import SwiftUI

// The channel around Studio's own Shorts: what else is on it, days without a Short, changes to what is scheduled, the
// owner's own videos, and installs from the link on the channel.

extension StudioModel {
    /// The rest of the channel, at most one question an hour and only while Studio is looked at (and once before a posting day).
    func readChannel() async {
        guard StudioPrefs.youTube, let engine else { return }
        await engine.settleChanges()
        let others = await engine.elsewhere(), days = await engine.emptyDays() ?? [], may = await engine.mayChange()
        guard self.engine != nil else { return }
        if others != elsewhere { elsewhere = others }
        if days != emptyDays { emptyDays = days }
        if let may, may != mayChange { mayChange = may }
    }

    /// Wakes a few times a day; on the day before an empty posting day it says so once.
    func watchDays() {
        dayWatch?.cancel()
        dayWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, StudioPrefs.isOn else { return }
                await self.tellEmptyDay()
                try? await Task.sleep(for: .seconds(4 * 3_600))
            }
        }
    }

    private func tellEmptyDay(now: Date = .now) async {
        guard StudioPrefs.youTube, let plan = StudioPrefs.settings().plan, plan.next(after: now, taken: []).map({ $0.timeIntervalSince(now) < 30 * 3_600 }) == true else { return }
        await readChannel()
        guard let day = emptyDays.first, let text = Self.emptyText([day], now: now), day.timeIntervalSince(now) < 30 * 3_600 else { return }
        let mark = day.localDay, d = UserDefaults.standard
        guard d.string(forKey: "HMStudioEmptyTold") != mark else { return }
        d.set(mark, forKey: "HMStudioEmptyTold")
        MacNotifier.shared.studio(title: "No Short scheduled yet", text: text + (rows.contains { $0.state == .ready } ? " One is ready and waits for your Yes." : ""))
    }

    nonisolated static func emptyText(_ days: [Date], now: Date = .now, calendar: Calendar = .current) -> String? {
        guard !days.isEmpty else { return nil }
        let names = days.map { d in
            calendar.isDate(d, inSameDayAs: now) ? "today" : calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate(d, inSameDayAs: $0) } == true ? "tomorrow"
                : d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        }
        return "Nothing is scheduled for \(names.formatted(.list(type: .and))) yet."
    }

    /// The owner's own video: checked, its app icon added for the end card, then finished.
    func makeOwn(app: String, title: String, file: URL, aiMade: Bool) async -> Bool {
        await act("Checking the video…") { e in
            let s = try await e.own(app: app, title: title, file: file, aiMade: aiMade)
            await self.addIcon(s.id, e)
            self.short = try await e.useClips(s.id, s.clips.compactMap { $0?.picture })
        }
    }

    // MARK: The link on the channel

    static let linkTag = "youtube"
    /// The App Store link whose downloads Apple counts under "youtube". Nil while the app's number or the provider token,
    /// by which Apple knows whose campaign it is, isn't known.
    static func channelLink(_ app: String, _ model: AppModel) -> String? {
        guard let token = UserDefaults.standard.string(forKey: Outreach.providerKey), !token.isEmpty, let id = CppCardFormatting.appID(for: app, model: model), id.allSatisfy(\.isNumber) else { return nil }
        return "https://apps.apple.com/app/id\(id)?pt=\(token)&ct=\(linkTag)&mt=8"
    }

    struct LinkCount: Equatable, Identifiable { var id: String { app }; var app: String; var installs: Int; var views: Int; var until: String? }
    /// What the store's detailed report says about that link, when a connection brings it. Never split by Short.
    static func linkCounts(_ found: [StoredEvent]) -> [LinkCount] {
        found.compactMap { e in
            guard let app = e.app, let row = (e.payload[path: "rows"]?.array ?? []).first(where: { $0[path: "ct"]?.string == linkTag }),
                  let installs = row[path: "installs"]?.number.map({ Int($0) }) else { return nil }
            return LinkCount(app: ComingSoon.shortName(app), installs: installs, views: row[path: "page_views"]?.number.map { Int($0) } ?? 0, until: e.payload[path: "to"]?.string)
        }.sorted { $0.app < $1.app }
    }
}

/// Under "Coming up": days of the plan without a Short, and Shorts that were scheduled elsewhere.
struct StudioChannelComing: View {
    let studio: StudioModel
    var body: some View {
        ForEach(studio.elsewhere.filter { !$0.isPublic }.sorted { ($0.publicAt ?? .distantFuture) < ($1.publicAt ?? .distantFuture) }.prefix(20)) { s in
            StudioOtherRow(short: s, text: s.publicAt.map { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) } ?? "Scheduled")
        }
    }
}

struct StudioEmptyDays: View {
    let studio: StudioModel
    var body: some View {
        if let t = StudioModel.emptyText(studio.emptyDays) {
            Label(t, systemImage: "calendar.badge.exclamationmark").font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("studio.emptyDays")
        }
    }
}

/// A Short that wasn't made in Studio: it opens on YouTube and nothing else.
struct StudioOtherRow: View {
    let short: ChannelShort, text: String
    var body: some View {
        Button { NSWorkspace.shared.open(URL(string: short.isPublic ? "https://www.youtube.com/shorts/\(short.id)" : "https://studio.youtube.com/video/\(short.id)/edit")!) } label: {
            HStack {
                Text(short.title).lineLimit(1)
                Image(systemName: "arrow.up.right.square").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                Spacer(); Text(text).foregroundStyle(.secondary)
            }.contentShape(.rect)
        }.buttonStyle(.plain).help("Not made in Studio. Opens on YouTube.").accessibilityHint("Opens on YouTube")
    }
}

/// Under "How they did": the channel's other Shorts, the link's installs, and what worked.
struct StudioChannelResults: View {
    let studio: StudioModel
    @State private var all = false
    var body: some View {
        let others = studio.elsewhere.filter(\.isPublic).sorted { ($0.publicAt ?? .distantPast) > ($1.publicAt ?? .distantPast) }
        if !others.isEmpty {
            Text("Also on your channel").font(.callout).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(all ? others : Array(others.prefix(5))) { s in StudioOtherRow(short: s, text: s.views.map { "\($0.formatted()) view\($0 == 1 ? "" : "s")" } ?? "No number yet") }
            if others.count > 5 { Button(all ? "Show fewer" : "Show all \(others.count)") { all.toggle() }.controlSize(.small) }
        }
        let links = StudioModel.linkCounts(AppDelegate.model?.snapshots("store.campaigns") ?? [])
        ForEach(links) { l in
            Text("\(l.app): \(l.installs) install\(l.installs == 1 ? "" : "s") and \(l.views) store visit\(l.views == 1 ? "" : "s") from your channel link\(l.until.map { ", up to \($0)" } ?? "")").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        StudioLearned(rows: studio.rows)
    }
}

/// What the owner's best Shorts have in common, once there are enough of them.
struct StudioLearned: View {
    let rows: [ShortRow]
    var body: some View {
        let n = StudioLearning.counted(rows).count, found = StudioLearning.findings(rows)
        if n > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("What works").font(.callout.weight(.semibold))
                if n < StudioLearning.needed { Text("Shown from \(StudioLearning.needed) public Shorts with at least \(StudioLearning.leastViews) views each. So far: \(n).").foregroundStyle(.secondary) }
                else if found.isEmpty { Text("Nothing stands out among \(n) Shorts yet.").foregroundStyle(.secondary) }
                ForEach(found, id: \.text) { Text($0.text).fixedSize(horizontal: false, vertical: true) }
                if !found.isEmpty { Text("A hint, not proof: other things differed too.").font(.footnote).foregroundStyle(.secondary) }
            }.font(.callout).padding(.top, 4).accessibilityIdentifier("studio.learned")
        }
    }
}

// MARK: One scheduled Short

/// The two things left to do for a Short that is on YouTube.
struct StudioAfter: View {
    let studio: StudioModel, short: Short
    @State private var editing = false
    @State private var allowing = false
    var body: some View {
        if short.related != true {
            HStack(alignment: .firstTextBaseline) {
                Label("Set a related video in YouTube Studio, so viewers have somewhere to go next. YouTube lets no app do it.", systemImage: "link").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Done with it") { Task { await studio.act(nil) { _ = try await $0.relatedDone(short.id) } } }.controlSize(.small).accessibilityIdentifier("studio.related")
            }
        }
        if short.state == .scheduled {
            HStack {
                if studio.mayChange {
                    Button(short.held == true ? "Schedule it again" : "Change time or text") { editing = true }.accessibilityIdentifier("studio.reschedule")
                    if short.held != true {
                        ConfirmButton(title: "Take off the schedule", question: "Take “\(short.title)” off the schedule?", detail: "It stays on YouTube, private and without a time. You can schedule it again here.") {
                            Task { await studio.act("Asking YouTube…") { _ = try await $0.unschedule(short.id) }; await studio.readChannel() }
                        }
                    }
                } else { Button("Let Studio change it") { allowing = true }.accessibilityIdentifier("studio.allowChanges") }
            }
            .disabled(studio.busy != nil)
            .sheet(isPresented: $editing) { StudioReschedule(studio: studio, short: short) }
            .sheet(isPresented: $allowing, onDismiss: { Task { await studio.readChannel() } }) { StudioYouTubeSheet(studio: studio, guided: true, changes: true) }
        }
    }
}

private struct StudioReschedule: View {
    let studio: StudioModel, short: Short
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var about = ""
    @State private var time = Date.now
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change it on YouTube").font(.title2.weight(.semibold))
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).input(.text(100), $title)
            TextField("Description", text: $about, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(3...8)
            DatePicker("Goes public", selection: $time, in: Date.now.addingTimeInterval(StudioRules.leadTime)...)
            if let m = studio.message { Text(m).font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if studio.busy != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Yes, change it") {
                    Task { if await studio.act("Asking YouTube…", { _ = try await $0.reschedule(short.id, at: time, title: title, about: about) }) { await studio.readChannel(); dismiss() } }
                }.buttonStyle(.pillProminent).disabled(studio.busy != nil).accessibilityIdentifier("studio.reschedule.yes")
            }
        }
        .padding(22).frame(width: 520).buttonStyle(.pill)
        .onAppear { studio.message = nil; title = short.title; about = short.about; time = short.publicAt ?? StudioPrefs.settings().plan?.next(after: .now, taken: studio.rows.compactMap(\.publicAt)) ?? Date.now.addingTimeInterval(86_400) }
    }
}

// MARK: The owner's own video

struct StudioOwnSheet: View {
    let studio: StudioModel, apps: [String]
    @State var app: String
    @State private var title = ""
    @State private var ai = false
    @State private var file: URL?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Use your own video").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("Studio adds captions of what you say, evens out the sound, adds the end card and schedules it. A wide video is cut to fill the upright picture.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(file == nil ? "Choose video" : "Choose another") { if let f = StudioModel.pickFile([.mpeg4Movie, .quickTimeMovie], "Choose your video (at most 2 minutes 57 seconds)") { file = f } }
                Text(file?.lastPathComponent ?? "MP4 or MOV, at most 2 minutes 57 seconds").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if apps.isEmpty { TextField("App name", text: $app).textFieldStyle(.roundedBorder).input(.name, $app) } else {
                Picker("App", selection: $app) { if !apps.contains(app) { Text("Choose").tag(app) }; ForEach(apps, id: \.self) { Text($0).tag($0) } }.fixedSize()
            }
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).input(.text(100), $title)
            Toggle("It shows realistic people or scenes made or changed with AI", isOn: $ai).accessibilityIdentifier("studio.own.ai")
            Text("YouTube asks for this mark. Ordinary filming and screen recordings don't need it.").font(.footnote).foregroundStyle(.secondary)
            if let m = studio.message { Text(m).font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if let b = studio.busy { ProgressView().controlSize(.small); Text(b).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Make this Short") { Task { if let file, await studio.makeOwn(app: app, title: title, file: file, aiMade: ai) { dismiss() } } }
                    .buttonStyle(.pillProminent).disabled(file == nil || app.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty || studio.busy != nil).accessibilityIdentifier("studio.own.make")
            }
        }
        .padding(22).frame(width: 540).buttonStyle(.pill).onAppear { studio.message = nil }
    }
}

/// The captions of an own video, as one text.
struct StudioWordsEdit: View {
    let studio: StudioModel, short: Short
    let done: () -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What is said").font(.title2.weight(.semibold))
            Text("Correct what was heard wrong. The captions follow these words; without any there are no captions.").foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body).frame(height: 220).scrollContentBackground(.hidden).padding(6)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.35))).accessibilityLabel("What is said")
            if let m = studio.message { Text(m).font(.callout).foregroundStyle(Brand.caution) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use these words") { Task { if await studio.act(nil, { _ = try await $0.setWords(short.id, text) }) { dismiss(); done() } } }.buttonStyle(.pillProminent)
            }
        }
        .padding(22).frame(width: 560).buttonStyle(.pill).onAppear { studio.message = nil; text = short.lines.first?.text ?? "" }
    }
}

/// Settings → Studio → YouTube: the App Store link to put on the channel, one per app.
struct StudioLinkRows: View {
    let model: AppModel
    @State private var copied: String?
    @State private var typed = ""
    @AppStorage(Outreach.providerKey) private var provider = ""
    var body: some View {
        if provider.isEmpty { 
            LabeledContent {
                TextField("Provider token", text: $typed, prompt: Text("Provider token")).textFieldStyle(.roundedBorder).frame(width: 160).input(.short, $typed).labelsHidden()
                Button("Save") { provider = typed.filter(\.isNumber) }.disabled(typed.filter(\.isNumber).isEmpty)
            } label: {
                Text("App Store link for your channel")
                Text("Counts the installs from your channel. Apple needs your provider token for it: App Store Connect → Analytics → Campaign links.")
            }
        }
        let links = StudioModel.apps(model).compactMap { a in StudioModel.channelLink(a, model).map { (app: a, link: $0) } }
        ForEach(links, id: \.app) { l in
            LabeledContent {
                Button(copied == l.app ? "Copied" : "Copy link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(l.link, forType: .string); copied = l.app }
            } label: {
                Text("Channel link for \(l.app)")
                if l.app == links.first?.app { Text("Put it on your YouTube channel. Apple then counts its installs under “\(StudioModel.linkTag)” in App Analytics, from five first-time downloads on.") }
            }
        }
    }
}
