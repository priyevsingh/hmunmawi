import Foundation
import HmunmawiCore
import Observation

/// Shows every amount in the currency the person picks (Settings > General > Show money in).
/// Rates are the European Central Bank's daily reference rates via frankfurter.app (free, no key),
/// fetched at most once a day and kept on disk so amounts still convert offline.
/// A currency the ECB doesn't publish is taken from the dollar pegs (AED, SAR…), else, for those only, from a second
/// free source (open.er-api.com) at today's rate, labelled as an estimate; with neither it is never guessed.
@Observable @MainActor
final class Money {
    static let shared = Money()

    /// One day of rates as the ECB publishes them (units per 1 EUR).
    struct Cached: Codable, Sendable {
        let date: String
        let rates: [String: Double]
        /// The secondary source's rates (units per 1 USD) for currencies the ECB lacks, and the day they were read.
        var secondary: [String: Double]? = nil
        var secondaryDate: String? = nil
    }
    typealias RateFetcher = @Sendable () async -> Cached?
    typealias SecondaryFetcher = @Sendable () async -> [String: Double]?

    private let fileOverride: URL?
    private let clock: () -> Date
    private let fetcher: RateFetcher
    private let secondaryFetcher: SecondaryFetcher
    private var cacheLoaded = false
    private var lastAttempt: Date?
    private var lastSecondaryAttempt: Date?
    /// The ECB's rates with the pegs, per 1 EUR; `rates` is these plus the secondary source's currencies.
    private var baseRates: [String: Double] = ["EUR": 1]
    private var secondaryPerUSD: [String: Double] = [:]
    private(set) var secondaryDate: String?
    /// Currencies whose rate comes from the secondary source: an estimate at the rate of `secondaryDate`.
    private(set) var estimatedCodes: Set<String> = []
    /// A currency chosen before its rate was known (first launch offline): applied as soon as the rate arrives.
    private(set) var desiredTarget: String?

    init(file: URL? = nil, clock: @escaping () -> Date = { .now }, fetcher: @escaping RateFetcher = Money.fetchFromECB,
         secondaryFetcher: @escaping SecondaryFetcher = Money.fetchSecondary) {
        fileOverride = file; self.clock = clock; self.fetcher = fetcher; self.secondaryFetcher = secondaryFetcher
    }

    /// ISO code to show amounts in.
    private(set) var target: String = Locale.current.currency?.identifier ?? "USD" { didSet { shareWithInsights() } }
    /// Units per 1 EUR, as the ECB publishes them (EUR itself is 1).
    private(set) var rates: [String: Double] = ["EUR": 1] { didSet { shareWithInsights() } }
    private(set) var ratesDate: String?

    private var file: URL { fileOverride ?? URL.hmSupport.appending(path: "rates.json") }

    /// Every currency that can be chosen, sorted by name in the Mac's language.
    var choices: [String] {
        rates.keys.filter { !estimatedCodes.contains($0) }.sorted { (Locale.current.localizedString(forCurrencyCode: $0) ?? $0) < (Locale.current.localizedString(forCurrencyCode: $1) ?? $1) }
    }

    /// Findings ("MRR up since 28 Oct: about ≈₹10,430 now") read money in your currency, like every other screen.
    /// A snapshot of the rate, so the engine can format off the main thread; dollars while no rate exists.
    /// Only the shared store drives titles. A test instance with its own rates file must not replace it
    /// (parallel insight wording tests would then see ₹ and fail).
    private func shareWithInsights() {
        guard self === Money.shared else { return }
        let code = target
        guard code != "USD", let rate = convert(1, from: "USD") else {
            InsightEngine.money = { v in "$" + v.formatted(.number.precision(.fractionLength(v < 100 ? 2 : 0))) }
            return
        }
        InsightEngine.money = { v in "≈" + Money.text(v * rate, code, decimals: abs(v * rate) < 100 ? 2 : 0) }
    }

    /// Picks the currency amounts are shown in. A currency with no rate is rejected (every amount would show as 0 or
    /// unconverted): the target stays as it was, the choice is remembered and applied when its rate arrives.
    /// Returns whether it took effect.
    @discardableResult
    func setTarget(_ code: String?) -> Bool {
        let wanted = (code ?? Locale.current.currency?.identifier ?? "USD").uppercased()
        guard rates[wanted] != nil else { desiredTarget = wanted; return false }
        desiredTarget = nil
        target = wanted
        return true
    }

