import Compression
import Foundation
import HmunmawiPluginKit

/// Daily sales from Apple's Sales and Trends reports: first downloads and estimated proceeds per app and day.
struct Sales {
    static let base = AppStoreConnect.base
    static let days = 7

    /// One app's totals for one report day (the arithmetic lives in SalesMath, where it is tested).
    typealias Totals = SalesMath.Totals

    /// Reports already read, kept on disk: Apple doesn't change a day's report once it's published, so each day
    /// (read with exchange rates) is downloaded once, not every day and not again after a relaunch.
    actor Cache {
        private var reports: [String: [String: Totals]] = [:]
        /// Days read with an amount left out (a currency without a rate): kept in memory only, and read again after an
        /// hour, so a day that can't be fully converted is never frozen on disk as if it were complete.
        private var partials: [String: (at: Date, totals: [String: Totals])] = [:]
        static let partialRetry: TimeInterval = 3600

        func freshPartial(for day: String) -> [String: Totals]? {
            guard let p = partials[day], Date.now.timeIntervalSince(p.at) < Self.partialRetry else { return nil }
            return p.totals
        }

        func storePartial(_ totals: [String: Totals], for day: String) { partials[day] = (Date.now, totals) }

        func totals(for day: String, today: String) -> [String: Totals]? {
            if let hit = reports[day] { return hit }
            if let p = freshPartial(for: day) { return p }
            // Days cached before the per-unit net, its price and the units were kept are read again (the live estimate needs them).
            func current(_ t: [String: Totals]) -> Bool {
                t.values.allSatisfy { $0.unitProceeds != nil && $0.salesUSD != nil && $0.unitPrices != nil && $0.unitCounts != nil }
            }
            guard let data = try? Data(contentsOf: State.file("sales-day-\(day).json")),
                  let saved = try? JSONDecoder().decode([String: Totals].self, from: data), current(saved) else { return nil }
            reports[day] = saved
            return saved
        }

        func store(_ totals: [String: Totals], for day: String, today: String) {
            reports[day] = totals
            (try? JSONEncoder().encode(totals)).map { StateFile.write($0, to: State.file("sales-day-\(day).json")) }
            // Only the window matters; drop anything older (memory and disk).
            for key in reports.keys.sorted().dropLast(Sales.days + 2) {
                reports[key] = nil
                try? FileManager.default.removeItem(at: State.file("sales-day-\(key).json"))
            }
        }
    }

    static let cache = Cache()

