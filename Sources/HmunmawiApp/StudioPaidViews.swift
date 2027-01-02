import HmunmawiCore
import HmunmawiStudio
import SwiftUI

/// The Make step with the owner's own key: one button at a time, each with the most it can cost.
struct StudioPaidStep: View {
    let studio: StudioModel, short: Short
    let words: () -> Void

    private var isPicture: Bool { short.state == .picture }
    private var offer: PaidOffer? { studio.offers.main }

    var body: some View {
        if short.isMaking { making } else if isPicture, short.picture != nil { look } else { start }
        if let p = studio.offers.problem {
            Label(p, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Brand.caution).fixedSize(horizontal: false, vertical: true)
            StudioSettingsButton(title: "Open Studio settings")
        }
    }

    @ViewBuilder private var making: some View {
        let here = short.clipsArrived, all = short.clips.count
        StudioTitle(text: isPicture ? "Making the picture" : short.redo.map { "Making clip \($0 + 1) again" } ?? "Making your video",
                    sub: short.note ?? (isPicture ? "This takes a minute or so." : "This takes a few minutes. You can close this page. Your Mac tells you when it's ready."))   // a note says what it waits for
        if !isPicture, short.redo == nil { Text("\(here) of \(all) clips are here").font(.headline) }
        if short.note == nil { ProgressView().controlSize(.small).accessibilityLabel("Being made") }
        StudioStop(studio: studio, id: short.id)
    }

    @ViewBuilder private var look: some View {
        StudioTitle(text: "Does your presenter look right?", sub: "Check the face, hands, outfit and place. After your yes the clips are made and the Short is finished by itself.")
        StudioPaidWords(studio: studio)
        HStack {
            StudioPayButton(studio: studio, title: "Yes, make the video", offer: offer, main: true)
            if let o = studio.offers.another { StudioPayButton(studio: studio, title: "Try another", offer: o) }
            Button("Change the words", action: words)
            StudioStop(studio: studio, id: short.id)
        }
    }

    @ViewBuilder private var start: some View {
        let n = short.clipsMissing.count
        StudioTitle(text: isPicture ? "Make the picture" : short.redo.map { "Make clip \($0 + 1) again" } ?? (n == short.clips.count ? "Now the video" : "\(n) clip\(n == 1 ? " is" : "s are") missing"),
                    sub: isPicture ? "Your presenter in the place and outfit of this Short. You see it before the video is made." : "Made from the picture you chose, then finished by itself.")
        StudioPaidWords(studio: studio)
        HStack {
            StudioPayButton(studio: studio, title: isPicture ? "Make the picture" : "Make \(n == 1 ? "it" : "them")", offer: offer, main: true)
            if isPicture { Button("Change the words", action: words) }
            StudioKeepOld(studio: studio, short: short)
            StudioStop(studio: studio, id: short.id)
        }
    }
}

