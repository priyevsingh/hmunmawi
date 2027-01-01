import CryptoKit
import Foundation

/// Money in whole millionths of a US dollar, so nothing is ever rounded away.
public typealias MicroUSD = Int64

public extension MicroUSD {
    /// "$0.60". Always rounded up to the cent: a price is never shown too low.
    var dollars: String { let cents = (Swift.max(0, self) + 9_999) / 10_000; return "$\(cents / 100).\(String(format: "%02d", cents % 100))" }
    /// What an owner typed, for example "10" or "7.50". Nil when it isn't an amount between 0 and 1,000.
    init?(typed: String) {
        let t = typed.trimmingCharacters(in: CharacterSet(charactersIn: " $")).replacingOccurrences(of: ",", with: ".")
        guard t.wholeMatch(of: /[0-9]{1,4}(\.[0-9]{1,2})?/) != nil, let d = Decimal(string: t, locale: Locale(identifier: "en_US_POSIX")), d <= 1_000 else { return nil }
        self = NSDecimalNumber(decimal: d * 1_000_000).int64Value
    }
}

/// One paid run: a picture (part -1) or a clip (from 0).
public struct PaidRun: Codable, Sendable, Equatable {
    public static let picture = -1
    public var key: String
    public var short: String
    public var part: Int
    public var service: StudioServiceID
    /// The highest price it was agreed for; counted in full until nothing was bought for sure.
    public var price: MicroUSD
    /// The month its cost belongs to, "2027-01".
    public var month: String
    /// Written before the call. With it and without an id, the run "may have happened".
    public var started: Date?
    /// The service's own id. With it the result is only collected, never paid again.
    public var id: String?
    public init(key: String = UUID().uuidString.lowercased(), short: String, part: Int, service: StudioServiceID, price: MicroUSD, month: String = "") {
        self.key = key; self.short = short; self.part = part; self.service = service; self.price = price; self.month = month
    }
    /// Its key names a file, its id becomes part of an address.
    var isSane: Bool {
        UUID(uuidString: key) != nil && (-1..<20).contains(part) && price >= 0 && price <= 1_000_000_000 && month.count <= 7 && short.count <= 64 && (id.map(StudioWork.isID) ?? true)
    }
}

/// The protected record: the switch, the limit, what was spent, the open paid runs and the one automatic Short.
struct StudioRecord: Codable, Equatable, Sendable {
    struct Auto: Codable, Equatable, Sendable {
        var id: String, title: String
        /// Pictures and clips that were started once; a second try always needs the owner's click.
        var started: [Int] = []
        /// Its click-free runs are over for good.
        var ended = false
    }
    var mac: String, volume: String
    var byItself = false
    var limit: MicroUSD
    var spent: [String: MicroUSD] = [:]
    var runs: [PaidRun] = []
    var auto: Auto?
    var lastDay: String?
    var generalKey = false
}

/// Where the record is kept (the app: one Keychain item).
public protocol StudioRecordStore: Sendable {
    /// Nil: there is none. Throws when it is there and can't be read.
    func read() throws -> Data?
    func write(_ data: Data) throws
}

