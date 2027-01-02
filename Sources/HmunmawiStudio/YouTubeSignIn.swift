import CryptoKit
import Foundation
import Network
import Security

/// The OAuth client of the user's own Google project ("Desktop app"). Google doesn't treat its secret as a real secret, but
/// it is kept in the Keychain all the same.
public struct GoogleClient: Sendable, Equatable {
    public let id: String, secret: String

    public init(id: String, secret: String) throws {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines), secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.count <= 200, id.wholeMatch(of: /[A-Za-z0-9_-]+\.apps\.googleusercontent\.com/) != nil else {
            throw StudioError("That isn't a client ID. It ends with .apps.googleusercontent.com.")
        }
        guard (8...200).contains(secret.count), secret.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.~".contains($0)) }) else {
            throw StudioError("That isn't a client secret. Google shows it once, right after the client is made.")
        }
        self.id = id; self.secret = secret
    }

    /// The newest “Desktop app” client file Google saved into `folder`, so nothing has to be typed.
    public static func downloaded(in folder: URL) -> GoogleClient? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("client_secret") && $0.pathExtension == "json" }
            .compactMap { url -> (date: Date, client: GoogleClient)? in
                guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true, (v.fileSize ?? .max) <= 20_000,
                      let data = try? Data(contentsOf: url),
                      (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["installed"] != nil,
                      let client = try? GoogleClient(json: data) else { return nil }
                return (v.contentModificationDate ?? .distantPast, client)
            }
            .max { $0.date < $1.date }?.client
    }

    /// The file Google offers for a client, or a saved sign-in.
    public init(json: Data) throws {
        guard json.count <= 20_000, let all = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw StudioError("This file can't be read.") }
        if all["web"] != nil { throw StudioError("This client is for a website. Make one of the type “Desktop app”.") }
        let c = all["installed"] as? [String: Any] ?? all
        guard let id = c["client_id"] as? String, let secret = c["client_secret"] as? String else { throw StudioError("This file has no client ID and secret.") }
        try self.init(id: id, secret: secret)
    }
}

/// What came out of a sign-in. `signIn` is a secret: Keychain only.
public struct YouTubeSignedIn: Sendable {
    public let signIn: String
    public let channel: YouTubeChannel
    /// The owner also allowed the reports (percent watched).
    public let readsWatched: Bool
    /// The owner also allowed changing videos.
    public let mayChange: Bool
}

/// Guided sign-in as Google describes it for desktop apps: the user's own browser, an answer to an address on this Mac only,
/// and a one-time proof (PKCE) without which the answer is worth nothing.
public struct YouTubeSignIn: Sendable {
    static let page = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let waitSeconds = 600.0
    private let transport: any StudioTransport
    private let wait: Duration

    public init(transport: any StudioTransport, wait: Duration = .seconds(YouTubeSignIn.waitSeconds)) { self.transport = transport; self.wait = wait }

    static func random(_ bytes: Int = 32) throws -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes, &b) == errSecSuccess else { throw StudioError("This Mac gave no random number. Try again.") }
        return web64(Data(b))
    }
    private static func web64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func challenge(_ verifier: String) -> String { web64(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func address(_ client: GoogleClient, back: String, state: String, verifier: String, changes: Bool = false) -> URL {
        var c = URLComponents(string: page)!
        c.queryItems = ["client_id": client.id, "redirect_uri": back, "response_type": "code", "scope": (YouTubeClient.needed + [YouTubeClient.reports] + (changes ? [YouTubeClient.changing] : [])).joined(separator: " "),
                        "code_challenge": challenge(verifier), "code_challenge_method": "S256", "state": state].sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    /// Opens Google's page through `open` and waits for the answer. Cancelling the task closes the door at once.
    public func run(_ client: GoogleClient, changes: Bool = false, open: @escaping @Sendable (URL) async -> Void) async throws -> YouTubeSignedIn {
        let state = try Self.random(), verifier = try Self.random(48)
        let door = try await SignInDoor.open(state: state)
        defer { door.close() }
        let back = "http://127.0.0.1:\(door.port)"
        await open(Self.address(client, back: back, state: state, verifier: verifier, changes: changes))
        let wait = wait
        let code = try await withThrowingTaskGroup(of: String.self) { g in
            g.addTask { try await door.answer() }
            g.addTask { try await Task.sleep(for: wait); throw StudioError("The sign-in took too long, so it was closed. Try again.") }
            defer { g.cancelAll() }
            return try await g.next()!
        }
        door.close()
        try Task.checkCancellation()
        let (data, answer) = try await transport.send(YouTubeClient.form(YouTubeClient.tokenAddress, [
            "grant_type": "authorization_code", "client_id": client.id, "client_secret": client.secret, "code": code, "code_verifier": verifier, "redirect_uri": back]))
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard answer.statusCode == 200 else { throw StudioError("Google refused the sign-in: \(YouTubeClient.reason(data, answer.statusCode))") }
        guard let refresh = body["refresh_token"] as? String, !refresh.isEmpty else { throw StudioError("Google gave no lasting sign-in. Is the client of the type “Desktop app”?") }
        // Google lets people allow only some of what was asked for.
        let rights = Set((body["scope"] as? String ?? "").split(separator: " ").map(String.init))
        guard rights.contains(YouTubeClient.wide) || rights.isSuperset(of: YouTubeClient.needed) else {
            throw StudioError("Not everything was allowed. Sign in again and allow uploading videos and viewing your YouTube account.")
        }
        let signIn = String(decoding: try JSONSerialization.data(withJSONObject: ["client_id": client.id, "client_secret": client.secret, "refresh_token": refresh], options: [.sortedKeys]), as: UTF8.self)
        let channel = try await YouTubeClient(signIn: { signIn }, transport: transport).channel()
        return YouTubeSignedIn(signIn: signIn, channel: channel, readsWatched: YouTubeClient.mayReadReports(rights), mayChange: YouTubeClient.mayChange(rights))
    }

    /// Ends the sign-in at Google too. Google then ends every sign-in of the same project.
    public func revoke(_ signIn: String) async throws {
        guard let info = try? JSONSerialization.jsonObject(with: Data(signIn.utf8)) as? [String: Any], let token = info["refresh_token"] as? String else { throw StudioError("The saved sign-in can't be read, so Google can't be asked to end it.") }
        let (data, answer) = try await transport.send(YouTubeClient.form(YouTubeClient.revokeAddress, ["token": token]))
        // "invalid_token": Google has ended it already.
        let error = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])["error"] as? String
        guard answer.statusCode == 200 || error == "invalid_token" else { throw StudioError("Google didn't end the sign-in: \(YouTubeClient.reason(data, answer.statusCode))") }
    }
}

