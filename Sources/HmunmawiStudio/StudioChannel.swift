import Foundation

/// A Short on the channel that wasn't made here (or whose folder is gone): shown, never changed.
public struct ChannelShort: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    /// When it goes or went public.
    public var publicAt: Date?
    public var isPublic: Bool
    public var views: Int?
    public init(id: String, title: String, publicAt: Date?, isPublic: Bool, views: Int? = nil) {
        self.id = id; self.title = title; self.publicAt = publicAt; self.isPublic = isPublic; self.views = views
    }
}

extension YouTubeClient {
    /// From this day on YouTube counts upright and square videos of up to three minutes as Shorts; before, up to one minute.
    static let longShortsFrom = Date(timeIntervalSince1970: 1_728_950_400)   // 15 October 2024

    /// "PT1M5S" in seconds.
    static func seconds(_ iso: String) -> Int? {
        guard let m = iso.wholeMatch(of: /PT(?:(\d{1,4})H)?(?:(\d{1,4})M)?(?:(\d{1,5})S)?/), iso.count > 2 else { return nil }
        func n(_ s: Substring?) -> Int { s.flatMap { Int($0) } ?? 0 }
        return n(m.1) * 3_600 + n(m.2) * 60 + n(m.3)
    }

    /// YouTube names no field for it, so its own rule is used: shape, length and day of the upload.
    static func isShort(seconds: Int, width: Double, height: Double, uploaded: Date) -> Bool {
        seconds > 0 && width > 0 && height >= width && seconds <= (uploaded >= longShortsFrom ? 180 : 60)
    }

    /// The Shorts among the channel's newest 200 uploads that are public or scheduled. Two small questions per 50 videos.
    func shorts(_ channel: YouTubeChannel) async throws -> [ChannelShort] {
        guard let list = channel.uploads else { return [] }
        var out: [ChannelShort] = [], page: String?
        for _ in 0..<4 {
            var ask = ["part": "contentDetails", "playlistId": list, "maxResults": "50"]
            ask["pageToken"] = page
            let (data, answer) = try await call("GET", "/youtube/v3/playlistItems", ask)
            guard answer.statusCode == 200 else { throw YouTubeProblem(text: "YouTube answered: \(Self.reason(data, answer.statusCode))", status: answer.statusCode) }
            let body = Self.object(data)
            let ids = (body["items"] as? [[String: Any]] ?? []).compactMap { ($0["contentDetails"] as? [String: Any])?["videoId"] as? String }.filter(Self.isVideoID)
            guard !ids.isEmpty else { break }
            // The size of the player tells the shape; it is given only when a height is asked for.
            let videos = try await read("videos", ["part": "snippet,contentDetails,status,statistics,player", "id": ids.joined(separator: ","), "maxHeight": "720"])
            out += videos.compactMap(Self.short)
            page = body["nextPageToken"] as? String
            if page == nil { break }
        }
        return out
    }

    private static func short(_ v: [String: Any]) -> ChannelShort? {
        func number(_ a: Any?) -> Double { (a as? NSNumber)?.doubleValue ?? (a as? String).flatMap(Double.init) ?? 0 }
        let about = v["snippet"] as? [String: Any], status = v["status"] as? [String: Any], player = v["player"] as? [String: Any]
        guard let id = v["id"] as? String, isVideoID(id), let uploaded = (about?["publishedAt"] as? String).flatMap(date),
              let length = ((v["contentDetails"] as? [String: Any])?["duration"] as? String).flatMap(seconds),
              isShort(seconds: length, width: number(player?["embedWidth"]), height: number(player?["embedHeight"]), uploaded: uploaded) else { return nil }
        let waits = (status?["publishAt"] as? String).flatMap(date), privacy = status?["privacyStatus"] as? String
        guard privacy == "public" || (privacy == "private" && waits != nil) else { return nil }
        return ChannelShort(id: id, title: StudioScript.clean(about?["title"] as? String ?? "", 100), publicAt: privacy == "public" ? uploaded : waits, isPublic: privacy == "public",
                            views: privacy == "public" ? ((v["statistics"] as? [String: Any])?["viewCount"] as? String).flatMap(Int.init) : nil)
    }
}

extension PostingPlan {
    /// Days of the plan in the next week on which nothing is scheduled. Any time on that day counts.
    public func empty(after now: Date, scheduled: [Date], days ahead: Int = 7, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: now)
        return (0..<ahead).compactMap { n -> Date? in
            guard let day = calendar.date(byAdding: .day, value: n, to: start), days.contains(calendar.component(.weekday, from: day)),
                  let time = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day),
                  time > now.addingTimeInterval(StudioRules.leadTime), !scheduled.contains(where: { calendar.isDate($0, inSameDayAs: day) }) else { return nil }
            return time
        }
    }
}

