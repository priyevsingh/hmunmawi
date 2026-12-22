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
        /// Short plain lines for the health check and alerts ("RepCounter: ping failed (HTTP 401)").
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

    /// One delivery as Apple reports it (no payload, no secret).
    public struct Delivery: Sendable, Equatable {
        public var id: String
        public var state: String
        public var createdDate: String
        public var httpStatus: Int?
    }

    /// Deliveries created at or after `since`, newest first.
    func deliveries(_ webhookID: String, since: Date) async throws -> [Delivery] {
        let q = "filter%5BcreatedDateGreaterThanOrEqualTo%5D=\(Self.iso(since).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")&limit=50"
        let body = try await call("GET", "/v1/webhooks/\(webhookID)/deliveries?\(q)")
        return (body["data"] as? [[String: Any]] ?? []).compactMap { d -> Delivery? in
            guard let id = d["id"] as? String, let a = d["attributes"] as? [String: Any],
                  let state = a["deliveryState"] as? String else { return nil }
            let http = ((a["response"] as? [String: Any])?["httpStatusCode"] as? NSNumber)?.intValue
            return Delivery(id: id, state: state, createdDate: a["createdDate"] as? String ?? "", httpStatus: http)
        }
        .sorted { $0.createdDate > $1.createdDate }
    }

    static func refused(_ http: Int?) -> String {
        "ping delivery failed (the worker refused it\(http.map { ", HTTP \($0)" } ?? ""))"
    }

    /// Sets `secret` on every matching webhook, pings each and waits (up to `waitSeconds`) for that ping's delivery.
    /// Only deliveries that were not there before the ping count. A refused ping is tried once more after
    /// `retryAfter` seconds: Cloudflare can serve the previous secret for a few seconds after it changes.
    public func sync(secret: String, waitSeconds: Double = 90, retryAfter: Double = 20) async -> Report {
        let started = now()
        var rows: [Row]
        do { rows = try await matchingWebhooks() } catch {
            return Report(mode: .sync, at: started, rows: [], problem: "App Store Connect webhooks: \(Self.describe(error))")
        }
        guard !rows.isEmpty else {
            return Report(mode: .sync, at: started, rows: [], problem: "No App Store Connect webhook points at \(address)")
        }
        // Apple timestamps deliveries; allow for clock difference, and ignore anything already there.
        let since = started.addingTimeInterval(-300)
        var seen: [Int: Set<String>] = [:]
        var lastHTTP: [Int: Int] = [:]
        func ping(_ i: Int) async {
            seen[i] = Set(((try? await deliveries(rows[i].webhookID, since: since)) ?? []).map(\.id)).union(seen[i] ?? [])
            do {
                _ = try await call("POST", "/v1/webhookPings", json: Self.pingBody(id: rows[i].webhookID))
                rows[i].pinged = true
                rows[i].delivery = nil
            } catch {
                rows[i].pinged = false
                rows[i].problem = "ping not sent (\(Self.describe(error)))"
            }
        }
        func waitForDeliveries() async {
            var waited = 0.0
            while true {
                var pending = false
                for i in rows.indices where rows[i].pinged == true && rows[i].delivery != "SUCCEEDED" && rows[i].delivery != "FAILED" {
                    do {
                        let fresh = try await deliveries(rows[i].webhookID, since: since).filter { !(seen[i] ?? []).contains($0.id) }
                        if fresh.contains(where: { $0.state == "SUCCEEDED" }) { rows[i].delivery = "SUCCEEDED" }
                        else if let first = fresh.first { rows[i].delivery = first.state; lastHTTP[i] = first.httpStatus }
                    } catch {}
                    if rows[i].delivery != "SUCCEEDED" && rows[i].delivery != "FAILED" { pending = true }
                }
                if !pending || waited >= waitSeconds { break }
                await sleep(5); waited += 5
            }
        }
        for i in rows.indices {
            do {
                _ = try await call("PATCH", "/v1/webhooks/\(rows[i].webhookID)", json: Self.patchBody(id: rows[i].webhookID, secret: secret))
                rows[i].patched = true
            } catch {
                rows[i].patched = false
                rows[i].problem = "secret not updated (\(Self.describe(error)))"
                continue
            }
            await ping(i)
        }
        await waitForDeliveries()
        let refused = rows.indices.filter { rows[$0].delivery == "FAILED" }
        if !refused.isEmpty {
            await sleep(retryAfter)
            for i in refused { await ping(i) }
            await waitForDeliveries()
        }
        for i in rows.indices where rows[i].pinged == true {
            switch rows[i].delivery {
            case "SUCCEEDED": rows[i].problem = nil
            case "FAILED": rows[i].problem = Self.refused(lastHTTP[i])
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
                let newest = try await deliveries(rows[i].webhookID, since: started.addingTimeInterval(-Double(days) * 86_400)).first
                rows[i].delivery = newest?.state
                if newest?.state == "FAILED" {
                    rows[i].problem = "newest delivery failed\(newest?.httpStatus.map { " (HTTP \($0))" } ?? "")"
                }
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

    /// Re-checks after 1 hour when the previous report failed, and every 24 hours when healthy.
    public static func driftDue(last: Date?, lastOK: Bool?, now: Date = .now,
                                every: TimeInterval = 86_400, retryEvery: TimeInterval = 3600) -> Bool {
        let interval = (lastOK == false) ? retryEvery : every
        return driftDue(last: last, now: now, every: interval)
    }

    public enum FailureKind: Sendable, Equatable {
        case transient, deliveryFailed, permanent
    }

    public struct RecoveryOutcome: Sendable, Equatable {
        public var report: Report
        public var didAutoSync: Bool
        public var healed: Bool
        public init(report: Report, didAutoSync: Bool, healed: Bool) {
            self.report = report; self.didAutoSync = didAutoSync; self.healed = healed
        }
    }

    public static func classify(_ report: Report) -> FailureKind? {
        guard !report.ok else { return nil }
        if let p = report.problem {
            if p.hasPrefix("No App Store Connect webhook") || p.contains("couldn't sign") || p.contains("Keychain") {
                return .permanent
            }
            if p.contains("network error") || p.contains("HTTP 401") || p.contains("HTTP 429") || p.contains("HTTP 5") {
                return .transient
            }
            return .permanent
        }
        if report.rows.contains(where: { $0.delivery == "FAILED" }) {
            return .deliveryFailed
        }
        return .transient
    }

    /// Bounded recovery around a read-only `drift()` check:
    /// - transient errors: settle briefly and verify once before alerting
    /// - failed deliveries: run at most one idempotent `sync()` when `autoSyncDue` is true
    /// - permanent config issues: surface immediately with zero retries
    public static func runDriftWithRecovery(
        drift: @Sendable () async -> Report,
        sync: @Sendable () async -> Report?,
        autoSyncDue: Bool,
        sleep: @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
        settleSeconds: Double = 20
    ) async -> RecoveryOutcome {
        let first = await drift()
        guard !first.ok else { return RecoveryOutcome(report: first, didAutoSync: false, healed: false) }
        switch classify(first) {
        case .transient:
            await sleep(settleSeconds)
            let second = await drift()
            return RecoveryOutcome(report: second, didAutoSync: false, healed: second.ok)
        case .deliveryFailed:
            if autoSyncDue, let synced = await sync() {
                return RecoveryOutcome(report: synced, didAutoSync: true, healed: synced.ok)
            }
            return RecoveryOutcome(report: first, didAutoSync: false, healed: false)
        case .permanent, nil:
            return RecoveryOutcome(report: first, didAutoSync: false, healed: false)
        }
    }
}