    private func applyDesiredTarget() { if let d = desiredTarget { setTarget(d) } }

    /// The cached rates from disk (synchronous, so a saved currency can be applied at launch before the network answers).
    func loadCache() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        if let data = try? Data(contentsOf: file), let cached = try? JSONDecoder().decode(Cached.self, from: data) {
            baseRates = Self.withPegs(cached.rates.merging(["EUR": 1]) { a, _ in a })
            ratesDate = cached.date
            secondaryPerUSD = cached.secondary ?? [:]
            secondaryDate = cached.secondaryDate
            rebuild()
        }
        applyDesiredTarget()
    }

    /// `rates` = the ECB's (with pegs) + the secondary source's currencies the ECB lacks, while its answer is at most 3
    /// days old (an older estimate is dropped: that currency is then unconverted and flagged partial, as without it).
    private func rebuild() {
        var merged = baseRates
        var estimated: Set<String> = []
        if let usd = baseRates["USD"], usd > 0, let d = secondaryDate, let age = DayMath.between(d, Self.localDay(clock())), age <= 3 {
            let book = RateBook.perUSD(primary: baseRates.mapValues { $0 / usd }, secondary: secondaryPerUSD)
            for code in book.estimated { merged[code] = (book.rates[code] ?? 0) * usd }
            estimated = book.estimated
        }
        if merged != rates { rates = merged }
        if estimated != estimatedCodes { estimatedCodes = estimated }
    }

    private func saveCache() {
        guard let date = ratesDate else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Cached(date: date, rates: baseRates, secondary: secondaryPerUSD.isEmpty ? nil : secondaryPerUSD,
                                         secondaryDate: secondaryDate)).write(to: file, options: .atomic)
    }

    /// At launch: cached rates, then a refresh when they are not from today.
    func load() async {
        loadCache()
        await refresh(ifOlderThanDays: 0)
        await refreshSecondary()
    }

    /// On every refresh pass: rates older than 1 day are fetched again (at most every 30 minutes, so a weekend, when the
    /// ECB publishes nothing new, doesn't ask all day). A failed fetch keeps the old rates, but `ratesAgeNote` then says so.
    func refreshIfStale() async {
        await refresh(ifOlderThanDays: 1, minGap: 1800)
        await refreshSecondary()
    }

    /// The secondary source, once a day and at most once per 30 minutes: only for currencies the ECB lacks. If it is down
    /// nothing changes: those currencies stay unconverted (never guessed).
    private func refreshSecondary() async {
        let now = clock()
        guard baseRates["USD"] != nil, secondaryDate != Self.localDay(now) else { return }
        if let last = lastSecondaryAttempt, now.timeIntervalSince(last) < 1800 { return }
        lastSecondaryAttempt = now
        guard let fresh = await secondaryFetcher(), !fresh.isEmpty else { return }
        secondaryPerUSD = fresh.filter { baseRates[$0.key] == nil }
        secondaryDate = Self.localDay(now)
        rebuild()
        saveCache()
        applyDesiredTarget()
    }

    /// "RUB converted at today's rate (estimate)" for the currencies among `codes` whose rate is an estimate; nil for none.
    func estimatedNote(among codes: [String]) -> String? {
        let used = codes.map { $0.uppercased() }.filter { estimatedCodes.contains($0) }
        let when = secondaryDate == Self.localDay(clock()) ? "today's rate" : "the rate of " + (secondaryDate.flatMap(DayMath.short) ?? "an earlier day")
        return MoneyWindow.estimateNote(Array(Set(used)), when: when)
    }

    /// The currencies of these payments (from their prices).
    nonisolated static func currencies(of events: [StoredEvent]) -> [String] {
        events.compactMap { $0.payload[path: "facts"]?[path: "currency"]?.string }
    }

    private func refresh(ifOlderThanDays limit: Int, minGap: TimeInterval = 0) async {
        let now = clock()
        if let age = ratesAgeDays, age <= limit { return }
        if let last = lastAttempt, now.timeIntervalSince(last) < minGap { return }
        lastAttempt = now
        guard let fresh = await fetcher(), !fresh.rates.isEmpty else { return }
        baseRates = Self.withPegs(fresh.rates.merging(["EUR": 1]) { a, _ in a })
        ratesDate = fresh.date
        rebuild()
        saveCache()
        applyDesiredTarget()
    }

    nonisolated static func fetchFromECB() async -> Cached? {
        guard let url = URL(string: "https://api.frankfurter.app/latest"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Cached.self, from: data)
    }

    nonisolated static func fetchSecondary() async -> [String: Double]? {
        guard let url = URL(string: RateBook.secondaryURL),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return RateBook.parseSecondary(String(data: data, encoding: .utf8))
    }

    nonisolated static func localDay(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// How many days old the rates are (the ECB's date against today); nil with none.
    var ratesAgeDays: Int? { ratesDate.flatMap { DayMath.between($0, Self.localDay(clock())) } }

    /// "rates of 24 Nov" once the rates are more than 3 days old (a weekend plus a holiday is normal; more means the
    /// refresh keeps failing), so a converted figure never looks fresher than the rate behind it.
    var ratesAgeNote: String? {
        guard let age = ratesAgeDays, age > 3, let d = ratesDate.flatMap(DayMath.short) else { return nil }
        return "rates of \(d)"
    }

    /// Currencies Apple pays in that the ECB doesn't publish but that are fixed to the dollar (same list as the
    /// App Store Connect add-on: HmunmawiProtocol's CurrencyPegs), so Apple's finance report isn't quietly short by them.
    static let dollarPegs: [String: Double] = CurrencyPegs.perUSD
    static func withPegs(_ perEUR: [String: Double]) -> [String: Double] {
        guard let usd = perEUR["USD"] else { return perEUR }
        var out = perEUR
        for (code, perUSD) in dollarPegs where out[code] == nil { out[code] = perUSD * usd }
        return out
    }

    /// The same amount in US dollars (for a "≈ $x" beside amounts shown in your currency).
    func usd(_ amount: Double, from code: String) -> Double? {
        guard let from = rates[code.uppercased()], let usd = rates["USD"], from > 0 else { return nil }
        return amount / from * usd
    }

    /// "≈ $1.72" when you see money in another currency; nil when you already see dollars.
    func usdNote(_ amount: Double, from code: String) -> String? {
        guard target != "USD", let v = usd(amount, from: code) else { return nil }
        return "≈ " + Self.text(v, "USD", decimals: abs(v) < 100 ? 2 : 0)
    }

    func convert(_ amount: Double, from code: String) -> Double? {
        guard let from = rates[code.uppercased()], let to = rates[target], from > 0 else { return nil }
        return amount / from * to
    }

    /// The amount in the chosen currency; in its own currency when no rate exists.
    func format(_ amount: Double, from code: String, decimals: Int? = nil) -> String {
        if let converted = convert(amount, from: code) {
            return Self.text(converted, target, decimals: decimals)
        }
        return Self.text(amount, code.uppercased(), decimals: decimals)
    }

    /// The currency's own number of fraction digits (JPY and KRW 0, USD 2, BHD 3).
    nonisolated static func fractionDigits(_ code: String) -> Int {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = code.uppercased()
        return f.maximumFractionDigits
    }

    /// `decimals` is a ceiling: a zero-decimal currency never shows ".00", and a non-zero amount never shows as zero
    /// ("<₹1", "<$0.01"). Without `decimals`: the currency's usual digits (at most 2) for small amounts, none above 100.
    nonisolated static func text(_ amount: Double, _ code: String, decimals: Int? = nil) -> String {
        let native = fractionDigits(code)
        let d = min(native, decimals ?? (abs(amount) < 100 && amount != amount.rounded() ? 2 : 0))
        let unit = pow(10, -Double(d))
        if amount != 0, abs(amount) < unit / 2 {
            return (amount > 0 ? "<" : ">") + (amount > 0 ? unit : -unit).formatted(.currency(code: code).precision(.fractionLength(d)))
        }
        return amount.formatted(.currency(code: code).precision(.fractionLength(d)))
    }

    /// Adds up the payments' amounts in the chosen currency; refunds take off (a reversed refund puts it back). A payment
    /// whose currency has no rate (or no price) is never counted as 0: it is reported in `notConverted`, so the line can
    /// say "+ N payments not converted".
    func total(_ events: [StoredEvent]) -> (sum: Double, notConverted: Int) {
        var sum = 0.0, missing = 0
        for e in events {
            guard let v = amount(e) else { missing += 1; continue }
            sum += e.kind == "revenue.refund" ? -abs(v) : v
        }
        return (sum, missing)
    }

    /// A report's amounts per currency in the chosen currency; currencies with no rate are returned in `left` (in their
    /// own currency), never counted as 0.
    func convert(totals: [String: Double]) -> (sum: Double, left: [String: Double]) {
        var sum = 0.0, left: [String: Double] = [:]
        for (code, v) in totals where v != 0 { if let c = convert(v, from: code) { sum += c } else { left[code] = v } }
        return (sum, left)
    }

    /// " + 2 payments not converted" (empty for none).
    nonisolated static func notConvertedNote(_ n: Int) -> String { n > 0 ? " + \(n) payment\(n == 1 ? "" : "s") not converted" : "" }

    /// A purchase line ("Weekly · 15 CNY (≈ ₹214)") rewritten for the chosen currency:
    /// the original price stays, the converted one follows ("Weekly · CN¥15 (≈ $2.10)").
    func purchaseLine(_ event: StoredEvent) -> String {
        let raw = event.payload[path: "detail"]?.string ?? ""
        let base = raw.replacingOccurrences(of: #"\s*\(≈[^)]*\)"#, with: "", options: .regularExpression)
        let facts = event.payload[path: "facts"]
        var price = facts?[path: "price"]?.number
        var code = facts?[path: "currency"]?.string
        if price == nil || code == nil, let parsed = Self.parsePrice(base) { (price, code) = (parsed.0, parsed.1) }
        guard let price, let code, code.uppercased() != target, let converted = convert(price, from: code) else { return base }
        return "\(base) (≈ \(Self.text(converted, target)))"
    }

    /// One purchase's price in the chosen currency (from its facts, else its price text); nil when unknown.
    func amount(_ event: StoredEvent) -> Double? {
        let facts = event.payload[path: "facts"]
        if let p = facts?[path: "price"]?.number, let c = facts?[path: "currency"]?.string { return convert(p, from: c) }
        let base = (event.payload[path: "detail"]?.string ?? "").replacingOccurrences(of: #"\s*\(≈[^)]*\)"#, with: "", options: .regularExpression)
        return Self.parsePrice(base).flatMap { convert($0.0, from: $0.1) }
    }

    /// "15 CNY", "$2.99", "€2.99", "£4.99", "14.99 PLN" → (amount, ISO code).
    static func parsePrice(_ text: String) -> (Double, String)? {
        if let m = text.firstMatch(of: /(\d[\d.,]*\d|\d)\s([A-Z]{3})/), let v = number(String(m.output.1)) {
            return (v, String(m.output.2))
        }
        let symbols: [Character: String] = ["$": "USD", "€": "EUR", "£": "GBP", "₹": "INR"]
        if let m = text.firstMatch(of: /([$€£₹])\s?(\d[\d.,]*\d|\d)/), let code = symbols[m.output.1.first!],
           let v = number(String(m.output.2)) {
            return (v, code)
        }
        return nil
    }

    /// "1,299" and "1,23,456" (thousands, Indian grouping too) → 1299 / 123456; "2,99" → 2.99; "1.299,50" → 1299.5.
    static func number(_ raw: String) -> Double? {
        var s = raw
        let comma = s.lastIndex(of: ","), dot = s.lastIndex(of: ".")
        if let c = comma, let d = dot {
            // Both: the later one is the decimal mark.
            s = c > d ? s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                      : s.replacingOccurrences(of: ",", with: "")
        } else if comma != nil {
            let parts = s.split(separator: ",")
            s = parts.count > 1 && parts.last?.count == 3 ? s.replacingOccurrences(of: ",", with: "")
                                                           : s.replacingOccurrences(of: ",", with: ".")
        }
        return Double(s)
    }

}
