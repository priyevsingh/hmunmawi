import Foundation

/// The services written into the app. Each has its own fixed hosts; no add-on and no address from outside is involved.
public enum StudioServiceID: String, Codable, Sendable, CaseIterable {
    case gemini, fal
    public var name: String { switch self { case .gemini: "Google Gemini"; case .fal: "fal" } }
    /// Where the owner sets the service's own limit, and where a key is made.
    public var limitPage: URL { URL(string: self == .gemini ? "https://aistudio.google.com/spend" : "https://fal.ai/dashboard/usage-billing")! }
    public var keyPage: URL { URL(string: self == .gemini ? "https://aistudio.google.com/apikey" : "https://fal.ai/dashboard/keys")! }
}

/// The highest price of one run, from the services' own price pages on `date`. A run without a price can't be made.
public struct StudioPrices: Sendable, Equatable {
    public static let date = "2027-01-01"
    public static let clipSeconds = 8
    public var model: String, clipModel: String
    public var picture: MicroUSD, clip: MicroUSD

    /// Gemini: a picture at 2K is 1,680 tokens at $30 a million ($0.0504), a clip 5,792 tokens a second at $12 a million
    /// ($0.5561). fal: $35.294 a million for a picture ($0.0593), $0.0819 a second for a clip ($0.6552). Each with room for
    /// what goes in and for the model's own thinking.
    public static func of(_ s: StudioServiceID) -> StudioPrices {
        switch s {
        case .gemini: .init(model: "gemini-nano-banana-3", clipModel: "gemini-omni-1.2-flash", picture: 80_000, clip: 600_000)
        case .fal: .init(model: "google/nano-banana-3/edit", clipModel: "google/gemini-omni-flash/v1.2/image-to-video", picture: 80_000, clip: 670_000)
        }
    }
    public func price(_ part: Int) -> MicroUSD { part == PaidRun.picture ? picture : clip }
    public func model(_ part: Int) -> String { part == PaidRun.picture ? model : clipModel }
}

/// What one run asks for.
public struct StudioOrder: Sendable, Equatable {
    public var part: Int
    public var text: String
    /// The picture it starts from, a JPEG the helper made.
    public var picture: URL
    public var price: MicroUSD
    public init(part: Int, text: String, picture: URL, price: MicroUSD) { self.part = part; self.text = text; self.picture = picture; self.price = price }
}

/// How the call that starts a paid run ended.
public enum StudioStarted: Sendable, Equatable {
    case open(String)
    /// Nothing was bought for sure: never reached, or clearly refused before starting.
    case refused(String)
    /// It may have been bought. Never repeated by itself.
    case maybe(String)
}

public enum StudioCollected: Sendable, Equatable {
    case working
    /// Saved to the file that was named. With the cost the service reported, if it did.
    case done(MicroUSD?)
    /// The service says it failed, or its result is gone.
    case failed(String)
    /// No answer, or no space: asked again later, never paid again.
    case later(String)
}

/// One contract for every service.
public protocol StudioService: Sendable {
    /// Why this key doesn't work, or nil. Costs nothing.
    func check(key: String) async -> String?
    func make(_ order: StudioOrder, key: String) async -> StudioStarted
    /// Asks how a run stands and, when it is done, streams the result to `file`.
    func collect(_ id: String, part: Int, key: String, to file: URL) async -> StudioCollected
}

// MARK: The network

/// An answer whose body was streamed to a file.
public struct StudioAnswer: Sendable {
    public var status: Int
    public var headers: [String: String]
    public init(status: Int, headers: [String: String] = [:]) { self.status = status; self.headers = headers }
    func header(_ name: String) -> String? { headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value }
}

public struct StudioWireProblem: Error, Sendable, Equatable {
    public enum Kind: Sendable { case neverSent, lost, tooLarge, disk, noFile }
    public var kind: Kind
    public init(_ kind: Kind) { self.kind = kind }
}

public protocol StudioWire: Sendable {
    /// Streams the answer's body to `file`, at most `most` bytes. Never follows a redirect, keeps no cookies and no cache.
    func fetch(_ request: URLRequest, to file: URL, most: Int64) async throws -> StudioAnswer
}

/// The real one. Nothing large is ever held in memory.
public final class StudioWeb: NSObject, StudioWire, URLSessionDataDelegate, @unchecked Sendable {
    private final class Job {
        let file: FileHandle, most: Int64, done: CheckedContinuation<StudioAnswer, any Error>
        var got: Int64 = 0, answer: StudioAnswer?, problem: StudioWireProblem?, sent = false
        init(_ file: FileHandle, _ most: Int64, _ done: CheckedContinuation<StudioAnswer, any Error>) { self.file = file; self.most = most; self.done = done }
    }
    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private var session: URLSession!

