import Foundation

/// How many were still watching at each moment of a video, as YouTube's audience retention report gives it.
public struct WatchCurve: Sendable, Equatable {
    public struct Point: Sendable, Equatable, Identifiable {
        /// Seconds into the video.
        public let second: Double
        /// Compared with the start of the video: 1 = as many as at the start. More is possible when parts are watched again.
        public let share: Double
        public var id: Double { second }
    }
    public let points: [Point]
    /// The tenth of the video in which most viewers were lost; nil when no part stands out.
    public let drop: ClosedRange<Double>?
    /// When half of those at the start were gone; nil when they never were.
    public let half: Double?

    /// `rows`: part of the video that has passed (0.01 to 1) and the share watching then. Nil when there is too little to say anything.
    init?(_ rows: [(part: Double, watching: Double)], seconds: Double) {
        let good = rows.filter { $0.part > 0 && $0.part <= 1 && $0.watching.isFinite && (0...100).contains($0.watching) }.sorted { $0.part < $1.part }
        guard good.count >= 20, seconds.isFinite, seconds > 0, let start = good.first?.watching, start > 0 else { return nil }
        points = good.map { Point(second: $0.part * seconds, share: $0.watching / start) }
        let step = max(1, points.count / 10), p = points
        let worst = (0..<(p.count - step)).max { p[$0].share - p[$0 + step].share < p[$1].share - p[$1 + step].share }
        drop = worst.flatMap { p[$0].share - p[$0 + step].share >= 0.1 ? p[$0].second...p[$0 + step].second : nil }
        half = p.first { $0.share <= 0.5 }?.second
    }

    static func time(_ s: Double) -> String { let n = Int(s.rounded()); return "\(n / 60):\(n % 60 < 10 ? "0" : "")\(n % 60)" }

    /// In plain words, for the page and for agents.
    public var text: String {
        var t = drop.map { "The biggest drop is between \(Self.time($0.lowerBound)) and \(Self.time($0.upperBound))." } ?? "No part stands out as the place where viewers left."
        if let half { t += " Half of those at the start were gone by \(Self.time(half))." }
        else if let end = points.last?.share, end <= 1 { t += " At the end \(Int((end * 100).rounded()))% of those at the start were still watching." }
        return t
    }
}

/// Whether YouTube gives percent watched and drop-off.
public enum WatchedState: Sendable, Equatable {
    case unknown, fine
    /// The sign-in may not read the reports: views only.
    case noRight
    case problem(String)
}

extension StudioEngine {
    /// Reports run two to three days behind, so asking more often brings nothing.
    static let watchedPause: TimeInterval = 6 * 3_600
    /// Younger videos have no report yet.
    static let watchedDelay: TimeInterval = 2 * 86_400

    /// The sign-in changed: nothing of the one before is used any more.
    public func newSignIn() async {
        watchedAsked = nil; watchedState = .unknown; curves = [:]
        channelAsked = nil; channelShorts = []; channelKnown = false
        await tools.youTube.forget()
    }

    /// Percent watched of the newest public Shorts: one question for all of them, at most every six hours and only when the
    /// page is looked at. Without the right, or when YouTube says no, the views stay as they are.
    @discardableResult
    public func refreshWatched() async -> WatchedState {
        let now = tools.now()
        if let asked = watchedAsked, now.timeIntervalSince(asked) < Self.watchedPause, now >= asked { return watchedState }
        let mine = table.values.filter { $0.state == .public && $0.videoID != nil && now.timeIntervalSince($0.publicAt ?? .distantFuture) > Self.watchedDelay }
            .sorted { ($0.publicAt ?? .distantPast) > ($1.publicAt ?? .distantPast) }.prefix(50)
        guard let first = mine.compactMap(\.publicAt).min(), tools.youTube.hasSignIn else { return watchedState }
        guard mine.contains(where: { now.timeIntervalSince($0.watchedAt ?? .distantPast) > Self.watchedPause }) else { return watchedState }
        watchedAsked = now
        do {
            guard try await tools.youTube.mayReadReports() else { watchedState = .noRight; return .noRight }
            let found = try await tools.youTube.watched(mine.compactMap(\.videoID), since: first)
            for row in mine { if var r = table[row.id], let p = r.videoID.flatMap({ found[$0] }) { r.watched = p; r.watchedAt = now; keep(r) } }
            watchedState = .fine
        } catch is CancellationError { watchedAsked = nil } catch {
            if error is URLError { watchedAsked = nil }   // offline: the next look asks again
            watchedState = .problem(Self.plain(error))
        }
        return watchedState
    }