    /// `apps` are the account's apps from /v1/apps with name and sku.
    static func events(vendor: String, apps: [JSONValue], core: Core) async -> [PluginEvent] {
        var names: [String: String] = [:]      // app ID → short name
        var bySKU: [String: String] = [:]      // SKU → app ID
        for app in apps {
            guard let id = app[path: "id"]?.string else { continue }
            names[id] = shortName(app[path: "attributes.name"]?.string ?? id)
            if let sku = app[path: "attributes.sku"]?.string { bySKU[sku] = id }
        }
        // Days cached by the first schema may hold a permanent undercount: repaired once (see SalesMath.migrateSchema).
        if SalesMath.migrateSchema(in: State.dir) { core.log("sales: cached days and backfill marks from the old schema cleared once; reading again from the newest day") }
        let book = await usdRateBook(core: core)
        let rates = book?.rates
        let estimatedCodes = book?.estimated ?? []
        if rates == nil { core.log("sales: exchange rates unavailable, proceeds left out this time") }

        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let format = DateFormatter()
        format.calendar = pacific
        format.timeZone = pacific.timeZone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let now = Date.now
        let today = format.string(from: now)

        var byDay: [(day: String, totals: [String: Totals])] = []
        var freshlyFetched: Set<String> = []
        for back in 1...days where Budget.left {
            guard let date = pacific.date(byAdding: .day, value: -back, to: now) else { continue }
            let day = format.string(from: date)
            if let cached = await cache.totals(for: day, today: today) {
                byDay.append((day, cached))
                continue
            }
            do {
                guard let rows = try await report(vendor: vendor, day: day, core: core) else { continue }
                let totals = SalesMath.summarize(rows, names: names, bySKU: bySKU, rates: rates, estimated: estimatedCodes)
                freshlyFetched.insert(day)
                let left = SalesMath.notConverted(in: totals)
                if !left.isEmpty { core.log("sales \(day): amounts in \(left.keys.sorted().joined(separator: ", ")) have no exchange rate: not converted, day marked partial and read again later") }
                // Without rates, or with an amount left out, the day is incomplete: never keep it for good.
                if SalesMath.mayKeep(rates: rates, totals: totals) { await cache.store(totals, for: day, today: today) }
                else if rates != nil { await cache.storePartial(totals, for: day) }
                byDay.append((day, totals))
            } catch {
                core.log("sales \(day): \(error)")
            }
        }

        // Backfill: older days (up to 365 back: a year, so quarterly and yearly cards are complete) read once each, a dozen per round, so payday and the month forecast
        // use whole months. A day is marked done only after it was read with exchange rates.
        // Days read before refunds were taken off (up to 1.9.20) are read once more, with a mark of their own. The first mark
        // stays meanwhile: it says how far back the history reaches, and that hasn't changed.
        let recentDays = Set(byDay.map(\.day))
        var fetched = 0
        var markedNow: Set<String> = []
        var readAgain: [(day: String, totals: [String: Totals])] = []
        for back in (days + 1)...365 where fetched < 12 && Budget.left {
            guard let date = pacific.date(byAdding: .day, value: -back, to: now) else { continue }
            let day = format.string(from: date)
            let mark = State.file("hm-sales-\(vendor)-\(day)"), refundMark = State.file("hm-refund1-\(vendor)-\(day)")
            let stored = FileManager.default.fileExists(atPath: mark.path)
            if stored, FileManager.default.fileExists(atPath: refundMark.path) { continue }
            if await cache.freshPartial(for: day) != nil { continue }     // read an hour ago with an amount left out: its (partial) events are stored
            fetched += 1
            do {
                guard let rows = try await report(vendor: vendor, day: day, core: core) else {
                    Pending.note(mark, ""); Pending.note(refundMark, "")     // Apple has no report for that day (nothing sold)
                    continue
                }
                let totals = SalesMath.summarize(rows, names: names, bySKU: bySKU, rates: rates, estimated: estimatedCodes)
                // A stored day without a refund was right: it isn't sent again, only its prices are learned.
                if !stored || SalesMath.hasRefund(totals) { byDay.append((day, totals)) } else { readAgain.append((day, totals)) }
                if SalesMath.mayKeep(rates: rates, totals: totals) { Pending.note(mark, ""); Pending.note(refundMark, ""); markedNow.insert(day) }
                else if rates != nil { await cache.storePartial(totals, for: day) }
            } catch {
                core.log("sales backfill \(day): \(error)")
            }
        }

        // Per-unit net per product, kept across polls (a product not sold in this window keeps its last observation).
        let unitFile = State.file("unit-proceeds.json")
        let known = (try? JSONDecoder().decode([String: SalesMath.UnitObservation].self, from: Data(contentsOf: unitFile))) ?? [:]
        let unitTable = SalesMath.mergeUnitProceeds(known, days: byDay + readAgain)
        if unitTable != known, let data = try? JSONEncoder().encode(unitTable) { StateFile.write(data, to: unitFile) }

        // How far back every report has been read completely (the marks, plus this round's): older months are partial.
        var historyFrom: String?
        for back in (days + 1)...365 {
            guard let date = pacific.date(byAdding: .day, value: -back, to: now) else { break }
            let day = format.string(from: date)
            guard markedNow.contains(day) || FileManager.default.fileExists(atPath: State.file("hm-sales-\(vendor)-\(day)").path) else { break }
            historyFrom = day
        }

        // Every app seen in the window gets a row each day (0 when it sold nothing that day).
        let seen = Set(byDay.flatMap { $0.totals.keys })
        var events: [PluginEvent] = []
        var shares: [String: Double] = [:]
        var total = 0.0
        var salesShares: [String: Double] = [:]
        var salesTotal = 0.0
        var salesKnown = 0
        var salesMissing = 0
        var recentNotConverted: [String: Double] = [:]
        let utcDay = DateFormatter()
        utcDay.locale = Locale(identifier: "en_US_POSIX")
        utcDay.timeZone = TimeZone(identifier: "UTC")
        utcDay.dateFormat = "yyyy-MM-dd"
        for (day, totals) in byDay {
            guard let start = utcDay.date(from: day) else { continue }
            let endOfDay = Int64(start.timeIntervalSince1970 * 1000) + 86_400_000 - 1
            for key in seen {
                let t = totals[key] ?? Totals(name: byDay.lazy.compactMap { $0.totals[key]?.name }.first ?? key)
                var payload: [String: JSONValue] = ["day": .string(day), "units": .number(t.units)]
                if let c = t.countries, !c.isEmpty { payload["units_by_country"] = .object(c.mapValues { .number($0) }) }
                if rates != nil {
                    payload["proceeds_usd"] = .number(round4(t.proceedsUSD))   // not 2 places: rows are added up, and rounded figures must not be summed
                    if let sales = t.salesUSD { payload["sales_usd"] = .number(round4(sales)) }
                    // The 7-day money summary counts only the recent window, never backfilled days.
                    if recentDays.contains(day) {
                        shares[t.name, default: 0] += t.proceedsUSD; total += t.proceedsUSD
                        if let sales = t.salesUSD { salesShares[t.name, default: 0] += sales; salesTotal += sales; salesKnown += 1 }
                        else { salesMissing += 1 }
                        for (c, v) in t.notConverted ?? [:] { recentNotConverted[c, default: 0] += v }
                    }
                    // Amounts in a currency with no rate are not in `proceeds_usd`: the day says so, with the amounts.
                    for (k, v) in SalesMath.partialFields(t) { payload[k] = v }
                }
                // Without exchange rates the day is held back (not cached, so the next round fetches it again):
                // a rate-less event would take the dedupe key and the day would stay at zero for good.
                guard rates != nil else { continue }
                events.append(PluginEvent(kind: "revenue.daily", app: t.name, payload: .object(payload),
                                          occurredAt: endOfDay, dedupeKey: SalesMath.dedupeKey(app: key, day: day, partial: t.isPartial, refund: t.hasRefund == true)))
            }
        }

        if rates != nil, !byDay.isEmpty {
            let list = shares.sorted { $0.value > $1.value }
                .map { JSONValue.object(["name": .string($0.key), "usd": .number(round2($0.value))]) }
            let salesUSD: Double? = salesMissing == 0 && salesKnown > 0 ? salesTotal : nil
            events.append(PluginEvent(
                kind: "money.portal", app: "All apps",
                payload: .object(portalFields(total: total, list: list, notConverted: recentNotConverted, historyFrom: historyFrom, unitProceeds: unitTable, salesUSD: salesUSD,
                                              unitCounts: SalesMath.unitsByDay(byDay))),
                occurredAt: Int64(now.timeIntervalSince1970 * 1000),
                dedupeKey: "money-portal-\(AppStoreConnect.hour().replacingOccurrences(of: "T", with: "-"))-\(Int((total * 100).rounded()))-\(unitTable.count)-\(unitTable.values.filter { $0.price != nil }.count)"))
        }
        if let landed = reportLandedEvent(today: today, byDay: byDay, freshlyFetched: freshlyFetched, ratesAvailable: rates != nil, now: now) {
            events.append(landed)
        }
        return events
    }

