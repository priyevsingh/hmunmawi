import Foundation
import HmunmawiPluginKit

/// Fetches, caches, and delegates Custom Product Page (CPP) metrics aggregation to `CppAnalyticsMath`.
enum CppAnalytics {
    typealias CustomPageMeta = CppAnalyticsMath.CustomPageMeta
    typealias PageDayMetrics = CppAnalyticsMath.PageDayMetrics
    typealias DailyCache = CppAnalyticsMath.DailyCache

    static let v1 = "https://api.appstoreconnect.apple.com/v1"
    static let discoveryReportName = "App Store Discovery and Engagement Detailed"
    static let downloadsReportName = "App Downloads Detailed"
    static let maxInstancesPerPoll = 10
    static let maxReportIDCacheAge: TimeInterval = 14 * 86_400

    struct ReportIDCache: Codable, Sendable {
        let requestID: String
        let discoveryReportID: String?
        let downloadsReportID: String?
        let savedAt: Double
    }

    struct CachedPagesFile: Codable, Sendable {
        let day: String
        let pages: [CustomPageMeta]
    }

    enum ReportKind: String {
        case discovery = "disc"
        case downloads = "dl"
    }

    struct SyncOutcome: Sendable {
        let event: PluginEvent?
        let doneForToday: Bool
        let watchStatus: String
    }

