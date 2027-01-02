import Foundation

public protocol StudioTransport: Sendable {
    /// Never follows a redirect.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct YouTubeChannel: Sendable, Equatable, Codable {
    public var id: String
    public var title: String
    var uploads: String?
    public init(id: String, title: String, uploads: String? = nil) { self.id = id; self.title = title; self.uploads = uploads }
}

/// A problem YouTube or Google named. `reached` is false when the request surely never arrived or wasn't answered.
public struct YouTubeProblem: Error, Sendable, Equatable {
    public var text: String
    public var status: Int
}

/// Talks to YouTube with the Google sign-in the user saved or made for Studio. Reads it, never rewrites it. Only fixed Google
/// hosts: the sign-in goes to Google's token address, the short-lived pass only to YouTube's two API hosts.
public actor YouTubeClient {
    static let tokenAddress = URL(string: "https://oauth2.googleapis.com/token")!
    static let revokeAddress = URL(string: "https://oauth2.googleapis.com/revoke")!
    static let host = "www.googleapis.com"
    static let needed = ["https://www.googleapis.com/auth/youtube.upload", "https://www.googleapis.com/auth/youtube.readonly"]
    /// The wide right covers both.
    static let wide = "https://www.googleapis.com/auth/youtube"
    /// A multiple of 256 KB, as Google asks. This much of a video is in memory at most.
    public static let pieceBytes = 8 * 1_024 * 1_024

    private let signIn: @Sendable () -> String?
    private let transport: any StudioTransport
    private let now: @Sendable () -> Date
    private var pass: (token: String, until: Date, rights: Set<String>)?
    /// Counts sign-ins, so a pass asked for with the one before is never kept.
    private var turn = 0

    public init(signIn: @escaping @Sendable () -> String?, transport: any StudioTransport, now: @escaping @Sendable () -> Date = { .now }) {
        self.signIn = signIn; self.transport = transport; self.now = now
    }

    public nonisolated var hasSignIn: Bool { !(signIn() ?? "").isEmpty }
    public func forget() { pass = nil; turn += 1 }
    func clock() -> Date { now() }

    static func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }

    static func reason(_ data: Data, _ status: Int) -> String {
        let e = object(data)["error"] as? [String: Any]
        let text = (e?["message"] as? String) ?? (object(data)["error_description"] as? String) ?? "status \(status)"
        return StudioScript.clean(text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression), 200)
    }

    /// A form sent in the request's body: nothing of it is ever in an address.
    static func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        func enc(_ t: String) -> String { t.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.sorted { $0.key < $1.key }.map { "\($0.key)=\(enc($0.value))" }.joined(separator: "&").utf8)
        return r
    }

    func access() async throws -> (token: String, rights: Set<String>) {
        if let pass, pass.until > now() { return (pass.token, pass.rights) }
        guard let text = signIn(), let info = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let id = info["client_id"] as? String, let secret = info["client_secret"] as? String, let refresh = info["refresh_token"] as? String else {
            throw YouTubeProblem(text: "No Google sign-in is saved.", status: 0)
        }
        let mine = turn
        let (data, answer) = try await transport.send(Self.form(Self.tokenAddress, ["grant_type": "refresh_token", "client_id": id, "client_secret": secret, "refresh_token": refresh]))
        let body = Self.object(data)
        guard answer.statusCode == 200, let token = body["access_token"] as? String else {
            let over = body["error"] as? String == "invalid_grant" ? " Sign in again in Studio settings." : ""
            throw YouTubeProblem(text: "Google refused the saved sign-in (\(Self.reason(data, answer.statusCode))).\(over)", status: answer.statusCode)
        }
        let rights = Set((body["scope"] as? String ?? "").split(separator: " ").map(String.init))
        if mine == turn { pass = (token, now().addingTimeInterval(min(3_000, (body["expires_in"] as? Double ?? 3_600) - 300)), rights) }
        return (token, rights)
    }

    /// Nil when the saved sign-in may upload; else the reason in plain words.
    public func missingRights() async throws -> String? {
        let rights = try await access().rights
        if rights.contains(Self.wide) || rights.isSuperset(of: Self.needed) { return nil }
        return "The saved Google sign-in may not upload videos. It needs the rights youtube.upload and youtube.readonly."
    }

    /// Whether percent watched may be read with this sign-in.
    public func mayReadReports() async throws -> Bool { Self.mayReadReports(try await access().rights) }

    func call(_ method: String, _ path: String, _ query: [String: String] = [:], host: String = YouTubeClient.host, body: Data? = nil, type: String = "application/json; charset=UTF-8",
                      headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var parts = URLComponents()
        parts.scheme = "https"; parts.host = host; parts.path = path
        parts.queryItems = query.isEmpty ? nil : query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: parts.url!, timeoutInterval: 60)
        r.httpMethod = method
        r.setValue("Bearer \(try await access().token)", forHTTPHeaderField: "Authorization")
        if let body { r.httpBody = body; r.setValue(type, forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return try await transport.send(r)
    }

    func read(_ path: String, _ query: [String: String]) async throws -> [[String: Any]] {
        let (data, answer) = try await call("GET", "/youtube/v3/" + path, query)
        guard answer.statusCode == 200 else { throw YouTubeProblem(text: "YouTube answered: \(Self.reason(data, answer.statusCode))", status: answer.statusCode) }
        return Self.object(data)["items"] as? [[String: Any]] ?? []
    }

    public func channel() async throws -> YouTubeChannel {
        guard let item = try await read("channels", ["part": "snippet,contentDetails", "mine": "true"]).first, let id = item["id"] as? String else {
            throw YouTubeProblem(text: "This Google sign-in has no YouTube channel.", status: 0)
        }
        let title = (item["snippet"] as? [String: Any])?["title"] as? String ?? "Your channel"
        let lists = (item["contentDetails"] as? [String: Any])?["relatedPlaylists"] as? [String: Any]
        return YouTubeChannel(id: id, title: StudioScript.clean(title, 100), uploads: lists?["uploads"] as? String)
    }

    /// Public times already taken on the channel, from its newest uploads.
    public func scheduledTimes(_ channel: YouTubeChannel) async throws -> [Date] {
        guard let list = channel.uploads else { return [] }
        let items = try await read("playlistItems", ["part": "contentDetails", "playlistId": list, "maxResults": "50"])
        let ids = items.compactMap { ($0["contentDetails"] as? [String: Any])?["videoId"] as? String }
        guard !ids.isEmpty else { return [] }
        return try await read("videos", ["part": "status", "id": ids.joined(separator: ",")]).compactMap {
            (($0["status"] as? [String: Any])?["publishAt"] as? String).flatMap(Self.date)
        }
    }

    /// A video with this title among the newest uploads since a moment: asked when an upload's own address is gone.
    func find(title: String, since: Date, on channel: YouTubeChannel) async throws -> String? {
        guard let list = channel.uploads else { return nil }
        return try await read("playlistItems", ["part": "snippet,contentDetails", "playlistId": list, "maxResults": "50"]).first { item in
            let s = item["snippet"] as? [String: Any]
            return s?["title"] as? String == title && (s?["publishedAt"] as? String).flatMap(Self.date).map { $0 >= since.addingTimeInterval(-60) } == true
        }.flatMap { ($0["contentDetails"] as? [String: Any])?["videoId"] as? String }
    }

    public func views(_ ids: [String]) async throws -> [String: Int] {
        guard !ids.isEmpty else { return [:] }
        let items = try await read("videos", ["part": "statistics", "id": ids.prefix(50).joined(separator: ",")])
        return items.reduce(into: [:]) { out, i in
            if let id = i["id"] as? String, let v = ((i["statistics"] as? [String: Any])?["viewCount"] as? String).flatMap(Int.init) { out[id] = v }
        }
    }

    static func date(_ s: String) -> Date? {
        (try? Date(s, strategy: .iso8601)) ?? (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    // MARK: Upload

    struct Made: Sendable, Equatable { var id: String; var aiMark: Bool }
    enum Answer: Sendable, Equatable { case more(from: Int64), made(Made), gone, refused(String), later }

    /// What is always sent: private, the public time, the AI mark and the made-for-kids answer.
    static func description(_ a: Approval) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "snippet": ["title": a.title, "description": a.about, "categoryId": "22"],
            "status": ["privacyStatus": "private", "publishAt": a.publicAt.formatted(.iso8601), "containsSyntheticMedia": a.aiMark,
                       "selfDeclaredMadeForKids": a.madeForKids] as [String: Any]], options: [.sortedKeys])
    }

    /// The address Google gave for this upload must be on Google's own host and upload path.
    static func isUploadAddress(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.host() == host, url.user() == nil, url.port == nil || url.port == 443 else { return false }
        return url.path().hasPrefix("/upload/youtube/v3/videos") && !url.path().contains("..")
    }

    /// Opens an upload. No byte of the video is sent here.
    func open(_ a: Approval) async throws -> URL {
        let (data, answer) = try await call("POST", "/upload/youtube/v3/videos", ["uploadType": "resumable", "part": "snippet,status"], body: try Self.description(a),
                                            headers: ["X-Upload-Content-Length": "\(a.fileBytes)", "X-Upload-Content-Type": "video/mp4"])
        guard answer.statusCode == 200 else { throw YouTubeProblem(text: "YouTube refused the upload: \(Self.reason(data, answer.statusCode))", status: answer.statusCode) }
        let url = answer.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0) }
        guard let url, Self.isUploadAddress(url) else { throw YouTubeProblem(text: "YouTube gave an address the app doesn't trust, so nothing was sent.", status: 200) }
        return url
    }

    private func put(_ session: URL, _ range: String, _ body: Data?) async throws -> Answer {
        guard Self.isUploadAddress(session) else { return .refused("The upload address isn't YouTube's.") }
        var r = URLRequest(url: session, timeoutInterval: body == nil ? 60 : 600)
        r.httpMethod = "PUT"
        r.setValue("Bearer \(try await access().token)", forHTTPHeaderField: "Authorization")
        r.setValue(range, forHTTPHeaderField: "Content-Range")
        r.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
        r.httpBody = body ?? Data()
        let (data, answer) = try await transport.send(r)
        switch answer.statusCode {
        case 200, 201:
            guard let id = Self.object(data)["id"] as? String, id.wholeMatch(of: /[A-Za-z0-9_-]{5,32}/) != nil else { return .refused("YouTube's answer can't be read.") }
            let status = Self.object(data)["status"] as? [String: Any]
            return .made(Made(id: id, aiMark: status?["containsSyntheticMedia"] as? Bool == true))
        case 308:
            guard let range = answer.value(forHTTPHeaderField: "Range") else { return .more(from: 0) }
            guard let last = range.split(separator: "-").last.flatMap({ Int64($0) }) else { return .later }
            return .more(from: last + 1)
        case 404, 410: return .gone
        case 401: pass = nil; return .later
        case 429, 500, 502, 503, 504: return .later
        default: return .refused(Self.reason(data, answer.statusCode))
        }
    }

    /// How far did it get? Sends nothing of the video.
    func ask(_ session: URL, total: Int64) async throws -> Answer { try await put(session, "bytes */\(total)", nil) }

    func send(_ session: URL, file: URL, from: Int64, total: Int64) async throws -> Answer {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(from))
        guard let piece = try handle.read(upToCount: Int(min(Int64(Self.pieceBytes), total - from))), !piece.isEmpty else { throw StudioError("The approved video can't be read.") }
        return try await put(session, "bytes \(from)-\(from + Int64(piece.count) - 1)/\(total)", piece)
    }

    struct Seen: Sendable, Equatable { var isPrivate: Bool; var publishAt: Date?; var kids: Bool?; var processing: String?; var privacy: String?; var title: String?; var about: String? }
    /// Reads back what YouTube kept. Nil: the video isn't there.
    func look(_ id: String) async throws -> Seen? {
        guard let item = try await read("videos", ["part": "snippet,status,processingDetails", "id": id]).first else { return nil }
        let s = item["status"] as? [String: Any]
        return Seen(isPrivate: s?["privacyStatus"] as? String == "private", publishAt: (s?["publishAt"] as? String).flatMap(Self.date),
                    kids: s?["selfDeclaredMadeForKids"] as? Bool, processing: (item["processingDetails"] as? [String: Any])?["processingStatus"] as? String,
                    privacy: s?["privacyStatus"] as? String, title: (item["snippet"] as? [String: Any])?["title"] as? String, about: (item["snippet"] as? [String: Any])?["description"] as? String)
    }

    func setCover(_ id: String, jpeg: Data) async throws {
        let (data, answer) = try await call("POST", "/upload/youtube/v3/thumbnails/set", ["videoId": id, "uploadType": "media"], body: jpeg, type: "image/jpeg")
        guard answer.statusCode == 200 else { throw YouTubeProblem(text: Self.reason(data, answer.statusCode), status: answer.statusCode) }
    }
}