    public override convenience init() { self.init(protocols: nil) }
    init(protocols: [AnyClass]?) {
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil
        c.waitsForConnectivity = false; c.timeoutIntervalForResource = 1_800
        if let protocols { c.protocolClasses = protocols }
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    public func fetch(_ request: URLRequest, to file: URL, most: Int64) async throws -> StudioAnswer {
        guard request.url?.scheme == "https" else { throw StudioWireProblem(.neverSent) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]), let handle = try? FileHandle(forWritingTo: file) else {
            throw StudioWireProblem(.noFile)   // before anything was sent
        }
        return try await withCheckedThrowingContinuation { done in
            let task = session.dataTask(with: request)
            lock.withLock { jobs[task.taskIdentifier] = Job(handle, most, done) }
            task.resume()
        }
    }

    private func job(_ t: URLSessionTask) -> Job? { lock.withLock { jobs[t.taskIdentifier] } }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                           completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData n: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) { job(task)?.sent = true }
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let j = job(dataTask), let r = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        j.sent = true
        j.answer = StudioAnswer(status: r.statusCode, headers: Dictionary(r.allHeaderFields.compactMap { k, v in (k as? String).map { ($0, "\(v)") } }, uniquingKeysWith: { a, _ in a }))
        if r.expectedContentLength > j.most { j.problem = .init(.tooLarge); return completionHandler(.cancel) }
        completionHandler(.allow)
    }
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let j = job(dataTask), j.problem == nil else { return }
        j.got += Int64(data.count)
        if j.got > j.most { j.problem = .init(.tooLarge); return dataTask.cancel() }
        do { try j.file.write(contentsOf: data) } catch { j.problem = .init(.disk); dataTask.cancel() }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let j = lock.withLock({ jobs.removeValue(forKey: task.taskIdentifier) }) else { return }
        try? j.file.close()
        if let p = j.problem { return j.done.resume(throwing: p) }
        if let error {
            // Only when no connection was ever made and no byte went out is it sure that nothing arrived.
            let never: Set<URLError.Code> = [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet]
            return j.done.resume(throwing: StudioWireProblem(!j.sent && (error as? URLError).map { never.contains($0.code) } == true ? .neverSent : .lost))
        }
        if let a = j.answer { j.done.resume(returning: a) } else { j.done.resume(throwing: StudioWireProblem(.lost)) }
    }
}

// MARK: Shared by the services

enum StudioWork {
    static let mostBytes: Int64 = 500_000_000
    static func isID(_ s: String) -> Bool { s.wholeMatch(of: /[A-Za-z0-9_\-]{1,1000}/) != nil }

    /// A place for one answer, gone afterwards.
    static func scratch<T>(_ body: (URL) async throws -> T) async rethrows -> T {
        let f = FileManager.default.temporaryDirectory.appending(path: "studio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: f) }
        return try await body(f)
    }

    static func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }

    /// What the service said, cleaned: it is text from outside.
    static func reason(_ data: Data, _ status: Int) -> String {
        let o = object(data), e = o["error"] as? [String: Any]
        let text = e?["message"] as? String ?? o["detail"] as? String ?? (o["detail"] as? [[String: Any]])?.first?["msg"] as? String ?? o["message"] as? String ?? o["error"] as? String
        return StudioScript.clean(text ?? "error \(status)", 200)
    }

    /// Clearly refused before anything started. Everything else may have been bought.
    static func refusal(_ status: Int, _ data: Data) -> String? {
        switch status {
        case 401: "The service didn't accept the key. Check it in Studio settings."
        case 402: "The service says there is no credit or billing for this key. Nothing was made."
        case 403: "This key may not use this model: \(reason(data, status))"
        case 429: "The service gets too many requests right now. Nothing was made; try again later."
        case 400, 404, 413, 422: "The service refused this: \(reason(data, status))"
        default: nil
        }
    }

    static let maybeText = "The connection ended before the service answered, so this may have been made and paid."
    static func lost(_ error: any Error) -> StudioStarted {
        switch (error as? StudioWireProblem)?.kind {
        case .neverSent: .refused("The service can't be reached. Nothing was sent or paid.")
        case .noFile: .refused("There isn't enough free space. Nothing was sent or paid.")
        default: .maybe(maybeText)
        }
    }
    static func later(_ error: any Error) -> StudioCollected {
        switch (error as? StudioWireProblem)?.kind {
        case .disk, .noFile: .later("There isn't enough free space to save the result. It is collected once there is.")
        case .tooLarge: .failed("The service's file is too large.")
        default: .later("The service can't be reached right now. The result is collected once it can.")
        }
    }
    static func micro(_ dollars: Double?) -> MicroUSD? { dollars.flatMap { $0.isFinite && $0 >= 0 && $0 < 10_000 ? MicroUSD(($0 * 1_000_000).rounded(.up)) : nil } }
}