    /// One combined event when a brand-new official daily report (within two Pacific days) is first read completely.
    static func reportLandedEvent(today: String, byDay: [(day: String, totals: [String: Totals])], freshlyFetched: Set<String>,
                                  ratesAvailable: Bool, now: Date) -> PluginEvent? {
        guard ratesAvailable else { return nil }
        let complete: (String) -> Bool = { day in
            guard let totals = byDay.first(where: { $0.day == day })?.totals else { return false }
            return SalesMath.notConverted(in: totals).isEmpty && SalesMath.notConvertedSales(in: totals).isEmpty
        }
        guard let newest = OfficialSalesReport.announceableDay(today: today, days: byDay.map(\.day),
                                                               freshlyFetched: freshlyFetched, complete: complete),
              let totals = byDay.first(where: { $0.day == newest })?.totals else { return nil }
        return OfficialSalesReport.pluginEvent(day: newest, totals: totals, at: Int64(now.timeIntervalSince1970 * 1000))
    }

    /// The day's report rows, or nil when Apple has not published it yet.
    /// `type`/`version`: SALES 1_1 (downloads and proceeds) or SUBSCRIPTION 1_3 (active subscriptions and prices).
    static func report(vendor: String, day: String, core: Core, type: String = "SALES", version: String = "1_1") async throws -> [[String: String]]? {
        let v = vendor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? vendor
        let url = "\(base)/salesReports?filter%5Bfrequency%5D=DAILY&filter%5BreportType%5D=\(type)"
            + "&filter%5BreportSubType%5D=SUMMARY&filter%5BvendorNumber%5D=\(v)&filter%5BreportDate%5D=\(day)"
            + "&filter%5Bversion%5D=\(version)"
        let response = try await core.http(HTTPRequestSpec(
            url: url, headers: ["Authorization": "Bearer {{asc-jwt}}", "Accept": "application/a-gzip"]))
        if response.status == 404 { core.log("404 report not published yet: \(url.split(separator: "?").first.map(String.init) ?? url) \(url.contains("reportDate") ? String(url.split(separator: "=").last ?? "") : "")"); return nil }
        guard response.status == 200 else {
            let body = (try? JSONValue.parse(response.body ?? "")) ?? .null
            let detail = body[path: "errors"]?.array?.first?[path: "detail"]?.string ?? "status \(response.status)"
            throw WireError("asc_sales_failed", "App Store Connect sales: \(detail)")
        }
        let text: String
        if let b64 = response.bodyBase64, let data = Data(base64Encoded: b64) {
            guard let raw = gunzip(data) ?? (data.starts(with: [0x1F, 0x8B]) ? nil : data),
                  let decoded = String(data: raw, encoding: .utf8)
            else { throw WireError("asc_sales_failed", "App Store Connect sales: report could not be unpacked") }
            text = decoded
        } else {
            // Already unpacked on the way (a transfer-level gzip) and sent as text.
            text = response.body ?? ""
        }
        return parseTSV(text)
    }

