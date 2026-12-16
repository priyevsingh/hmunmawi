import Foundation
import HmunmawiProtocol

/// Pure TSV parsing, filtering, normalization, and rolling-window aggregation for Apple's
/// Custom Product Page (CPP) Analytics Reports. Shared between `asc-addon` and tests.
public enum CppAnalyticsMath {
    public struct CustomPageMeta: Codable, Equatable, Sendable {
        public let name: String
        public let visible: Bool
        public let url: String?
        public init(name: String, visible: Bool, url: String?) {
            self.name = name
            self.visible = visible
            self.url = url
        }
    }

    public struct PageDayMetrics: Codable, Equatable, Sendable {
        public var impressions: Int
        public var views: Int
        public var uniqueViews: Int
        public var downloads: Int
        public var viewSources: [String: Int]
        public var downloadSources: [String: Int]

        public init(impressions: Int = 0, views: Int = 0, uniqueViews: Int = 0, downloads: Int = 0,
                    viewSources: [String: Int] = [:], downloadSources: [String: Int] = [:]) {
            self.impressions = impressions
            self.views = views
            self.uniqueViews = uniqueViews
            self.downloads = downloads
            self.viewSources = viewSources
            self.downloadSources = downloadSources
        }

        public mutating func addDiscovery(impressions: Int, views: Int, uniqueViews: Int, source: String?) {
            self.impressions += impressions
            self.views += views
            self.uniqueViews += uniqueViews
            if views > 0, let s = source, !s.isEmpty {
                viewSources[s, default: 0] += views
            }
        }

        public mutating func addDownload(downloads: Int, source: String?) {
            self.downloads += downloads
            if downloads > 0, let s = source, !s.isEmpty {
                downloadSources[s, default: 0] += downloads
            }
        }
    }

    public struct DailyCache: Codable, Sendable {
        public var doneInstances: [String: String]
        public var days: [String: [String: PageDayMetrics]]
        public init(doneInstances: [String: String] = [:], days: [String: [String: PageDayMetrics]] = [:]) {
            self.doneInstances = doneInstances
            self.days = days
        }
    }

    public static let retentionDays = 35

    /// Apple's Detailed TSV files have used all three strings for the baseline Default App Store page.
    public static let defaultAliases: Set<String> = [
        "default product page",
        "default custom product page",
        "default page",
    ]

    public static func canonicalPageKey(_ rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if defaultAliases.contains(lower) { return "__default__" }
        return lower
    }

    public static func isIgnoredTitle(_ rawTitle: String) -> Bool {
        let lower = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.isEmpty || lower == "no page"
    }

    public static func utcDateString(daysOffset: Int = 0, from date: Date = .now) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let shifted = cal.date(byAdding: .day, value: daysOffset, to: date) ?? date
        let c = cal.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    public static func parseDiscoveryTSV(_ text: String, into dayPages: inout [String: PageDayMetrics]) throws {
        let rows = try parseTSVRows(text, requiredColumns: ["event", "page title", "counts"])
        for row in rows {
            let title = row["page title"] ?? ""
            if isIgnoredTitle(title) { continue }
            let event = (row["event"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let pageType = (row["page type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let count = parseInt(row["counts"])
            let unique = parseInt(row["unique counts"])
            let source = row["source type"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard count > 0 || unique > 0 else { continue }

            let key = canonicalPageKey(title)
            if event == "page view" {
                guard pageType.isEmpty || pageType == "product page" || pageType == "store sheet" else { continue }
                dayPages[key, default: PageDayMetrics()].addDiscovery(impressions: 0, views: count, uniqueViews: unique, source: source)
            } else if event == "impression" {
                guard pageType.isEmpty || pageType == "product page" || pageType == "store sheet" else { continue }
                dayPages[key, default: PageDayMetrics()].addDiscovery(impressions: count, views: 0, uniqueViews: 0, source: nil)
            }
        }
    }

    public static func parseDownloadsTSV(_ text: String, into dayPages: inout [String: PageDayMetrics]) throws {
        let rows = try parseTSVRows(text, requiredColumns: ["download type", "page title", "counts"])
        for row in rows {
            let title = row["page title"] ?? ""
            if isIgnoredTitle(title) { continue }
            let dlType = (row["download type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // Strictly exclude Auto-update, Manual update, and Restore so OS updates never inflate CPP acquisition or CVR.
            guard dlType == "first-time download" || dlType == "redownload" else { continue }
            let count = parseInt(row["counts"])
            guard count > 0 else { continue }
            let source = row["source type"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = canonicalPageKey(title)
            dayPages[key, default: PageDayMetrics()].addDownload(downloads: count, source: source)
        }
    }

    /// Parses TSV using case-insensitive column headers (Apple warns column order may shift over time).
    public static func parseTSVRows(_ text: String, requiredColumns: [String]) throws -> [[String: String]] {
        let clean = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = clean.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let headerLine = lines.first else { return [] }
        let headers = headerLine.split(separator: "\t", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        for req in requiredColumns where !headers.contains(req) {
            throw WireError("cpp_bad_tsv", "Analytics TSV missing column \(req)")
        }
        var out: [[String: String]] = []
        out.reserveCapacity(max(0, lines.count - 1))
        for line in lines.dropFirst() {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            var dict: [String: String] = [:]
            for (i, h) in headers.enumerated() where i < parts.count {
                dict[h] = parts[i].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            out.append(dict)
        }
        return out
    }

    public static func parseInt(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let clean = raw.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(clean) ?? Int(Double(clean) ?? 0)
    }

    public static func aggregateWindow(cache: DailyCache, pageKey: String, cutoffDay: String) -> PageDayMetrics {
        var total = PageDayMetrics()
        for (date, map) in cache.days where date >= cutoffDay {
            guard let m = map[pageKey] else { continue }
            total.impressions += m.impressions
            total.views += m.views
            total.uniqueViews += m.uniqueViews
            total.downloads += m.downloads
            for (s, c) in m.viewSources { total.viewSources[s, default: 0] += c }
            for (s, c) in m.downloadSources { total.downloadSources[s, default: 0] += c }
        }
        return total
    }

    public static func safeCVR(downloads: Int, views: Int) -> Double? {
        guard views > 0 else { return nil }
        let ratio = Double(downloads) / Double(views)
        guard ratio.isFinite else { return nil }
        return (ratio * 10_000).rounded() / 10_000
    }

    public static func topSource(for m: PageDayMetrics) -> String? {
        let pool = m.viewSources.isEmpty ? m.downloadSources : m.viewSources
        return pool.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key
    }

    public static func pruneDailyCache(_ cache: inout DailyCache, from date: Date = .now) {
        let cutoff = utcDateString(daysOffset: -retentionDays, from: date)
        cache.days = cache.days.filter { $0.key >= cutoff }
        cache.doneInstances = cache.doneInstances.filter { $0.value >= cutoff }
    }
}