/// Reads a JSON answer from disk in pieces. Long base64 texts are decoded straight into a file of their own, so a video
/// inside an answer never sits in memory. What remains is small JSON with "file:N" in those places.
enum StudioUnpack {
    static let longText = 8_192, mostJSON = 4_000_000

    private static func isBase64(_ b: UInt8) -> Bool { (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 43 || b == 47 || b == 61 || b == 0x5C }

    /// On a failure nothing of it stays on disk.
    static func split(_ answer: URL, into folder: URL) throws -> (json: Data, files: [URL]) {
        var files: [URL] = []
        do { return (try read(answer, folder, &files), files) } catch {
            for f in files { try? FileManager.default.removeItem(at: f) }
            throw error
        }
    }

    private static func read(_ answer: URL, _ folder: URL, _ files: inout [URL]) throws -> Data {
        let unreadable = StudioError("The service's answer can't be read.")
        let input = try FileHandle(forReadingFrom: answer); defer { try? input.close() }
        var json = Data(), inText = false, escaped = false, checked = false
        var text: [UInt8] = [], out: FileHandle?, rest: [UInt8] = [], escape: [UInt8] = []
        defer { try? out?.close() }

        /// Inside base64 a service may still write "/" and "=" as JSON escapes.
        func take(_ bytes: ArraySlice<UInt8>) throws {
            var i = bytes.startIndex
            while i < bytes.endIndex {
                if escape.isEmpty {
                    let stop = bytes[i...].firstIndex(of: 0x5C) ?? bytes.endIndex
                    rest += bytes[i..<stop]; i = stop
                    if i < bytes.endIndex { escape = [0x5C]; i += 1 }
                } else {
                    escape.append(bytes[i]); i += 1
                    if escape[1] == 0x75 {
                        guard escape.count == 6 else { continue }
                        guard let n = UInt8(String(decoding: escape[2...], as: UTF8.self), radix: 16) else { throw unreadable }
                        rest.append(n)
                    } else if escape[1] == 0x2F { rest.append(0x2F) } else if escape[1] != 0x6E, escape[1] != 0x72 { throw unreadable }
                    escape = []
                }
            }
        }
        func decode(last: Bool) throws {
            guard let out else { return }
            let whole = last ? rest.count : rest.count / 4 * 4
            guard whole > 0 else { return }
            guard let d = Data(base64Encoded: Data(rest[..<whole])) else { throw unreadable }
            rest.removeFirst(whole)
            do { try out.write(contentsOf: d) } catch { throw StudioWireProblem(.disk) }
        }
        while let read = try autoreleasepool(invoking: { try input.read(upToCount: 1_048_576) }), !read.isEmpty {
            let piece = [UInt8](read)
            var i = 0
            while i < piece.count {
                if out != nil {
                    let stop = piece[i...].firstIndex(of: 0x22) ?? piece.count
                    try take(piece[i..<stop]); i = stop
                    guard i < piece.count else { break }
                    try decode(last: true); try out?.close(); out = nil; inText = false; i += 1
                    json.append(contentsOf: Array("file:\(files.count - 1)\"".utf8))
                    continue
                }
                let b = piece[i]; i += 1
                if !inText {
                    json.append(b)
                    if b == 0x22 { inText = true; escaped = false; checked = false; text.removeAll(keepingCapacity: true) }
                } else if b == 0x22, !escaped {
                    json.append(contentsOf: text); json.append(b); inText = false
                } else {
                    escaped = b == 0x5C && !escaped
                    text.append(b)
                    if !checked, text.count > longText {
                        checked = true
                        if text.allSatisfy(isBase64) {
                            let f = folder.appending(path: "part-\(files.count)-\(UUID().uuidString.prefix(8))")
                            guard files.count < 20, FileManager.default.createFile(atPath: f.path, contents: nil, attributes: [.posixPermissions: 0o600]),
                                  let h = try? FileHandle(forWritingTo: f) else { throw StudioWireProblem(.disk) }
                            files.append(f); out = h; rest = []; escape = []
                            try take(text[...]); text.removeAll(keepingCapacity: true)
                        }
                    }
                }
                guard json.count + text.count <= mostJSON else { throw unreadable }
            }
            try decode(last: false)
        }
        guard !inText else { throw unreadable }
        return json
    }
}
