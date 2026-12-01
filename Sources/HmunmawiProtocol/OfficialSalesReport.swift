import Foundation

/// Combined official daily sales report (Units, customer Sales, developer Proceeds) for one Pacific report date.
public enum OfficialSalesReport {
    public static let kind = "revenue.report_landed"
    public static let timezoneName = "America/Los_Angeles"
    public static let dateLabel = "Official App Store Connect daily report (Pacific date, not live 24 hours)"

    public struct AppLine: Equatable, Sendable {
        public var name: String
        public var units: Double
        public var proceedsUSD: Double
        public var salesUSD: Double?
        public var countries: [String: Double]
        public init(name: String, units: Double, proceedsUSD: Double, salesUSD: Double? = nil, countries: [String: Double] = [:]) {
            self.name = name; self.units = units; self.proceedsUSD = proceedsUSD; self.salesUSD = salesUSD; self.countries = countries
        }
    }

    /// Days from `day` to `today` on Apple's Sales and Trends calendar (Pacific). Nil when either date is unreadable.
    public static func pacificLag(day: String, today: String) -> Int? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        f.dateFormat = "yyyy-MM-dd"
        guard let a = f.date(from: day), let b = f.date(from: today) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: a, to: b).day
    }

    /// The newest freshly fetched complete day, only when it is today or at most two Pacific days back.
    /// The newest complete official report day in the two-day Pacific window. A day just downloaded always qualifies;
    /// a complete day already on disk also qualifies (`recoverCached`) so a report that was read but not accepted
    /// (for example before the add-on declared the event) can still be announced once. Ingest dedupe and the claim
    /// file prevent a second send.
    public static func announceableDay(today: String, days: [String], freshlyFetched: Set<String>, complete: (String) -> Bool,
                                       recoverCached: Bool = true) -> String? {
        let eligible = days.filter { day in
            guard complete(day), let lag = pacificLag(day: day, today: today), lag >= 0, lag <= 2 else { return false }
            return freshlyFetched.contains(day) || recoverCached
        }
        return eligible.max()
    }

    public static func pluginEvent(day: String, apps: [AppLine], at: Int64, estimated: [String] = [], partial: Bool = false) -> PluginEvent {
        let units = apps.reduce(0) { $0 + $1.units }
        let proceeds = apps.reduce(0) { $0 + $1.proceedsUSD }
        let sales: Double? = apps.allSatisfy({ $0.salesUSD != nil }) ? apps.reduce(0) { $0 + ($1.salesUSD ?? 0) } : nil
        var payload: [String: JSONValue] = [
            "day": .string(day),
            "units": .number(units),
            "proceeds_usd": .number(round4(proceeds)),
            "label": .string(dateLabel),
            "timezone": .string(timezoneName),
            "apps": .array(apps.map { line in
                var o: [String: JSONValue] = ["name": .string(line.name), "units": .number(line.units),
                                              "proceeds_usd": .number(round4(line.proceedsUSD))]
                if let sales = line.salesUSD { o["sales_usd"] = .number(round4(sales)) }
                if !line.countries.isEmpty { o["countries"] = .object(line.countries.mapValues { .number($0) }) }
                return .object(o)
            })
        ]
        if let sales { payload["sales_usd"] = .number(round4(sales)) }
        if !estimated.isEmpty { payload["estimated_currencies"] = .array(estimated.sorted().map { .string($0) }) }
        if partial { payload["partial"] = .bool(true) }
        return PluginEvent(kind: kind, app: "All apps", payload: .object(payload), occurredAt: at, dedupeKey: dedupeKey(day: day))
    }

    public static func dedupeKey(day: String) -> String { "official-sales-report-\(day)" }

    public static func message(day: String, apps: [AppLine], estimated: [String] = [], partial: Bool = false, timeZone: TimeZone = .current) -> String {
        let units = apps.reduce(0) { $0 + $1.units }
        let proceeds = apps.reduce(0) { $0 + $1.proceedsUSD }
        let sales: Double? = apps.allSatisfy({ $0.salesUSD != nil }) ? apps.reduce(0) { $0 + ($1.salesUSD ?? 0) } : nil
        var lines = ["ASC - \(localDayLabel(day, in: timeZone))"]
        lines.append(totalsLine(units: units, salesUSD: sales, proceedsUSD: proceeds, prefix: "All"))
        for a in apps where a.units != 0 || a.proceedsUSD != 0 || (a.salesUSD ?? 0) != 0 {
            lines.append(totalsLine(units: a.units, salesUSD: a.salesUSD, proceedsUSD: a.proceedsUSD, prefix: a.name, countries: a.countries))
        }
        if partial { lines.append("Partial: missing FX left out.") }
        if !estimated.isEmpty { lines.append("\(estimated.sorted().joined(separator: ", ")) est. FX") }
        return lines.joined(separator: "\n")
    }

    public static func message(from payload: JSONValue) -> String? {
        guard let day = payload[path: "day"]?.string else { return nil }
        let apps: [AppLine]
        if case .array(let rows)? = payload[path: "apps"] {
            apps = rows.map { row in
                var cc: [String: Double] = [:]
                if case .object(let d)? = row[path: "countries"] { cc = d.compactMapValues(\.number) }
                return AppLine(name: row[path: "name"]?.string ?? "App",
                               units: row[path: "units"]?.number ?? 0,
                               proceedsUSD: row[path: "proceeds_usd"]?.number ?? 0,
                               salesUSD: row[path: "sales_usd"]?.number,
                               countries: cc)
            }
        } else {
            apps = [AppLine(name: "All apps", units: payload[path: "units"]?.number ?? 0,
                            proceedsUSD: payload[path: "proceeds_usd"]?.number ?? 0,
                            salesUSD: payload[path: "sales_usd"]?.number)]
        }
        let estimated = payload[path: "estimated_currencies"]?.array?.compactMap(\.string) ?? []
        return message(day: day, apps: apps, estimated: estimated, partial: payload[path: "partial"] == .bool(true))
    }

    public static func prettyDay(_ day: String) -> String {
        let inF = DateFormatter()
        inF.calendar = Calendar(identifier: .gregorian)
        inF.locale = Locale(identifier: "en_US_POSIX")
        inF.timeZone = TimeZone(identifier: "America/Los_Angeles")
        inF.dateFormat = "yyyy-MM-dd"
        let outF = DateFormatter()
        outF.calendar = inF.calendar
        outF.locale = Locale(identifier: "en_US_POSIX")
        outF.timeZone = inF.timeZone
        outF.dateFormat = "d MMM yyyy"
        guard let d = inF.date(from: day) else { return day }
        return outF.string(from: d)
    }

    public static func localDayLabel(_ day: String, in timeZone: TimeZone = .current) -> String {
        let inF = DateFormatter()
        inF.calendar = Calendar(identifier: .gregorian)
        inF.locale = Locale(identifier: "en_US_POSIX")
        let pt = TimeZone(identifier: "America/Los_Angeles")!
        inF.timeZone = pt
        inF.dateFormat = "yyyy-MM-dd"
        guard let startPT = inF.date(from: day) else { return day }
        let endPT = startPT.addingTimeInterval(23 * 3600 + 59 * 60)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let s = cal.dateComponents([.day, .month], from: startPT)
        let e = cal.dateComponents([.day, .month], from: endPT)
        let monF = DateFormatter()
        monF.calendar = cal
        monF.locale = Locale(identifier: "en_US_POSIX")
        monF.timeZone = timeZone
        monF.dateFormat = "MMM"
        let sm = monF.string(from: startPT)
        let em = monF.string(from: endPT)
        let rawAbbr: String = {
            if let a = timeZone.abbreviation(for: endPT), !a.isEmpty, !a.hasPrefix("GMT") || timeZone.secondsFromGMT(for: endPT) == 0 {
                return a
            }
            let tzF = DateFormatter()
            tzF.calendar = cal
            tzF.locale = Locale(identifier: "en_US_POSIX")
            tzF.timeZone = timeZone
            tzF.dateFormat = "zzz"
            return tzF.string(from: endPT)
        }()
        let abbr = rawAbbr.allSatisfy(\.isASCII) && !rawAbbr.isEmpty ? " " + rawAbbr : ""
        if s.day == e.day && s.month == e.month { return "\(s.day!) \(sm)\(abbr)" }
        if s.month == e.month { return "\(s.day!)-\(e.day!) \(em)\(abbr)" }
        return "\(s.day!) \(sm)-\(e.day!) \(em)\(abbr)"
    }

    static func formatCountries(_ countries: [String: Double], limit: Int = 3) -> String {
        let items = countries.compactMap { k, v -> (String, Int)? in
            let n = Int(v.rounded())
            return n > 0 ? (k.uppercased(), n) : nil
        }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        guard !items.isEmpty else { return "" }
        var shown = items.prefix(limit).map { "\($0.0) \($0.1)" }
        if items.count > limit {
            let rest = items.dropFirst(limit).reduce(0) { $0 + $1.1 }
            shown.append("+\(rest)")
        }
        return shown.joined(separator: ", ")
    }

    static func totalsLine(units: Double, salesUSD: Double?, proceedsUSD: Double, prefix: String, countries: [String: Double] = [:]) -> String {
        let n = Int(units.rounded())
        let cc = formatCountries(countries)
        let dl = cc.isEmpty ? "\(n) dl" : "\(n) dl (\(cc))"
        var parts = ["\(prefix): \(dl)"]
        if let salesUSD { parts.append("Sales \(money(salesUSD))") }
        parts.append("Proceeds \(money(proceedsUSD))")
        return parts.joined(separator: " · ")
    }

    public static func money(_ usd: Double) -> String {
        let n = (usd * 100).rounded() / 100
        if n == n.rounded() { return "$\(Int(n.rounded()))" }
        return String(format: "$%.2f", n)
    }

    static func round4(_ x: Double) -> Double { (x * 10_000).rounded() / 10_000 }
}