    static func todaySlot(from date: Date = .now) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let day = CppAnalyticsMath.utcDateString(from: date)
        let hour = cal.component(.hour, from: date)
        return "\(day)-\(hour / 6)"
    }

    static func slotDue(_ appID: String, slot: String = todaySlot()) -> Bool {
        let f = State.file("hm-cpp-slot-\(appID)")
        return (try? String(contentsOf: f, encoding: .utf8)) != slot
    }

    static func markSlotDone(_ appID: String, slot: String = todaySlot()) {
        Pending.note(State.file("hm-cpp-slot-\(appID)"), slot)
    }

    static func savePages(_ pages: [CustomPageMeta], appID: String, day: String = CppAnalyticsMath.utcDateString()) {
        let payload = CachedPagesFile(day: day, pages: pages)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        _ = StateFile.write(data, to: State.file("cpp-pages-\(appID).json"))
    }

    static func loadTodayPages(appID: String, day: String = CppAnalyticsMath.utcDateString()) -> [CustomPageMeta]? {
        guard let data = try? Data(contentsOf: State.file("cpp-pages-\(appID).json")),
              let decoded = try? JSONDecoder().decode(CachedPagesFile.self, from: data),
              decoded.day == day else { return nil }
        return decoded.pages
    }

    static func paged(_ firstURL: String, maxPages: Int = 5, get: Watch.Get) async throws -> [JSONValue] {
        var out: [JSONValue] = []
        var next: String? = firstURL
        var pages = 0
        while let url = next, pages < maxPages {
            pages += 1
            let res = try await get(url)
            out += res[path: "data"]?.array ?? []
            next = res[path: "links.next"]?.string.flatMap { $0.hasPrefix("https://api.appstoreconnect.apple.com/") ? $0 : nil }
        }
        return out
    }

    static func sync(appID: String, app: String, core: Core, get: Watch.Get) async throws -> SyncOutcome {
        let pages: [CustomPageMeta]
        if let cached = loadTodayPages(appID: appID) {
            pages = cached
        } else {
            let rawPages: [JSONValue]
            do {
                rawPages = try await paged("\(v1)/apps/\(appID)/appCustomProductPages?limit=50", maxPages: 4, get: get)
            } catch {
                let text = String(describing: error)
                if text.contains("404") || text.contains("NOT_FOUND") {
                    savePages([], appID: appID)
                    return SyncOutcome(event: nil, doneForToday: true, watchStatus: "not used")
                }
                throw error
            }
            pages = rawPages.compactMap { x -> CustomPageMeta? in
                guard let name = x[path: "attributes.name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
                let visible = x[path: "attributes.visible"] != .bool(false)
                return CustomPageMeta(name: name, visible: visible, url: x[path: "attributes.url"]?.string)
            }
            savePages(pages, appID: appID)
        }

        guard !pages.isEmpty else {
            return SyncOutcome(event: nil, doneForToday: true, watchStatus: "ok")
        }

        var cache = loadDailyCache(appID: appID)
        let reqs = try await paged("\(v1)/apps/\(appID)/analyticsReportRequests?filter%5BaccessType%5D=ONGOING&limit=50", maxPages: 2, get: get)

        let activeReq = reqs.first { $0[path: "attributes.stoppedDueToInactivity"] != .bool(true) }
        guard let requestID = activeReq?[path: "id"]?.string else {
            let stopped = reqs.contains { $0[path: "attributes.stoppedDueToInactivity"] == .bool(true) }
            let requestedRecently: Bool = {
                guard let raw = try? String(contentsOf: State.file("cpp-requested-\(appID)"), encoding: .utf8),
                      let ts = Double(raw) else { return false }
                return Date.now.timeIntervalSince1970 - ts < 7 * 86_400
            }()
            let state = stopped ? "stopped_inactivity" : (requestedRecently ? "pending_first_report" : "not_enabled")
            let event = buildEvent(appID: appID, app: app, pages: pages, cache: cache, state: state, pendingDays: 0, blockedHost: nil)
            markSlotDone(appID)
            return SyncOutcome(event: event, doneForToday: state != "pending_first_report", watchStatus: "ok")
        }

        try? FileManager.default.removeItem(at: State.file("cpp-requested-\(appID)"))

        var reportIDs = loadReportIDs(appID: appID, requestID: requestID)
        if reportIDs == nil {
            let reports = try await paged("\(v1)/analyticsReportRequests/\(requestID)/reports?limit=200", maxPages: 4, get: get)
            var discID: String?
            var dlID: String?
            for r in reports {
                let name = (r[path: "attributes.name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if name.caseInsensitiveCompare(discoveryReportName) == .orderedSame { discID = r[path: "id"]?.string }
                else if name.caseInsensitiveCompare(downloadsReportName) == .orderedSame { dlID = r[path: "id"]?.string }
            }
            if discID != nil || dlID != nil {
                let saved = ReportIDCache(requestID: requestID, discoveryReportID: discID, downloadsReportID: dlID, savedAt: Date.now.timeIntervalSince1970)
                saveReportIDs(saved, appID: appID)
                reportIDs = saved
            }
        }

        guard let ids = reportIDs, (ids.discoveryReportID != nil || ids.downloadsReportID != nil) else {
            let event = buildEvent(appID: appID, app: app, pages: pages, cache: cache, state: "pending_first_report", pendingDays: 0, blockedHost: nil)
            markSlotDone(appID)
            return SyncOutcome(event: event, doneForToday: false, watchStatus: "ok")
        }

        struct PendingInstance {
            let kind: ReportKind
            let instanceID: String
            let processingDate: String
            var instanceKey: String { "\(kind.rawValue)|\(instanceID)" }
        }

        func listInstances(reportID: String?, kind: ReportKind) async throws -> (items: [PendingInstance], total: Int, notFound: Bool) {
            guard let rid = reportID else { return ([], 0, false) }
            let list: [JSONValue]
            do {
                list = try await paged("\(v1)/analyticsReports/\(rid)/instances?filter%5Bgranularity%5D=DAILY&limit=35", maxPages: 2, get: get)
            } catch {
                let t = String(describing: error)
                if t.contains("404") || t.contains("NOT_FOUND") { return ([], 0, true) }
                throw error
            }
            var found: [PendingInstance] = []
            var count = 0
            for inst in list {
                guard let iid = inst[path: "id"]?.string,
                      let date = inst[path: "attributes.processingDate"]?.string.map({ String($0.prefix(10)) }),
                      date.count == 10 else { continue }
                count += 1
                let item = PendingInstance(kind: kind, instanceID: iid, processingDate: date)
                if cache.doneInstances[item.instanceKey] == nil { found.append(item) }
            }
            return (found, count, false)
        }

        var uncached: [PendingInstance] = []
        var totalAppleInstances = 0
        var resetIDCache = false

        let discRes = try await listInstances(reportID: ids.discoveryReportID, kind: .discovery)
        uncached += discRes.items; totalAppleInstances += discRes.total; resetIDCache = resetIDCache || discRes.notFound
        if !RateLimit.tight {
            let dlRes = try await listInstances(reportID: ids.downloadsReportID, kind: .downloads)
            uncached += dlRes.items; totalAppleInstances += dlRes.total; resetIDCache = resetIDCache || dlRes.notFound
        }
        if resetIDCache {
            try? FileManager.default.removeItem(at: State.file("cpp-report-ids-\(appID).json"))
        }

        uncached.sort { a, b in
            if a.processingDate != b.processingDate { return a.processingDate > b.processingDate }
            return a.kind.rawValue < b.kind.rawValue
        }

        var downloadedInstances = 0
        var blockedHost: String?
        var hitTooLarge = false
        var fetchError: (any Error)?

        // Apple's pre-signed segment URLs expire in ~5 minutes, so fetch segments and download one instance at a time.
        for item in uncached {
            guard downloadedInstances < maxInstancesPerPoll, Budget.left, !RateLimit.tight else { break }
            do {
                let segs = try await paged("\(v1)/analyticsReportInstances/\(item.instanceID)/segments?limit=50", maxPages: 2, get: get)
                var dayPages: [String: PageDayMetrics] = cache.days[item.processingDate] ?? [:]
                for seg in segs {
                    guard let segURL = seg[path: "attributes.url"]?.string,
                          let parsedURL = URL(string: segURL),
                          parsedURL.scheme?.lowercased() == "https",
                          parsedURL.host()?.lowercased() != "api.appstoreconnect.apple.com"
                    else { continue }

                    let tsvText = try await fetchSegmentTSV(url: segURL, host: parsedURL.host()?.lowercased() ?? "", core: core)
                    switch item.kind {
                    case .discovery: try CppAnalyticsMath.parseDiscoveryTSV(tsvText, into: &dayPages)
                    case .downloads: try CppAnalyticsMath.parseDownloadsTSV(tsvText, into: &dayPages)
                    }
                }
                cache.days[item.processingDate] = dayPages
                cache.doneInstances[item.instanceKey] = item.processingDate
                CppAnalyticsMath.pruneDailyCache(&cache)
                saveDailyCache(cache, appID: appID)
                downloadedInstances += 1
            } catch let w as WireError where w.code == "blocked_host" {
                blockedHost = w.message.split(separator: " ").first.map(String.init) ?? "unknown"
                break
            } catch let w as WireError where w.code == "too_large" {
                hitTooLarge = true
                core.log("cpp analytics segment over 20 MB for app \(appID) on \(item.processingDate)")
                break
            } catch {
                fetchError = error
                break
            }
        }

        let remainingCount = max(0, uncached.count - downloadedInstances)
        let latestCached = cache.days.keys.max()
        let yesterday = CppAnalyticsMath.utcDateString(daysOffset: -1)

        let state: String
        if blockedHost != nil { state = "blocked_host" }
        else if cache.days.isEmpty && totalAppleInstances == 0 { state = "pending_first_report" }
        else { state = "ready" }

        let event = buildEvent(appID: appID, app: app, pages: pages, cache: cache, state: state, pendingDays: remainingCount, blockedHost: blockedHost)
        let caughtUp = remainingCount == 0 && (latestCached ?? "") >= yesterday && fetchError == nil && !hitTooLarge && blockedHost == nil
        if (state == "ready" || state == "pending_first_report") && remainingCount == 0 {
            markSlotDone(appID)
        }
        if let blockedHost {
            return SyncOutcome(event: event, doneForToday: true, watchStatus: "blocked host \(blockedHost)")
        }
        if let fetchError, cache.days.isEmpty { throw fetchError }
        return SyncOutcome(event: event, doneForToday: caughtUp, watchStatus: hitTooLarge ? "segment over 20 MB" : "ok")
    }

    private static func fetchSegmentTSV(url: String, host: String, core: Core) async throws -> String {
        let response = try await core.http(HTTPRequestSpec(url: url, headers: ["Accept": "application/a-gzip"]))
        guard response.status == 200 else {
            throw WireError("cpp_segment_failed", "Analytics segment returned HTTP \(response.status) from \(host)")
        }
        if let b64 = response.bodyBase64, let data = Data(base64Encoded: b64) {
            guard let raw = Sales.gunzip(data) ?? (data.starts(with: [0x1F, 0x8B]) ? nil : data),
                  let decoded = String(data: raw, encoding: .utf8)
            else {
                throw WireError("cpp_segment_corrupt", "Analytics segment could not be unpacked")
            }
            return decoded
        }
        return response.body ?? ""
    }

    static func windowJSON(_ m: PageDayMetrics) -> JSONValue {
        var obj: [String: JSONValue] = [
            "impressions": .number(Double(m.impressions)),
            "views": .number(Double(m.views)),
            "unique_views": .number(Double(m.uniqueViews)),
            "downloads": .number(Double(m.downloads)),
        ]
        obj["cvr"] = CppAnalyticsMath.safeCVR(downloads: m.downloads, views: m.views).map(JSONValue.number) ?? .null
        obj["top_source"] = CppAnalyticsMath.topSource(for: m).map(JSONValue.string) ?? .null
        return .object(obj)
    }

    static func buildEvent(appID: String, app: String, pages: [CustomPageMeta], cache: DailyCache,
                           state: String, pendingDays: Int, blockedHost: String?) -> PluginEvent {
        let cutoff7d = CppAnalyticsMath.utcDateString(daysOffset: -7)
        let cutoff30d = CppAnalyticsMath.utcDateString(daysOffset: -30)
        let def7 = CppAnalyticsMath.aggregateWindow(cache: cache, pageKey: "__default__", cutoffDay: cutoff7d)
        let def30 = CppAnalyticsMath.aggregateWindow(cache: cache, pageKey: "__default__", cutoffDay: cutoff30d)

        let pagePayloads: [JSONValue] = pages.map { p in
            let key = CppAnalyticsMath.canonicalPageKey(p.name)
            return .object([
                "name": .string(p.name),
                "visible": .bool(p.visible),
                "url": p.url.map(JSONValue.string) ?? .null,
                "w7": windowJSON(CppAnalyticsMath.aggregateWindow(cache: cache, pageKey: key, cutoffDay: cutoff7d)),
                "w30": windowJSON(CppAnalyticsMath.aggregateWindow(cache: cache, pageKey: key, cutoffDay: cutoff30d)),
            ])
        }

        var payload: [String: JSONValue] = [
            "app_id": .string(appID),
            "state": .string(state),
            "synced_days": .number(Double(cache.days.count)),
            "pending_days": .number(Double(pendingDays)),
            "latest_date": cache.days.keys.max().map(JSONValue.string) ?? .null,
            "default_page": .object(["w7": windowJSON(def7), "w30": windowJSON(def30)]),
            "pages": .array(pagePayloads),
        ]
        if let blockedHost { payload["blocked_host"] = .string(blockedHost) }

        return PluginEvent(
            kind: "cpp_analytics.snapshot",
            app: app,
            payload: .object(payload),
            occurredAt: Int64(Date.now.timeIntervalSince1970 * 1000),
            dedupeKey: "cpp-analytics-\(appID)"
        )
    }

    static func loadDailyCache(appID: String) -> DailyCache {
        guard let data = try? Data(contentsOf: State.file("cpp-daily-\(appID).json")),
              let decoded = try? JSONDecoder().decode(DailyCache.self, from: data) else {
            return DailyCache()
        }
        return decoded
    }

    static func saveDailyCache(_ cache: DailyCache, appID: String) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        _ = StateFile.write(data, to: State.file("cpp-daily-\(appID).json"))
    }

    static func loadReportIDs(appID: String, requestID: String) -> ReportIDCache? {
        guard let data = try? Data(contentsOf: State.file("cpp-report-ids-\(appID).json")),
              let decoded = try? JSONDecoder().decode(ReportIDCache.self, from: data),
              decoded.requestID == requestID,
              Date.now.timeIntervalSince1970 - decoded.savedAt < maxReportIDCacheAge else {
            return nil
        }
        return decoded
    }

    static func saveReportIDs(_ cache: ReportIDCache, appID: String) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        _ = StateFile.write(data, to: State.file("cpp-report-ids-\(appID).json"))
    }
}
