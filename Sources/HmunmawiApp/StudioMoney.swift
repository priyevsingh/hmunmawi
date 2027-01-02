import AppKit
import HmunmawiCore
import HmunmawiStudio
import IOKit

/// Paid videos with the owner's own key: the protected record, the saved keys and the two built-in services. Nothing here
/// runs, and nothing is read, until the owner picked "With my key" in Studio settings.
enum StudioMoney {
    /// One item in the app's own Keychain area, read without ever asking.
    struct Record: StudioRecordStore {
        static let area = "studio-record"
        func read() throws -> Data? {
            switch KeychainSecretStore().readState(plugin: Self.area, name: "record") {
            case .missing: return nil
            case .value(let s): return Data(s.utf8)
            case .unreadable, .failed: throw StudioError("The Keychain can't be read.")
            }
        }
        func write(_ data: Data) throws { try KeychainSecretStore().setSecret(String(decoding: data, as: UTF8.self), plugin: Self.area, name: "record") }
    }

    /// This Mac and the volume its data is on: a record moved to another one doesn't count.
    static let place: StudioLedger.Place? = {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let mac = IORegistryEntryCreateCFProperty(entry, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              let volume = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString else { return nil }
        return .init(mac: mac, volume: volume)
    }()

    static let ledger = StudioLedger(store: Record(), seal: { AppModel.trustKey(KeychainSecretStore()) }, place: { place }, changed: { text in
        Task { @MainActor in MacNotifier.shared.studio(title: "Paid videos", text: text) }
    })

    // MARK: Keys

    static let keyArea = "studio-key"
    static func savedKey(_ s: StudioServiceID) -> String? { (try? KeychainSecretStore().peekSecret(plugin: keyArea, name: s.rawValue)) ?? nil }
    /// The Gemini key of Settings → General, whoever may use it.
    static func generalKey() -> String? { (try? KeychainSecretStore().peekSecret(plugin: "ai", name: "gemini")) ?? nil }

    /// Studio's own key; the one from General only after the owner agreed.
    static func key(_ s: StudioServiceID) async -> String? {
        if let own = savedKey(s) { return own }
        guard s == .gemini, await ledger.state().generalKey else { return nil }
        return generalKey()
    }

    /// Checked with the service first (free), then kept in the Keychain and nowhere else.
    static func save(_ key: String, for s: StudioServiceID) async -> String? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (10...400).contains(key.count), key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return "That doesn't look like a key." }
        if let why = await service(s).check(key: key) { return why }
        return await Task.detached { do { try KeychainSecretStore().setSecret(key, plugin: keyArea, name: s.rawValue); return nil } catch { return "The key can't be saved in your Keychain." } }.value
    }
    static func removeKey(_ s: StudioServiceID) { KeychainSecretStore().deleteSecret(plugin: keyArea, name: s.rawValue) }

    // MARK: Services

    private static let web = StudioWeb()
    private static let gemini = GeminiService(wire: web), fal = FalService(wire: web)
    static func service(_ s: StudioServiceID) -> any StudioService { s == .gemini ? gemini : fal }

    static let texts: StudioSites? = BundledFile.url("studio-sites.json").flatMap { try? StudioSites(data: Data(contentsOf: $0)) }

    static func paying() -> StudioPaying {
        StudioPaying(ledger: ledger, service: { service($0) }, key: { await key($0) }, chosen: { StudioPrefs.withKey ? StudioPrefs.service : nil },
                     text: { s, n in n == PaidRun.picture ? texts?.picture(s) : texts?.clip(s, n) }, presenter: { StudioPrefs.presenter })
    }

    /// Up to this much for one Short: a picture and its clips.
    static func whole(_ s: StudioServiceID, clips: Int = Short.clipCount) -> MicroUSD { let p = StudioPrices.of(s); return p.picture + p.clip * MicroUSD(clips) }
}

extension StudioPrefs {
    /// Videos are made with the owner's own key instead of on a website.
    static var withKey: Bool { UserDefaults.standard.string(forKey: "HMStudioWay") == "key" }
    static var service: StudioServiceID? { UserDefaults.standard.string(forKey: "HMStudioService").flatMap(StudioServiceID.init) }
    /// Paid results are still at the service: the only thing that is looked at while Studio is off.
    static var openRuns: Bool { UserDefaults.standard.bool(forKey: "HMStudioOpenRuns") }
    /// The free credit a month the owner typed, in dollars. Only for the estimate.
    static var freeCredit: MicroUSD? { UserDefaults.standard.string(forKey: "HMStudioFreeCredit").flatMap { MicroUSD(typed: $0) } }
    /// Ideas the app already took by itself.
    static var usedIdeas: [String] { UserDefaults.standard.stringArray(forKey: "HMStudioUsedIdeas") ?? [] }
}

