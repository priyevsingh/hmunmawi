import Foundation
import HmunmawiProtocol

/// Pure rules for the Cloudflare add-on's "Workers requests today" reading (no network), so they can be tested.
/// Workers Free allows 100,000 requests a day per account; the day resets at 00:00 UTC and, past the limit, visitors get
/// Error 1027 (https://developers.cloudflare.com/workers/platform/limits/). The count comes from Cloudflare's GraphQL
/// `workersInvocationsAdaptive`, summed over every Worker of the account for the UTC day so far.
public enum CloudflareQuota {
    public static let dailyLimit = 100_000

    public static let query = """
        query($account: String!, $since: Time!) { viewer { accounts(filter: {accountTag: $account}) {
          workersInvocationsAdaptive(limit: 100, filter: {datetime_geq: $since}) {
            sum { requests errors } dimensions { scriptName } } } } }
        """

    public struct Usage: Equatable, Sendable {
        public var requests: Int
        public var errors: Int
        public var scripts: Int
        public init(requests: Int, errors: Int, scripts: Int) { self.requests = requests; self.errors = errors; self.scripts = scripts }
    }

    public enum Problem: Error, Equatable, Sendable {
        /// The key may not read account analytics (Account → Account Analytics → Read).
        case permission
        case failed(String)

        public var plain: String {
            switch self {
            case .permission: "Can't read Workers requests: the Cloudflare key needs Account → Account Analytics → Read."
            case .failed(let m): "Can't read Workers requests today: \(m)"
            }
        }
    }

    // MARK: The UTC day

    private static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    /// 00:00:00 UTC of the day `now` falls in.
    public static func startOfDay(_ now: Date) -> Date { utc.startOfDay(for: now) }
    /// The next 00:00 UTC: when the free allowance starts again.
    public static func nextReset(_ now: Date) -> Date { utc.date(byAdding: .day, value: 1, to: startOfDay(now))! }

    /// The `since` value for the query: "2026-11-29T00:00:00Z".
    public static func sinceText(_ now: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; f.timeZone = TimeZone(identifier: "UTC")!
        return f.string(from: startOfDay(now))
    }

    // MARK: Reading the answer

    /// HTTP status and body of the GraphQL call. 401/403 and GraphQL "does not have access" answers mean the key lacks the
    /// permission; anything unreadable is a failure, never a zero.
    public static func parse(status: Int, body: String) -> Result<Usage, Problem> {
        if status == 401 || status == 403 { return .failure(.permission) }
        guard status == 200, let json = try? JSONValue.parse(body) else { return .failure(.failed("Cloudflare answered with status \(status)")) }
        if let errors = json[path: "errors"]?.array, let first = errors.first {
            let message = first[path: "message"]?.string ?? "unknown error"
            let lower = message.lowercased()
            if lower.contains("authz") || lower.contains("not have access") || lower.contains("permission") || lower.contains("unauthorized") {
                return .failure(.permission)
            }
            return .failure(.failed(String(message.prefix(120))))
        }
        guard let accounts = json[path: "data.viewer.accounts"]?.array, let account = accounts.first else {
            // No account block at all: the key can't see this account's analytics.
            return .failure(.permission)
        }
        guard let rows = account[path: "workersInvocationsAdaptive"]?.array else { return .failure(.failed("Cloudflare sent no Workers data")) }
        var requests = 0, errors = 0
        var names = Set<String>()
        for row in rows {
            guard let r = row[path: "sum.requests"]?.number else { continue }
            requests += max(0, Int(r))
            errors += max(0, Int(row[path: "sum.errors"]?.number ?? 0))
            if let n = row[path: "dimensions.scriptName"]?.string { names.insert(n) }
        }
        return .success(Usage(requests: requests, errors: errors, scripts: names.count))
    }

    // MARK: The `quota.snapshot` payload (read by the app, which feeds QuotaLedger)

    public static let service = "cloudflare-workers"

    public static func payload(_ result: Result<Usage, Problem>, now: Date) -> [String: JSONValue] {
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        var p: [String: JSONValue] = ["service": .string(service), "read_ms": .number(Double(ms))]
        switch result {
        case .success(let u):
            p["used"] = .number(Double(u.requests))
            p["limit"] = .number(Double(dailyLimit))
            p["window"] = .string("day")
            p["resets_ms"] = .number(nextReset(now).timeIntervalSince1970 * 1000)
            p["scripts"] = .number(Double(u.scripts))
        case .failure(let problem):
            p["problem"] = .string(problem.plain)
        }
        return p
    }
}