/// Above every paid button: the words it pays for, and a stop when something changed since the owner last looked.
struct StudioPaidWords: View {
    let studio: StudioModel
    var body: some View {
        if let o = studio.offers.main {
            VStack(alignment: .leading, spacing: 4) {
                Text("What the presenter says").font(.callout.weight(.semibold))
                ForEach(o.words, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            if studio.offers.changed {
                Label(StudioEngine.changedText, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.caution)
                Button("I looked at it again") { Task { await studio.looked(o) } }.disabled(studio.busy != nil).accessibilityIdentifier("studio.lookedPaid")
            }
        }
    }
}

/// While one clip is made again the old one is still there.
struct StudioKeepOld: View {
    let studio: StudioModel, short: Short
    var body: some View {
        if short.kept != nil, !short.isMaking { Button("Keep the old one") { Task { await studio.act { _ = try await $0.keepOld(short.id) } } }.disabled(studio.busy != nil).accessibilityIdentifier("studio.keepOld") }
    }
}

/// A button that spends money always says how much at most.
struct StudioPayButton: View {
    let studio: StudioModel, title: String
    let offer: PaidOffer?
    var main = false
    var body: some View {
        let b = Button(offer.map { "\(title) · up to \($0.price.dollars)" } ?? title) { if let offer { Task { await studio.pay(offer) } } }
            .disabled(offer == nil || studio.offers.changed || studio.busy != nil || (main && studio.offers.problem != nil))
            .accessibilityIdentifier(main ? "studio.pay" : "studio.payAnother")
        if main { b.buttonStyle(.pillProminent) } else { b }
    }
}

/// The app's own Short whose folder or row is gone: it still counts as open until the owner stops it.
struct StudioLostAuto: View {
    let studio: StudioModel
    var body: some View {
        if let a = studio.money.auto, !studio.rows.contains(where: { $0.id == a.id }) {
            HStack { Text(a.title).lineLimit(1); Spacer(); Text("Folder not found").foregroundStyle(Brand.caution) }
            HStack { Button("Find folder") { Task { await studio.findFolder() } }; StudioStop(studio: studio, id: a.id) }.controlSize(.small)
        }
    }
}

// MARK: Settings

/// Settings → Studio while videos are made with the owner's own key.
struct StudioKeyRows: View {
    let studio: StudioModel
    @AppStorage("HMStudioService") private var service = ""
    @State private var key = ""
    @State private var checking = false
    @State private var problem: String?

    private static var priceDay: String { (try? Date(StudioPrices.date, strategy: .iso8601.year().month().day()))?.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt)) ?? StudioPrices.date }
    private var picked: StudioServiceID? { StudioServiceID(rawValue: service) }

    var body: some View {
        Picker(selection: $service) {
            if picked == nil { Text("Choose").tag("") }
            ForEach(StudioServiceID.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
        } label: {
            Text("Video service")
            Text(picked.map { s in let p = StudioPrices.of(s); return "A Short costs up to \(StudioMoney.whole(s).dollars): the picture \(p.picture.dollars), each of \(Short.clipCount) clips \(p.clip.dollars). Prices of \(Self.priceDay)." }
                 ?? "Your key and your account there. The price is shown before every step.")
        }
        .onChange(of: service) { key = ""; problem = nil; studio.settingsChanged(); Task { await studio.refresh() } }
        if let s = picked {
            LabeledContent {
                if studio.keys.contains(s) {
                    HStack { Text("Saved").foregroundStyle(Brand.good); Button("Remove") { Task { await Task.detached { StudioMoney.removeKey(s) }.value; await studio.readMoney(); await studio.refresh() } } }
                } else {
                    HStack {
                        SecureField("", text: $key, prompt: Text("Paste it here")).frame(width: 220).accessibilityLabel("Key for \(s.name)")
                        Button(checking ? "Checking…" : "Check and save") { save(s) }.disabled(checking || key.isEmpty)
                    }
                }
            } label: {
                Text("Your key")
                Link("Get a key at \(s.name)", destination: s.keyPage)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(Brand.caution) }
            if s == .gemini, !studio.keys.contains(s), AISettings.shared.provider == .gemini, AISettings.shared.hasKey, !studio.money.needsConfirming {
                Toggle(isOn: Binding(get: { studio.money.generalKey }, set: { on in Task { await studio.record { try await $0.setGeneralKey(on) } } })) {
                    Text("Use the Gemini key from Settings → General")
                    Text("It then also pays for videos, inside the limit below.")
                }
            }
        }
    }

    private func save(_ s: StudioServiceID) {
        let typed = key; key = ""; checking = true; problem = nil
        Task { problem = await StudioMoney.save(typed, for: s); checking = false; await studio.readMoney(); await studio.refresh() }
    }
}

/// The limit, what was spent, and the switch. Everything here lives in the protected record.
struct StudioSpending: View {
    let studio: StudioModel
    @State private var limit = ""
    @State private var already = "0"
    @State private var asking = false
    @State private var connecting = false
    @AppStorage("HMStudioFreeCredit") private var credit = ""
    @AppStorage("HMStudioService") private var service = ""

    private var money: StudioLedger.State { studio.money }