/// A small door on this Mac only (127.0.0.1, a free port), open while one sign-in waits. It takes one answer, and only one that
/// carries this sign-in's own random state; everything else is turned away and changes nothing.
final class SignInDoor: Sendable {
    enum Answer: Equatable, Sendable { case code(String), refused(String), nothing }
    static let maxBytes = 16_384

    let port: UInt16
    private let listener: NWListener
    private let answers: AsyncThrowingStream<String, any Error>

    private init(port: UInt16, listener: NWListener, answers: AsyncThrowingStream<String, any Error>) { self.port = port; self.listener = listener; self.answers = answers }

    static func open(state: String) async throws -> SignInDoor {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        p.acceptLocalOnly = true
        let closed = StudioError("This Mac can't take Google's answer right now. Try again.")
        guard let listener = try? NWListener(using: p) else { throw closed }
        let queue = DispatchQueue(label: "studio.signin")
        let (answers, out) = AsyncThrowingStream<String, any Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        listener.newConnectionLimit = 50
        listener.newConnectionHandler = { c in
            let port = listener.port?.rawValue ?? 0
            c.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 10) { c.cancel() }
            receive(c, Data()) { request in
                let answer = read(request, state: state, port: port)
                c.send(content: page(answer), isComplete: true, completion: .contentProcessed { _ in
                    c.cancel()
                    switch answer {
                    case .code(let code): out.yield(code); out.finish()
                    case .refused(let why): out.finish(throwing: StudioError(why))
                    case .nothing: break
                    }
                })
            }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            // Called on `queue` only; the first answer counts.
            nonisolated(unsafe) var waiting: CheckedContinuation<UInt16, any Error>? = done
            listener.stateUpdateHandler = { s in
                switch s {
                case .ready: waiting?.resume(returning: listener.port?.rawValue ?? 0); waiting = nil
                case .failed, .cancelled, .waiting: waiting?.resume(throwing: closed); waiting = nil; out.finish(throwing: closed); listener.cancel()
                default: break
                }
            }
            listener.start(queue: queue)
        }
        guard port > 0 else { listener.cancel(); throw closed }
        return SignInDoor(port: port, listener: listener, answers: answers)
    }

    func close() { listener.cancel() }

    func answer() async throws -> String {
        for try await code in answers { return code }
        throw CancellationError()
    }

    private static func receive(_ c: NWConnection, _ so: Data, _ done: @escaping @Sendable (String) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: maxBytes) { data, _, ended, error in
            let all = so + (data ?? Data())
            if all.range(of: Data("\r\n\r\n".utf8)) != nil { return done(String(decoding: all, as: UTF8.self)) }
            guard !ended, error == nil, all.count < maxBytes else { return c.cancel() }
            receive(c, all, done)
        }
    }

    /// Only `GET /` to this very address with the right state counts.
    static func read(_ request: String, state: String, port: UInt16) -> Answer {
        let lines = request.components(separatedBy: "\r\n"), first = (lines.first ?? "").split(separator: " ")
        guard first.count == 3, first[0] == "GET", first[1].hasPrefix("/"), lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port)" }),
              let c = URLComponents(string: "http://127.0.0.1" + first[1]), c.path == "/" else { return .nothing }
        func value(_ n: String) -> String? { let all = (c.queryItems ?? []).filter { $0.name == n }; return all.count == 1 ? all[0].value : nil }
        guard value("state") == state else { return .nothing }
        if let e = value("error") {
            let why = switch e {
            case "access_denied": "You didn't allow it, so nothing was connected."
            case "admin_policy_enforced": "The administrator of this Google Workspace doesn't allow it."
            default: "Google said no (\(StudioScript.clean(e.filter { !"<>".contains($0) }, 60)))."
            }
            return .refused(why)
        }
        guard let code = value("code"), (1...2_048).contains(code.count), code.allSatisfy({ $0.isASCII }) else { return .nothing }
        return .code(code)
    }

    /// Nothing from the request is ever put into the page.
    private static func page(_ a: Answer) -> Data {
        let (status, title, text) = switch a {
        case .code: ("200 OK", "Almost done", "You can close this page and go back to Hmunmawi.")
        case .refused: ("200 OK", "Not connected", "You can close this page. Hmunmawi says what happened.")
        case .nothing: ("404 Not Found", "Nothing here", "This page belongs to a sign-in in Hmunmawi.")
        }
        let html = "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"color-scheme\" content=\"light dark\"><title>\(title)</title><body style=\"font:17px -apple-system,sans-serif;text-align:center;margin-top:20vh\"><h1 style=\"font-size:28px\">\(title)</h1><p>\(text)</p></body></html>"
        return Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\nConnection: close\r\n\r\n\(html)".utf8)
    }
}