extension StudioEngine {
    static let channelPause: TimeInterval = 3_600

    /// Shorts on the channel that aren't in Studio's own list. Asked at most once an hour; a problem leaves the last answer.
    public func elsewhere(ask: Bool = true) async -> [ChannelShort] {
        let now = tools.now()
        if ask, tools.youTube.hasSignIn, channelAsked.map({ now.timeIntervalSince($0) > Self.channelPause || now < $0 }) ?? true {
            channelAsked = now
            let you = tools.youTube
            let t = Task { try await you.shorts(try await you.channel()) }
            channelTask = t
            do { channelShorts = try await t.value; channelKnown = true } catch { if error is URLError || error is CancellationError { channelAsked = nil } }
            channelTask = nil
        } else if let t = channelTask { _ = try? await t.value }   // somebody else is asking right now
        let mine = Set(table.values.filter { $0.removed != true }.compactMap(\.videoID))
        return channelShorts.filter { !mine.contains($0.id) }.map { s in
            var s = s
            if !s.isPublic, let at = s.publicAt, at <= now { s.isPublic = true }   // its time came since we asked
            return s
        }
    }

    /// Days of the plan in the next week without a scheduled Short, whoever made it. Nil: not known (no plan, no channel answer).
    public func emptyDays(ask: Bool = true) async -> [Date]? {
        guard let plan = tools.settings().plan, !plan.days.isEmpty else { return nil }
        let others = await elsewhere(ask: ask)
        guard channelKnown else { return nil }
        let mine = table.values.filter { $0.state.isOnYouTube || [.approved, .uploading].contains($0.state) }.compactMap(\.publicAt)
        return plan.empty(after: tools.now(), scheduled: mine + others.compactMap(\.publicAt))
    }

    /// The owner set the related video in YouTube Studio, or doesn't want one. YouTube lets no app do it.
    public func relatedDone(_ id: String) throws -> Short {
        try change(id) { s in
            guard s.state.isOnYouTube else { throw StudioError("That isn't possible at this step.") }
            s.related = true
        }
    }
}

// MARK: Changing what is scheduled

extension YouTubeClient {
    /// Changing videos that are on YouTube already. Asked for only when the owner wants it.
    static let changing = "https://www.googleapis.com/auth/youtube.force-ssl"
    static func mayChange(_ rights: Set<String>) -> Bool { rights.contains(changing) || rights.contains(wide) }
    func mayChange() async throws -> Bool { Self.mayChange(try await access().rights) }

    /// Changes a video that is still private. YouTube clears what an update leaves out, so its own values are read first and
    /// sent back. `publicAt` nil takes the time away; the video then stays private.
    func update(_ id: String, publicAt: Date?, aiMark: Bool, text: (title: String, about: String)?) async throws {
        guard Self.isVideoID(id), let item = try await read("videos", ["part": "snippet,status", "id": id]).first,
              let status = item["status"] as? [String: Any], let about = item["snippet"] as? [String: Any] else { throw YouTubeProblem(text: "YouTube doesn't have this video.", status: 404) }
        // Never near its time: an update that arrives late would make a public video private again.
        let due = (status["publishAt"] as? String).flatMap(Self.date)
        guard status["privacyStatus"] as? String == "private", due.map({ $0 > clock().addingTimeInterval(300) }) ?? true else {
            throw YouTubeProblem(text: "This video is public or about to be, so Studio leaves it alone. Change it in YouTube Studio.", status: 409)
        }
        // The AI mark is always sent, because YouTube clears it otherwise. One that was added there stays.
        var new: [String: Any] = ["privacyStatus": "private", "containsSyntheticMedia": aiMark || status["containsSyntheticMedia"] as? Bool == true]
        for k in ["embeddable", "license", "publicStatsViewable", "selfDeclaredMadeForKids"] { new[k] = status[k] }
        new["publishAt"] = publicAt?.formatted(.iso8601)
        var body: [String: Any] = ["id": id, "status": new], parts = "status"
        if let text {
            var snippet: [String: Any] = ["title": text.title, "description": text.about, "categoryId": about["categoryId"] ?? "22"]
            for k in ["tags", "defaultLanguage", "defaultAudioLanguage"] { snippet[k] = about[k] }
            body["snippet"] = snippet; parts = "snippet,status"
        }
        let (data, answer) = try await call("PUT", "/youtube/v3/videos", ["part": parts], body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]))
        guard answer.statusCode == 200 else { throw YouTubeProblem(text: "YouTube didn't change it: \(Self.reason(data, answer.statusCode))", status: answer.statusCode) }
    }
}

