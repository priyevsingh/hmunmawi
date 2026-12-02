import Foundation

/// Keeps App Store Connect webhooks in step with the secret the hook worker checks (`ASC_WEBHOOK_SECRET`).
///
/// Whenever Hmunmawi sends that secret to the worker, it also sets it on every App Store Connect webhook that points
/// at the worker's `/asc` address (official API: `PATCH /v1/webhooks/{id}`), sends each one a ping
/// (`POST /v1/webhookPings`) and reads the delivery back (`GET /v1/webhooks/{id}/deliveries`). A daily check reads
/// the newest deliveries too. Any failure becomes a visible problem instead of webhooks silently going quiet.
/// The secret is only ever placed in the PATCH body; it is never logged, stored in a result, or printed.
public struct AscWebhookSync: Sendable {
    public struct Credentials: Sendable {
        public var keyID: String, issuerID: String, privateKey: String
        public init(keyID: String, issuerID: String, privateKey: String) {
            self.keyID = keyID; self.issuerID = issuerID; self.privateKey = privateKey
        }
    }

    /// One webhook's outcome. `problem` is plain text for the owner (never contains the secret).
    public struct Row: Codable, Sendable, Equatable {
        public var app: String
        public var appID: String
        public var webhookID: String
        public var patched: Bool?
        public var pinged: Bool?
        /// `SUCCEEDED`, `FAILED`, `PENDING`, or nil when nothing was read.
        public var delivery: String?
        public var problem: String?
        public var ok: Bool { problem == nil }
        public init(app: String, appID: String, webhookID: String, patched: Bool? = nil, pinged: Bool? = nil,
                    delivery: String? = nil, problem: String? = nil) {
            self.app = app; self.appID = appID; self.webhookID = webhookID; self.patched = patched
            self.pinged = pinged; self.delivery = delivery; self.problem = problem
        }
    }

    public struct Report: Codable, Sendable, Equatable {
        public enum Mode: String, Codable, Sendable { case sync, drift }
        public var mode: Mode
        public var at: Date
        public var rows: [Row]
        /// A failure before any webhook was reached (no key, App Store Connect refused, nothing found).
        public var problem: String?
        public var ok: Bool { problem == nil && rows.allSatisfy(\.ok) }
        public init(mode: Mode, at: Date, rows: [Row], problem: String? = nil) {
            self.mode = mode; self.at = at; self.rows = rows; self.problem = problem
        }
        /// Short plain lines for the health check and alerts ("RepSquad: ping failed (HTTP 401)").
        public var problems: [String] {
            (problem.map { [$0] } ?? []) + rows.compactMap { r in r.problem.map { "\(r.app): \($0)" } }
        }
        public static let defaultsKey = "HMAscWebhookSyncReport"
    }

    /// Sends one request; returns the body and HTTP status. Swapped out in tests.
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    public static let base = "https://api.appstoreconnect.apple.com"
    public let credentials: Credentials
    public let address: String
    let transport: Transport
    let sleep: @Sendable (Double) async -> Void
    let now: @Sendable () -> Date

    public init(credentials: Credentials, address: String,
                transport: @escaping Transport = AscWebhookSync.urlSessionTransport,
                sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
                now: @escaping @Sendable () -> Date = { .now }) {
        self.credentials = credentials; self.address = address; self.transport = transport; self.sleep = sleep; self.now = now
    }