extension StudioModel {
    /// Called by the app's existing clock, once a minute. Looks only every ten minutes, and only while "Make Shorts by
    /// itself" can do anything at all.
    func minute(_ now: Date, _ model: AppModel) {
        guard StudioPrefs.isOn, StudioPrefs.withKey, money.byItself, money.auto == nil, !StudioPrefs.days.isEmpty, !picking,
              Int(now.timeIntervalSince1970 / 60) % 10 == 3 else { return }
        Task { await pickByItself(model) }
    }

    /// Picks today's idea, writes the words and starts. From there on the engine goes on by itself, up to Watch.
    func pickByItself(_ model: AppModel) async {
        guard !picking else { return }
        picking = true; defer { picking = false }
        guard let e = try? await ready(), await e.mayStartByItself() else { return }
        let used = StudioPrefs.usedIdeas
        func name(_ t: StudioTopic) -> String { "\(t.app)|\(t.text)".lowercased() }
        guard let idea = ideas(model).first(where: { !$0.app.isEmpty && !used.contains(name($0)) }) else { return }
        UserDefaults.standard.set(Array((used + [name(idea)]).suffix(300)), forKey: "HMStudioUsedIdeas")   // never the same idea twice, also after a failure
        let place = look("", app: idea.app), kind = kind(app: idea.app, topic: idea.text)
        guard let id = try? await e.pickByItself(app: idea.app, topic: idea.text, look: place, kind: kind).id else { return }
        dropTopic(app: idea.app, text: idea.text)
        do {
            _ = try await e.setScript(id, try await Self.write(app: idea.app, topic: idea.text, look: place, kind: kind, mayPay: true))
            await addIcon(id, e)
            _ = try await e.make(id)
            if await !e.goOn(id) { tell(id, "Your Short needs you", "Open Studio to carry on.") }
        } catch { tell(id, "Your Short needs you", Self.plain(error)) }
        await refresh()
    }

    // MARK: Only the owner's own buttons

    /// The owner's click on a paid button. Only the page's button calls this.
    func pay(_ o: PaidOffer) async {
        offers = PaidOffers()
        await act("Starting…") { e in self.short = try await e.pay(o.id) }
    }

    /// "I looked at it again" beside a paid button.
    func looked(_ o: PaidOffer) async { await act { e in try await e.looked(o.id) } }

    /// Runs one change of the protected record and shows why it didn't work, if so.
    @discardableResult
    func record(_ step: @escaping @Sendable (StudioLedger) async throws -> Void) async -> Bool {
        message = nil
        do { try await step(StudioMoney.ledger); await readMoney(); await refresh(); return true } catch { message = Self.plain(error); await readMoney(); return false }
    }

    func readMoney() async {
        guard StudioPrefs.withKey || UserDefaults.standard.bool(forKey: "HMStudioRecord") else { return }
        let now = await StudioMoney.ledger.state()
        guard StudioPrefs.isOn else { return }   // switched off meanwhile: nothing is kept
        if !now.needsConfirming, !UserDefaults.standard.bool(forKey: "HMStudioRecord") { UserDefaults.standard.set(true, forKey: "HMStudioRecord") }
        if now != money { money = now }
        let has = await Task.detached { Set(StudioServiceID.allCases.filter { StudioMoney.savedKey($0) != nil }) }.value
        guard StudioPrefs.isOn else { return }
        if has != keys { keys = has }
        checkSetup()
    }

    /// Everything a paid Short needs is set.
    var keyReady: Bool {
        guard StudioPrefs.withKey, let s = StudioPrefs.service else { return false }
        return !money.needsConfirming && (keys.contains(s) || (s == .gemini && money.generalKey))
    }

    /// What the free credit has left, by what Studio itself spent.
    var creditLeft: MicroUSD? { StudioPrefs.freeCredit.map { max(0, $0 - money.spent) } }
}