    /// Apple numbers finance reports by fiscal period, not by calendar month: the year is the fiscal year (starts in
    /// October) and the month is the period (October = 1 … September = 12). "2026-09" (September) is asked for as
    /// "2026-12". Same rule as AppleFiscal.reportDate in the app (tested there).
    static func reportDate(forFiscalName name: String) -> String? {
        let p = name.split(separator: "-")
        guard p.count == 2, let y = Int(p[0]), let m = Int(p[1]), (1...12).contains(m) else { return nil }
        return String(format: "%04d-%02d", m >= 10 ? y + 1 : y, (m + 2) % 12 + 1)
    }

    /// Apple's official monthly finance report (FINANCIAL, all regions "ZZ") for one fiscal month "YYYY-MM":
    /// what Apple owes you, per currency. nil when Apple hasn't published that month yet.
    static func finance(vendor: String, month: String, core: Core) async throws -> [String: Double]? {
        let v = vendor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? vendor
        let url = "\(base)/financeReports?filter%5BregionCode%5D=ZZ&filter%5BreportType%5D=FINANCIAL"
            + "&filter%5BvendorNumber%5D=\(v)&filter%5BreportDate%5D=\(month)"
        let response = try await core.http(HTTPRequestSpec(url: url, headers: ["Authorization": "Bearer {{asc-jwt}}", "Accept": "application/a-gzip"]))
        if response.status == 404 { core.log("404 report not published yet: \(url.split(separator: "?").first.map(String.init) ?? url) \(url.contains("reportDate") ? String(url.split(separator: "=").last ?? "") : "")"); return nil }
        guard response.status == 200 else {
            let body = (try? JSONValue.parse(response.body ?? "")) ?? .null
            throw WireError("asc_finance_failed", "App Store Connect finance: " + (body[path: "errors"]?.array?.first?[path: "detail"]?.string ?? "status \(response.status)"))
        }
        var text = response.body ?? ""
        if let b64 = response.bodyBase64, let data = Data(base64Encoded: b64), let raw = gunzip(data) ?? (data.starts(with: [0x1F, 0x8B]) ? nil : data) {
            text = String(decoding: raw, as: UTF8.self)
        }
        var totals: [String: Double] = [:]
        for row in parseTSV(text) {
            guard let cur = row["Partner Share Currency"], cur.count == 3,
                  let amount = Double((row["Extended Partner Share"] ?? "").replacingOccurrences(of: ",", with: "")) else { continue }
            totals[cur, default: 0] += amount
        }
        return totals
    }

    static func parseTSV(_ text: String) -> [[String: String]] {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let header = lines.first?.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        else { return [] }
        return lines.dropFirst().compactMap { line in
            let cells = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cells.count >= header.count / 2 else { return nil }
            var row: [String: String] = [:]
            for (i, key) in header.enumerated() where i < cells.count { row[key] = cells[i] }
            return row
        }
    }