/// The owner's money rules. Every paid run passes through here first: reserved, noted before the call, counted after it.
/// The record is read and checked again before every step, so a changed, removed or older one stops all paid runs at once.
public actor StudioLedger {
    public struct Place: Sendable, Equatable {
        public var mac: String, volume: String
        public init(mac: String, volume: String) { self.mac = mac; self.volume = volume }
    }

    /// What the page, the settings and `studio-cost` show.
    public struct State: Sendable, Equatable {
        /// Why nothing paid can start, in plain words; nil when it can.
        public var stopped: String?
        /// The owner has to confirm the limit and this month's cost.
        public var needsConfirming = true
        /// The Mac's date lies before the last month something was paid in.
        public var needsDate = false
        public var limit: MicroUSD = StudioLedger.firstLimit
        /// Counted this month, open runs included.
        public var spent: MicroUSD = 0
        public var byItself = false
        public var generalKey = false
        public var auto: Auto?
        public var left: MicroUSD { max(0, limit - spent) }
        public init() {}
    }
    /// The one Short the app works on by itself.
    public struct Auto: Sendable, Equatable { public var id: String, title: String, ended: Bool }

    public static let firstLimit: MicroUSD = 10_000_000
    public static let confirmText = "Confirm your monthly limit in Studio settings before anything is paid."
    static let changedText = "The protected record of what was spent is missing or was changed, so nothing is paid until you confirm your limit and this month's cost in Studio settings."
    static let movedText = "This Mac or its disk is another one than before, so nothing is paid until you confirm your limit and this month's cost in Studio settings."
    static let noKeyText = "The app's own signing key can't be read right now, so nothing can be paid."
    static let dateText = "Your Mac's date lies before the last month something was paid in. Check the date, then confirm it in Studio settings."

    private let store: any StudioRecordStore
    private let seal: @Sendable () -> SymmetricKey?
    private let place: @Sendable () -> Place?
    private let now: @Sendable () -> Date
    /// Told in plain words whenever the switch or the limit changes, whoever changed it.
    private let changed: @Sendable (String) -> Void
    /// What this app wrote or read last. Another valid but older record is not taken.
    private var last: Data?
    private var sealSeen: Data?
    private var broken: String?

    public init(store: any StudioRecordStore, seal: @escaping @Sendable () -> SymmetricKey?, place: @escaping @Sendable () -> Place?,
                now: @escaping @Sendable () -> Date = { .now }, changed: @escaping @Sendable (String) -> Void = { _ in }) {
        self.store = store; self.seal = seal; self.place = place; self.now = now; self.changed = changed
    }

    // MARK: Reading and writing

    private struct Sealed: Codable { var record: Data; var seal: Data }
    private static func code(_ data: Data, _ key: SymmetricKey) -> HMAC<SHA256>.MAC {
        HMAC<SHA256>.authenticationCode(for: Data("hmunmawi-studio-record-1\n".utf8) + data, using: key)
    }

    /// The signed record, whatever Mac it is from; nil when it is missing or not ours.
    private func signed(_ key: SymmetricKey, _ read: Data?? = nil) -> (record: StudioRecord, data: Data)? {
        guard let data = read ?? ((try? store.read()) ?? nil), let s = try? JSONDecoder().decode(Sealed.self, from: data),
              HMAC<SHA256>.isValidAuthenticationCode(s.seal, authenticating: Data("hmunmawi-studio-record-1\n".utf8) + s.record, using: key),
              let r = try? JSONDecoder().decode(StudioRecord.self, from: s.record) else { return nil }
        return (r, data)
    }

    private func key() throws -> SymmetricKey {
        guard let k = seal() else { throw StudioError(Self.noKeyText) }
        let bytes = k.withUnsafeBytes { Data(SHA256.hash(data: Data($0))) }
        if let sealSeen, sealSeen != bytes { broken = Self.changedText }
        sealSeen = bytes
        return k
    }

    /// The record as it may be used for money. Throws why not.
    private func load() throws -> StudioRecord {
        let k = try key()
        if let broken { throw StudioError(broken) }
        let read: Data?
        do { read = try store.read() } catch { throw StudioError("The protected record of what was spent can't be read right now, so nothing can be paid.") }
        if read == nil, last == nil { throw StudioError(Self.confirmText) }   // never set up
        guard let (r, data) = signed(k, .some(read)) else {
            broken = Self.changedText; throw StudioError(Self.changedText)
        }
        if let last, last != data { broken = Self.changedText; throw StudioError(Self.changedText) }
        guard let here = place(), here.mac == r.mac, here.volume == r.volume else { broken = Self.movedText; throw StudioError(Self.movedText) }
        last = data
        return r
    }

    private func write(_ r: StudioRecord) throws {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        let body = try e.encode(r), data = try e.encode(Sealed(record: body, seal: Data(Self.code(body, try key()))))
        if let broken { throw StudioError(broken) }
        do { try store.write(data) } catch { throw StudioError("The record of what was spent can't be saved, so nothing is paid.") }
        last = data
    }

    /// Reads, changes and saves in one go.
    @discardableResult
    private func edit<T>(_ change: (inout StudioRecord) throws -> T) throws -> T {
        var r = try load()
        let before = r, out = try change(&r)
        if r != before { try write(r) }
        return out
    }

    private static func stamp(_ d: Date, _ parts: Int) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = .gmt
        let v = c.dateComponents([.year, .month, .day], from: d)
        return parts == 2 ? String(format: "%04d-%02d", v.year ?? 0, v.month ?? 0) : String(format: "%04d-%02d-%02d", v.year ?? 0, v.month ?? 0, v.day ?? 0)
    }
    private var month: String { Self.stamp(now(), 2) }
    private var day: String { Self.stamp(now(), 3) }

    private func counted(_ r: StudioRecord, _ m: String) -> MicroUSD { (r.spent[m] ?? 0) + r.runs.filter { $0.month == m }.reduce(0) { $0 + $1.price } }
    private func newest(_ r: StudioRecord) -> String { (Array(r.spent.keys) + r.runs.map(\.month)).max() ?? "" }

    public func state() -> State {
        var s = State()
        do {
            let r = try load()
            s.needsConfirming = false; s.limit = r.limit; s.byItself = r.byItself; s.generalKey = r.generalKey
            s.auto = r.auto.map { Auto(id: $0.id, title: $0.title, ended: $0.ended) }
            let last = newest(r)
            s.spent = counted(r, max(last, month))
            if last > month { s.needsDate = true; s.stopped = Self.dateText }
        } catch {
            s.stopped = (error as? StudioError)?.message ?? Self.changedText
            s.needsConfirming = seal() != nil
            // Still listed, so the owner can find and close it.
            if let k = seal(), let r = signed(k)?.record { s.limit = r.limit; s.auto = r.auto.map { Auto(id: $0.id, title: $0.title, ended: true) }; s.spent = counted(r, max(newest(r), month)) }
        }
        return s
    }

    // MARK: Only the owner, only in the app's own windows

    /// "This is my limit, and this is what this month has cost so far." Starts a record, or takes the place of a damaged one.
    public func confirm(limit: MicroUSD, spent: MicroUSD) throws {
        let k = try key()
        guard let here = place() else { throw StudioError("This Mac can't be identified right now, so nothing can be paid.") }
        let old = signed(k)?.record
        var r = StudioRecord(mac: here.mac, volume: here.volume, limit: max(0, limit))
        r.runs = old?.runs ?? []
        for i in r.runs.indices { r.runs[i].month = month }
        r.auto = old?.auto; r.auto?.ended = true
        r.lastDay = old?.lastDay.map { min($0, day) }
        // Never less than what is known to have been counted.
        r.spent[month] = max(0, spent, old?.spent[month] ?? 0)
        broken = nil
        try write(r)
        changed("The monthly limit for paid videos is now \(r.limit.dollars). “Make Shorts by itself” is off.")
    }

    public func confirmDate() throws {
        try edit { r in
            let ahead = r.spent.keys.filter { $0 > month }
            for m in ahead { r.spent[month, default: 0] += r.spent.removeValue(forKey: m) ?? 0 }
            for i in r.runs.indices where r.runs[i].month > month { r.runs[i].month = month }
            if let d = r.lastDay, d > day { r.lastDay = day }
        }
    }

    public func setLimit(_ limit: MicroUSD) throws {
        let old = try load().limit
        guard old != limit else { return }
        try edit { $0.limit = max(0, limit) }
        changed("The monthly limit for paid videos is now \(max(0, limit).dollars).")
    }

    public func setByItself(_ on: Bool) throws {
        guard try load().byItself != on else { return }
        // Off ends the click-free runs of the Short it is working on, also when it is switched on again.
        try edit { $0.byItself = on; if !on { $0.auto?.ended = true } }
        changed(on ? "“Make Shorts by itself” is now on. It may pay for one Short a day, inside your monthly limit." : "“Make Shorts by itself” is now off.")
    }

    public func setGeneralKey(_ may: Bool) throws { try edit { $0.generalKey = may } }

    // MARK: Paid runs

    /// Counts the highest price of all these runs at once, or of none. `free`: without a click, only for the automatic
    /// Short and only for pictures and clips that were never started before.
    public func reserve(_ wanted: [PaidRun], free: Bool) throws -> [PaidRun] {
        try edit { r in
            guard newest(r) <= month else { throw StudioError(Self.dateText) }
            guard !wanted.isEmpty, wanted.allSatisfy({ $0.price > 0 }) else { throw StudioError("There is no price for this service, so it can't be used.") }
            // One picture and the fixed number of clips, each once: a Short never costs more than the price that was named.
            guard wanted.allSatisfy({ $0.part == PaidRun.picture || (0..<Short.clipCount).contains($0.part) }), Set(wanted.map { "\($0.short) \($0.part)" }).count == wanted.count else {
                throw StudioError("A Short has one picture and \(Short.clipCount) clips, nothing else can be paid.")
            }
            guard !wanted.contains(where: { w in r.runs.contains { $0.short == w.short && $0.part == w.part } }) else { throw StudioError("This is being made already.") }
            if free {
                guard r.byItself, let a = r.auto, !a.ended, wanted.allSatisfy({ $0.short == a.id && !a.started.contains($0.part) }) else { throw StudioError("This needs your click.") }
            }
            let total = wanted.reduce(0) { $0 + $1.price }
            guard counted(r, month) + total <= r.limit else {
                throw StudioError("Your monthly limit of \(r.limit.dollars) is reached: \(max(0, r.limit - counted(r, month)).droppedDollars) is left and this costs up to \(total.dollars).")
            }
            let made = wanted.map { var w = $0; w.month = month; w.started = nil; w.id = nil; return w }
            r.runs += made
            if var a = r.auto, a.id == made[0].short { a.started = Set(a.started + made.map(\.part)).sorted(); r.auto = a }
            return made
        }
    }

    /// Right before the call. Throws when it can't be noted, when the limit was lowered since, or when a run without a click
    /// is no longer wanted: then the call must not be made.
    public func start(_ key: String, free: Bool) throws {
        try edit { r in
            guard let i = r.runs.firstIndex(where: { $0.key == key }), r.runs[i].started == nil else { throw StudioError("This is being made already.") }
            guard !free || (r.byItself && r.auto?.id == r.runs[i].short && r.auto?.ended == false) else { throw StudioError("“Make Shorts by itself” was switched off, so the rest needs your click.") }
            guard counted(r, r.runs[i].month) <= r.limit else { throw StudioError("Your monthly limit is now \(r.limit.dollars), so the rest wasn't made.") }
            r.runs[i].started = now()
        }
    }

    public func got(_ key: String, id: String) { _ = try? edit { r in if let i = r.runs.firstIndex(where: { $0.key == key }) { r.runs[i].id = id } } }

    /// Nothing was bought for sure.
    public func release(_ key: String) { _ = try? edit { $0.runs.removeAll { $0.key == key && $0.id == nil } } }

    /// Over, and its cost stays counted. The service's own report can only raise it.
    public func close(_ key: String, reported: MicroUSD? = nil) {
        _ = try? edit { r in
            guard let i = r.runs.firstIndex(where: { $0.key == key }) else { return }
            let run = r.runs.remove(at: i)
            r.spent[run.month, default: 0] += max(run.price, reported ?? 0)
        }
    }

    /// Every open run that can be read, also from a record that no longer allows paying.
    public func openRuns() -> [PaidRun] { seal().flatMap { signed($0)?.record.runs } ?? [] }

    // MARK: The automatic Short

    /// Whether the app may start one today.
    public func mayPick() -> Bool {
        guard let r = try? load(), newest(r) <= month else { return false }
        return r.byItself && r.auto == nil && (r.lastDay ?? "") < day
    }

    public func pick(_ id: String, title: String) throws {
        try edit { r in
            guard r.byItself, r.auto == nil, (r.lastDay ?? "") < day else { throw StudioError("No Short can be started by itself now.") }
            r.auto = .init(id: id, title: String(title.prefix(100))); r.lastDay = day
        }
    }

    /// Which picture or clips may still be made without a click.
    public func freeParts(_ id: String, of parts: [Int]) -> [Int] {
        guard let r = try? load(), r.byItself, let a = r.auto, a.id == id, !a.ended else { return [] }
        return parts.filter { !a.started.contains($0) }
    }

    public func started(_ id: String) -> [Int] { (try? load()).flatMap { $0.auto?.id == id ? $0.auto?.started : nil } ?? [] }

    /// For good: a failure, a Stop by anyone, or a quit in between.
    public func endFree(_ id: String) { _ = try? edit { if $0.auto?.id == id { $0.auto?.ended = true } } }

    /// The owner clicked "Yes, schedule it", "Only save it" or "Stop".
    public func closeAuto(_ id: String) { _ = try? edit { if $0.auto?.id == id { $0.auto = nil } } }
}

extension MicroUSD {
    /// What is left, rounded down: never shown too high.
    var droppedDollars: String { let cents = Swift.max(0, self) / 10_000; return "$\(cents / 100).\(String(format: "%02d", cents % 100))" }
}