    public static let urlSessionTransport: Transport = { request in
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    struct HTTPFailure: Error { var status: Int; var message: String }

    func call(_ method: String, _ path: String, json: [String: Any]? = nil) async throws -> [String: Any] {
        guard let url = URL(string: Self.base + path) else { throw HTTPFailure(status: 0, message: "bad address") }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        let token = try AppStoreConnectToken.make(keyID: credentials.keyID, issuerID: credentials.issuerID,
                                                  privateKeyPEM: credentials.privateKey, now: now())
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, status) = try await transport(request)
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status) else {
            // Apple's error detail never echoes the secret; still, keep only the title/code.
            let first = (body["errors"] as? [[String: Any]])?.first
            let why = (first?["title"] as? String) ?? (first?["code"] as? String) ?? "no detail"
            throw HTTPFailure(status: status, message: "HTTP \(status), \(why)")
        }
        return body
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? HTTPFailure { return e.message }
        if error is URLError { return "network error" }
        return "couldn't sign the App Store Connect request"
    }

    /// Every webhook (any app) whose URL is exactly `address`.
    public func matchingWebhooks() async throws -> [Row] {
        var rows: [Row] = []
        let apps = try await call("GET", "/v1/apps?limit=200&fields%5Bapps%5D=name")
        for app in apps["data"] as? [[String: Any]] ?? [] {
            guard let appID = app["id"] as? String else { continue }
            let name = (app["attributes"] as? [String: Any])?["name"] as? String ?? appID
            let hooks = try await call("GET", "/v1/apps/\(appID)/webhooks?limit=200")
            for hook in hooks["data"] as? [[String: Any]] ?? [] {
                let url = (hook["attributes"] as? [String: Any])?["url"] as? String
                if let id = hook["id"] as? String, Self.sameAddress(url, address) {
                    rows.append(Row(app: name, appID: appID, webhookID: id))
                }
            }
        }
        return rows
    }

    static func sameAddress(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        func norm(_ s: String) -> String { var s = s.lowercased(); while s.hasSuffix("/") { s.removeLast() }; return s }
        return norm(a) == norm(b)
    }

    static func patchBody(id: String, secret: String) -> [String: Any] {
        ["data": ["type": "webhooks", "id": id, "attributes": ["secret": secret]]]
    }

    static func pingBody(id: String) -> [String: Any] {
        ["data": ["type": "webhookPings", "relationships": ["webhook": ["data": ["type": "webhooks", "id": id]]]]]
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }

    /// Delivery states created at or after `since`, newest first.
    func deliveries(_ webhookID: String, since: Date) async throws -> [String] {
        let q = "filter%5BcreatedDateGreaterThanOrEqualTo%5D=\(Self.iso(since).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")&limit=50"
        let body = try await call("GET", "/v1/webhooks/\(webhookID)/deliveries?\(q)")
        let items = (body["data"] as? [[String: Any]] ?? []).compactMap { $0["attributes"] as? [String: Any] }
        return items
            .sorted { ($0["createdDate"] as? String ?? "") > ($1["createdDate"] as? String ?? "") }
            .compactMap { $0["deliveryState"] as? String }
    }

    /// Sets `secret` on every matching webhook, pings each and waits (up to `waitSeconds`) for the ping's delivery.
    public func sync(secret: String, waitSeconds: Double = 90) async -> Report {
        let started = now()
        var rows: [Row]
        do { rows = try await matchingWebhooks() } catch {
            return Report(mode: .sync, at: started, rows: [], problem: "App Store Connect webhooks: \(Self.describe(error))")
        }
        guard !rows.isEmpty else {
            return Report(mode: .sync, at: started, rows: [], problem: "No App Store Connect webhook points at \(address)")
        }
        var pingedAt: [Int: Date] = [:]
        for i in rows.indices {
            do {
                _ = try await call("PATCH", "/v1/webhooks/\(rows[i].webhookID)", json: Self.patchBody(id: rows[i].webhookID, secret: secret))
                rows[i].patched = true
            } catch {
                rows[i].patched = false
                rows[i].problem = "secret not updated (\(Self.describe(error)))"
                continue
            }
            // Deliveries are timestamped by Apple; allow a little clock difference.
            pingedAt[i] = now().addingTimeInterval(-120)
            do {
                _ = try await call("POST", "/v1/webhookPings", json: Self.pingBody(id: rows[i].webhookID))
                rows[i].pinged = true
            } catch {
                rows[i].pinged = false
                rows[i].problem = "ping not sent (\(Self.describe(error)))"
            }
        }
        // Wait for each ping's delivery: SUCCEEDED (worker accepted the signature) or FAILED.
        var waited = 0.0
        while true {
            var pending = false
            for i in rows.indices where rows[i].pinged == true && rows[i].delivery != "SUCCEEDED" && rows[i].delivery != "FAILED" {
                guard let since = pingedAt[i] else { continue }
                do {
                    let states = try await deliveries(rows[i].webhookID, since: since)
                    if states.contains("SUCCEEDED") { rows[i].delivery = "SUCCEEDED" }
                    else if let first = states.first { rows[i].delivery = first }
                    if rows[i].delivery != "SUCCEEDED" && rows[i].delivery != "FAILED" { pending = true }
                } catch {
                    rows[i].delivery = nil
                    pending = true
                }
            }
            if !pending || waited >= waitSeconds { break }
            await sleep(5); waited += 5
        }
        for i in rows.indices where rows[i].pinged == true {
            switch rows[i].delivery {
            case "SUCCEEDED": break
            case "FAILED": rows[i].problem = "ping delivery failed (the worker refused it)"
            default: rows[i].problem = "ping not delivered yet after \(Int(waitSeconds)) seconds"
            }
        }
        return Report(mode: .sync, at: started, rows: rows)
    }

    /// The daily drift check: the newest delivery of each matching webhook in the last `days` days. A newest
    /// delivery that FAILED means the secret (or the worker) no longer matches.
    public func drift(days: Int = 7) async -> Report {
        let started = now()
        var rows: [Row]
        do { rows = try await matchingWebhooks() } catch {
            return Report(mode: .drift, at: started, rows: [], problem: "App Store Connect webhooks: \(Self.describe(error))")
        }
        guard !rows.isEmpty else {
            return Report(mode: .drift, at: started, rows: [], problem: "No App Store Connect webhook points at \(address)")
        }
        for i in rows.indices {
            do {
                let states = try await deliveries(rows[i].webhookID, since: started.addingTimeInterval(-Double(days) * 86_400))
                rows[i].delivery = states.first
                if states.first == "FAILED" { rows[i].problem = "newest delivery failed" }
            } catch {
                rows[i].problem = "deliveries not readable (\(Self.describe(error)))"
            }
        }
        return Report(mode: .drift, at: started, rows: rows)
    }

    /// The daily check is due when the last report is a day old (or missing).
    public static func driftDue(last: Date?, now: Date = .now, every: TimeInterval = 86_400) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= every
    }
}