    /// The 7-day money summary's payload (the 7-day window is the sender's own; the Money card works out 14 days from the daily rows).
    static func portalFields(total: Double, list: [JSONValue], notConverted: [String: Double], historyFrom: String?,
                             unitProceeds: [String: SalesMath.UnitObservation] = [:], salesUSD: Double? = nil,
                             unitCounts: [String: [String: Double]] = [:]) -> [String: JSONValue] {
        var f: [String: JSONValue] = ["proceeds_usd": .number(round2(total)), "window": .string("USD · 7 days"),
                                      "meaning": .string("Money Apple estimates you keep over the last 7 days, in US dollars. Sales are what customers were billed (gross); proceeds are your cut."),
                                      "shares": .array(list)]
        if let salesUSD { f["sales_usd"] = .number(round2(salesUSD)) }
        if !notConverted.isEmpty {
            f["partial"] = .bool(true)
            f["not_converted"] = .object(notConverted.mapValues { .number(round2($0)) })
        }
        if let historyFrom { f["history_from"] = .string(historyFrom) }
        // What Apple pays per unit of each product and customer currency, in US dollars (the latest observation), so the
        // app can turn a live purchase's price into Apple's net.
        if !unitProceeds.isEmpty { f["unit_proceeds"] = .object(unitProceeds.mapValues { .number(($0.usd * 1_000_000).rounded() / 1_000_000) }) }
        let months = unitProceeds.compactMapValues { $0.months }
        if !months.isEmpty { f["unit_months"] = .object(months.mapValues { .number(($0 * 10_000).rounded() / 10_000) }) }
        // The customer price each of those was paid for (scales another price of the same product), and the units of the newest
        // report days (a payment Apple filed a day early or late is then neither counted twice nor lost).
        let prices = unitProceeds.compactMapValues { $0.price }
        if !prices.isEmpty { f["unit_prices"] = .object(prices.mapValues { .number($0) }) }
        if !unitCounts.isEmpty { f["unit_counts"] = .object(unitCounts.mapValues { .object($0.mapValues { .number($0) }) }) }
        return f
    }

    /// Rates per US dollar for the day's money: ECB (Frankfurter), then the dollar pegs, then, only for a currency
    /// neither has (e.g. RUB), the secondary source's current rate, reported in `estimated`. A currency no source has
    /// stays out: it is never guessed, the day is partial.
    static func usdRateBook(core: Core) async -> (rates: [String: Double], estimated: Set<String>)? {
        guard let response = try? await core.http(HTTPRequestSpec(url: "https://api.frankfurter.dev/v1/latest?from=USD")),
              response.status == 200,
              let body = try? JSONValue.parse(response.body ?? ""),
              case .object(let rates)? = body[path: "rates"]
        else { return nil }
        return RateBook.perUSD(primary: rates.compactMapValues(\.number), secondary: await secondaryRates(core: core))
    }

    /// The secondary source, asked at most every 30 minutes (the last answer is reused in between, a failure too).
    nonisolated(unsafe) private static var secondaryCache: (at: Date, rates: [String: Double]?)?
    static func secondaryRates(core: Core, now: Date = .now) async -> [String: Double]? {
        if let c = secondaryCache, now.timeIntervalSince(c.at) < 1800 { return c.rates }
        let rates = (try? await core.http(HTTPRequestSpec(url: RateBook.secondaryURL))).flatMap { $0.status == 200 ? RateBook.parseSecondary($0.body) : nil }
        secondaryCache = (now, rates)
        return rates
    }

    /// ECB rates per US dollar (EUR → 0.92 means 1 USD buys 0.92 EUR), with pegs and the secondary source.
    static func usdRates(core: Core) async -> [String: Double]? { await usdRateBook(core: core)?.rates }

    /// "My App: Photo Editor" → "My App".
    static func shortName(_ full: String) -> String { SalesMath.shortName(full) }

    static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
    static func round4(_ x: Double) -> Double { (x * 10_000).rounded() / 10_000 }

    /// Unpacks a gzip file (RFC 1952). Foundation has no gunzip, so the header and trailer are stripped
    /// by hand and the raw deflate stream is decoded with Compression's ZLIB (raw deflate) decoder.
    static func gunzip(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var i = 10
        if flags & 0x04 != 0 {  // FEXTRA
            guard i + 2 <= bytes.count else { return nil }
            i += 2 + (Int(bytes[i]) | (Int(bytes[i + 1]) << 8))
        }
        if flags & 0x08 != 0 {  // FNAME
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 0x10 != 0 {  // FCOMMENT
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 0x02 != 0 { i += 2 }  // FHCRC
        let end = bytes.count - 8
        guard i < end else { return nil }
        let deflated = Array(bytes[i..<end])
        // The trailer's last 4 bytes give the unpacked size (mod 2^32); grow if that is ever wrong.
        let isize = Int(bytes[end + 4]) | (Int(bytes[end + 5]) << 8) | (Int(bytes[end + 6]) << 16) | (Int(bytes[end + 7]) << 24)
        var capacity = max(isize + 1, deflated.count * 4, 1024)
        for _ in 0..<6 {
            var out = [UInt8](repeating: 0, count: capacity)
            let n = compression_decode_buffer(&out, capacity, deflated, deflated.count, nil, COMPRESSION_ZLIB)
            if n == 0 { return nil }
            if n < capacity { return Data(out[0..<n]) }
            capacity *= 4
        }
        return nil
    }
}