    /// Where viewers stopped, for one public Short. Nil: YouTube gives nothing for it (yet).
    public func whereTheyStopped(_ id: String) async throws -> WatchCurve? {
        let now = tools.now()
        if let c = curves[id], now.timeIntervalSince(c.asked) < Self.watchedPause, now >= c.asked { return c.curve }
        guard let row = table[id], row.state.isOnYouTube, let video = row.videoID, let since = row.publicAt else { throw StudioError("This Short isn't public yet.") }
        guard now.timeIntervalSince(since) > Self.watchedDelay else { return nil }
        guard let seconds = try load(id).short.checks?.seconds else { return nil }
        guard try await tools.youTube.mayReadReports() else { throw StudioError(Self.noReportsText) }
        let curve = WatchCurve(try await tools.youTube.retention(video, since: since), seconds: seconds)
        curves[id] = (now, curve)
        return curve
    }

    public static let noReportsText = "The Google sign-in may not read YouTube's reports, so only views are shown. Sign in again in Studio settings and allow them."
}

// MARK: YouTube's reports

extension YouTubeClient {
    static let reportsHost = "youtubeanalytics.googleapis.com"
    /// Percent watched and drop-off. Google asks for youtube.readonly beside it.
    static let reports = "https://www.googleapis.com/auth/yt-analytics.readonly"

    static func mayReadReports(_ rights: Set<String>) -> Bool { rights.contains(reports) && (rights.contains(wide) || rights.contains(needed[1])) }

    /// Rows as YouTube gives them, by column name. No rows at all means: no data.
    private func report(_ query: [String: String], since: Date) async throws -> [[String: Any]] {
        func day(_ d: Date) -> String { d.formatted(.iso8601.year().month().day()) }
        var all = query
        all["ids"] = "channel==MINE"; all["startDate"] = day(since.addingTimeInterval(-86_400)); all["endDate"] = day(clock())   // YouTube's days are not ours
        let (data, answer) = try await call("GET", "/v2/reports", all, host: Self.reportsHost)
        guard answer.statusCode == 200 else {
            let hint = answer.statusCode == 403 ? " Is the YouTube Analytics API turned on in your Google project?" : ""
            throw YouTubeProblem(text: "YouTube gave no report: \(Self.reason(data, answer.statusCode)).\(hint)", status: answer.statusCode)
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let names = (body["columnHeaders"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "" }
        return (body["rows"] as? [[Any]] ?? []).filter { $0.count == names.count }.map { Dictionary(zip(names, $0), uniquingKeysWith: { a, _ in a }) }
    }

    /// Average percent watched by video id. Above 100 is possible: Shorts play again by themselves.
    func watched(_ ids: [String], since: Date) async throws -> [String: Double] {
        let ids = ids.filter(Self.isVideoID).prefix(50)
        guard !ids.isEmpty else { return [:] }
        return try await report(["dimensions": "video", "metrics": "views,averageViewPercentage", "filters": "video==" + ids.joined(separator: ","), "sort": "-views", "maxResults": "50"], since: since)
            .reduce(into: [:]) { out, r in
                if let id = r["video"] as? String, ids.contains(id), let v = (r["views"] as? NSNumber)?.doubleValue, v > 0,
                   let p = (r["averageViewPercentage"] as? NSNumber)?.doubleValue, p.isFinite, (0...10_000).contains(p) { out[id] = p }
            }
    }

    func retention(_ id: String, since: Date) async throws -> [(part: Double, watching: Double)] {
        guard Self.isVideoID(id) else { return [] }
        return try await report(["dimensions": "elapsedVideoTimeRatio", "metrics": "audienceWatchRatio", "filters": "video==\(id)"], since: since).compactMap { r in
            guard let part = (r["elapsedVideoTimeRatio"] as? NSNumber)?.doubleValue, let w = (r["audienceWatchRatio"] as? NSNumber)?.doubleValue else { return nil }
            return (part, w)
        }
    }

    static func isVideoID(_ id: String) -> Bool { id.wholeMatch(of: /[A-Za-z0-9_-]{5,32}/) != nil }
}