extension StudioEngine {
    /// Nil: Google can't be asked right now.
    public func mayChange() async -> Bool? { tools.youTube.hasSignIn ? try? await tools.youTube.mayChange() : false }

    private func scheduled(_ id: String) throws -> (Short, String) {
        let s = try load(id).short
        guard s.state == .scheduled, let video = s.upload?.videoID else { throw StudioError("Only a Short that is scheduled can be changed here.") }
        return (s, video)
    }

    /// Sends one change and believes only what YouTube shows afterwards, also when the answer got lost.
    private func apply(_ id: String, _ video: String, _ at: Date?, _ text: (title: String, about: String)?) async throws {
        guard !changing.contains(video) else { throw StudioError("YouTube is being asked already.") }
        changing.insert(video); defer { changing.remove(video) }
        guard try await tools.youTube.mayChange() else { throw StudioError("The Google sign-in may not change videos. Allow it first.") }
        // Written down first: if the app ends in between, its old time isn't trusted until YouTube was asked.
        let aiMark = try change(id) { $0.unsettled = true }.upload?.approval.aiMark ?? true
        do { try await sendAndLook(video, at, aiMark, text) } catch { await settle(id, video); throw error }
    }

    private func sendAndLook(_ video: String, _ at: Date?, _ aiMark: Bool, _ text: (title: String, about: String)?) async throws {
        var problem: (any Error)?
        do { try await tools.youTube.update(video, publicAt: at, aiMark: aiMark, text: text) } catch { problem = error }
        if let p = problem as? YouTubeProblem, p.status < 500 { throw p }   // YouTube said no: nothing changed there
        guard let seen = try await tools.youTube.look(video) else { throw StudioError("YouTube doesn't have this video.") }
        let timeFits = at.map { t in seen.publishAt.map { abs($0.timeIntervalSince(t)) <= 60 } ?? false } ?? (seen.publishAt == nil)
        let textFits = text.map { seen.title == $0.title && Self.same(seen.about, $0.about) } ?? true
        guard seen.isPrivate, timeFits, textFits else {
            if let problem { throw problem }
            throw StudioError("YouTube didn't take the change. Please look in YouTube Studio.")
        }
    }

    static func same(_ a: String?, _ b: String) -> Bool {
        func plain(_ s: String) -> String { s.replacing("\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        return plain(a ?? "") == plain(b)
    }

    /// Takes over what YouTube shows after a change whose end isn't known. Without an answer it stays open.
    private func settle(_ id: String, _ video: String) async {
        guard let seen = try? await tools.youTube.look(video) else { return }
        _ = try? change(id) { s in
            s.unsettled = nil
            if let t = seen.title, !t.isEmpty { s.title = t; s.upload?.approval.title = t }
            if let t = seen.about, !Self.same(t, s.about) { s.about = t; s.upload?.approval.about = t }
            if seen.privacy == "public" { s.state = .public; s.held = nil; return }
            if let at = seen.publishAt { s.held = nil; s.publicAt = at; s.upload?.approval.publicAt = at } else { s.held = true; s.publicAt = nil }
        }
    }

    /// Changes that were cut off are settled by asking YouTube. Costs nothing when there are none.
    public func settleChanges() async {
        for row in table.values where row.state == .scheduled && row.publicAt == nil && row.removed != true {
            guard let video = row.videoID, !changing.contains(video), let s = try? load(row.id).short, s.unsettled == true else { continue }
            await settle(row.id, video)
        }
    }

    /// The owner's click: another public time, and the title and text with it. Only the page calls it.
    public func reschedule(_ id: String, at: Date, title: String, about: String) async throws -> Short {
        let (s, video) = try scheduled(id)
        guard at >= tools.now().addingTimeInterval(StudioRules.leadTime) else { throw StudioError("The public time must be at least 15 minutes away.") }
        let title = StudioScript.clean(title, 300), about = String(about.prefix(10_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = StudioRules.textProblem(title: title, about: about) { throw StudioError(p) }
        if let p = tools.wordProblem(title + "\n" + about) { throw StudioError("Words you never use: \(p)") }
        try await apply(id, video, at, title != s.title || about != s.about ? (title, about) : nil)
        return try change(id) { s in
            s.title = title; s.about = about; s.publicAt = at; s.held = nil; s.unsettled = nil; s.note = nil
            s.upload?.approval.publicAt = at; s.upload?.approval.title = title; s.upload?.approval.about = about
        }
    }

    /// The owner's click: it stays on YouTube, private and without a time.
    public func unschedule(_ id: String) async throws -> Short {
        let (_, video) = try scheduled(id)
        try await apply(id, video, nil, nil)
        return try change(id) { $0.held = true; $0.unsettled = nil; $0.publicAt = nil; $0.note = nil }
    }
}