    var body: some View {
        Section {
            if money.needsConfirming { confirm } else { normal }
            if money.needsDate { LabeledContent(money.stopped ?? "") { Button("The date is right now") { Task { await studio.record { try await $0.confirmDate() } } } } }
        } header: { Text("Spending") } footer: {
            Text("Hmunmawi counts the highest price before each step and stops at your limit. It never adds credit or a payment method. Your service's own limit is the second stop; set it there too.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .task(id: money.limit) { limit = Self.plain(money.limit) }
        .confirmationDialog("First set a limit at the service itself", isPresented: $asking) {
            Button("I did, turn it on") { Task { await studio.record { try await $0.setByItself(true) } } }
            if let s = StudioServiceID(rawValue: service) { Button("Open \(s.name)") { _ = StudioModel.browse(s.limitPage) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(service == StudioServiceID.fal.rawValue ? "Keep only a small prepaid balance there and leave automatic top-up off. Hmunmawi then makes one Short a day at most, pays for it inside your monthly limit, and waits for your yes before anything is uploaded."
                 : "Set a monthly spend cap for your project there. Google says it can take about 10 minutes to work. Hmunmawi then makes one Short a day at most, pays for it inside your monthly limit, and waits for your yes before anything is uploaded.")
        }
        .sheet(isPresented: $connecting) { StudioYouTubeSheet(studio: studio) }
    }

    @ViewBuilder private var confirm: some View {
        if let why = money.stopped { Text(why).font(.callout).fixedSize(horizontal: false, vertical: true) }
        LabeledContent("Most to spend in a month, in dollars") { field($limit, "Monthly limit") }
        LabeledContent { field($already, "Spent this month") } label: { Text("Already spent this month, in dollars"); Text("0 if you never paid for a video here.") }
        HStack { Spacer(); Button("Confirm") { if let l = MicroUSD(typed: limit), let a = MicroUSD(typed: already) { Task { await studio.record { try await $0.confirm(limit: l, spent: a) } } } }
            .disabled(MicroUSD(typed: limit) == nil || MicroUSD(typed: already) == nil).accessibilityIdentifier("studio.confirmLimit") }
    }

    @ViewBuilder private var normal: some View {
        LabeledContent {
            HStack { field($limit, "Monthly limit"); Button("Save") { if let l = MicroUSD(typed: limit) { Task { await studio.record { try await $0.setLimit(l) } } } }.controlSize(.small).disabled(MicroUSD(typed: limit) == nil || MicroUSD(typed: limit) == money.limit) }
        } label: { Text("Most to spend in a month, in dollars"); Text("\(money.spent.dollars) of \(money.limit.dollars) counted this month.") }
        if let s = StudioServiceID(rawValue: service) { LabeledContent { Link("Open \(s.name)", destination: s.limitPage) } label: { Text("The service's own limit"); Text(s == .gemini ? "A spend cap for your project. Google calls it experimental." : "A small prepaid balance, automatic top-up off.") } }
        LabeledContent { field($credit, "Free credit a month", prompt: "none") } label: {
            Text("Free credit a month, in dollars")
            Text(studio.creditLeft.map { "About \($0.dollars) left, an estimate from what Studio spent." } ?? "If your account there includes some. Only for the estimate.")
        }
        if StudioPrefs.days.isEmpty {
            LabeledContent { Button("Connect YouTube") { connecting = true } } label: { Text("Make Shorts by itself"); Text("Needs the days and time your Shorts go public.") }
        } else {
            Toggle(isOn: Binding(get: { money.byItself }, set: { on in if on { asking = true } else { Task { await studio.record { try await $0.setByItself(false) } } } })) {
                Text("Make Shorts by itself")
                Text("When a posting time in the next 7 days has no Short: one a day at most, up to Watch. Uploading always waits for your yes.")
            }
            .accessibilityIdentifier("studio.byItself")
        }
    }

    private func field(_ text: Binding<String>, _ label: String, prompt: String = "") -> some View {
        TextField("", text: text, prompt: Text(prompt)).multilineTextAlignment(.trailing).frame(width: 90).accessibilityLabel(label)
    }
    static func plain(_ m: MicroUSD) -> String { m % 1_000_000 == 0 ? "\(m / 1_000_000)" : String(m.dollars.dropFirst()) }
}
