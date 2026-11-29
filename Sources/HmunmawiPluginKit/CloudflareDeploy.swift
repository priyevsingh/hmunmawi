import Foundation
import HmunmawiProtocol

/// Pure rules for the Cloudflare add-on's deploy status (no network), so they can be tested.
/// Cloudflare Workers: `GET /accounts/{account}/workers/scripts/{script}/deployments` lists deployments newest first
/// ("the first deployment in the list is the latest deployment actively serving traffic"); each has `id`, `created_on`
/// and optional `annotations["workers/message"]`, which `wrangler deploy --message "<text>"` sets.
public enum CloudflareDeploy {
    // MARK: Validation (typed settings)

    /// Worker names: letters, digits, dashes and underscores, up to 63.
    public static func validScript(_ s: String) -> Bool { s.wholeMatch(of: /[A-Za-z0-9_-]{1,63}/) != nil }
    public static func validRepo(_ s: String) -> Bool { s.wholeMatch(of: /[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}/) != nil }
    public static func validBranch(_ s: String) -> Bool { s.wholeMatch(of: /[A-Za-z0-9._\/-]{1,200}/) != nil }
    public static func validAccount(_ s: String) -> Bool { s.wholeMatch(of: /[0-9a-fA-F]{32}/) != nil }

    // MARK: Reading the API answer

    public struct Latest: Equatable, Sendable {
        public var id: String
        public var createdAt: Date?
        public var message: String?
        public init(id: String, createdAt: Date?, message: String?) { self.id = id; self.createdAt = createdAt; self.message = message }
    }

    /// The newest deployment from the list answer (`result.deployments[0]`), nil when there is none.
    public static func latest(from json: JSONValue) -> Latest? {
        guard let first = json[path: "result.deployments"]?.array?.first, let id = first[path: "id"]?.string else { return nil }
        return Latest(id: id, createdAt: first[path: "created_on"]?.string.flatMap(date),
                      message: first[path: "annotations.workers/message"]?.string)
    }

    /// Cloudflare writes fractional seconds ("2019-12-27T18:11:19.117Z"); GitHub does not.
    public static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    // MARK: Which commit is production running?

    /// A commit id written into the deploy message (`wrangler deploy --message "$GITHUB_SHA"`): a 40-character id
    /// anywhere in it, or a 7 to 40 character id when that is the whole message.
    public static func sha(inMessage message: String?) -> String? {
        guard let m = message?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !m.isEmpty else { return nil }
        if let run = m.matches(of: /[0-9a-f]+/).map({ String($0.output) }).first(where: { $0.count == 40 }) { return run }
        if m.wholeMatch(of: /[0-9a-f]{7,40}/) != nil { return m }
        return nil
    }

    /// The commit production runs. From the deploy message when it carries one. Otherwise, with no id to read, a deploy
    /// made after the branch's newest commit counts as running it (`inferred`), because a push deploys what it pushed;
    /// a deploy older than that commit cannot contain it, so no id is returned and the app can say production is behind.
    public static func production(latest: Latest?, headSHA: String?, headAt: Date?) -> (sha: String?, inferred: Bool) {
        guard let latest else { return (nil, false) }
        if let s = sha(inMessage: latest.message) { return (s, false) }
        if let head = headSHA, let at = headAt, let made = latest.createdAt, made >= at { return (head, true) }
        return (nil, false)
    }

    // MARK: The `deploy.snapshot` payload (same keys the Vercel add-on sends; read by DeployWatch.Snapshot)

    public static func payload(project: String, script: String, branch: String, latest: Latest?, repo: String?,
                               headSHA: String?, headAt: Date?, checkedAtMs: Int64) -> [String: JSONValue] {
        let prod = production(latest: latest, headSHA: headSHA, headAt: headAt)
        var p: [String: JSONValue] = [
            "project": .string(project), "provider": .string("cloudflare"), "cloudflare_script": .string(script),
            "branch": .string(branch),
            // A Worker deployment is live the moment it exists: there is no building/failed state in this list.
            "production_state": latest == nil ? .null : .string("READY"),
            "production_sha": prod.sha.map(JSONValue.string) ?? .null,
            "production_id": latest.map { .string($0.id) } ?? .null,
            "checked_at": .number(Double(checkedAtMs)),
        ]
        if prod.inferred { p["production_sha_inferred"] = .bool(true) }
        if let at = latest?.createdAt { p["production_at"] = .number(at.timeIntervalSince1970 * 1000) }
        if let repo, let headSHA {
            p["repo"] = .string(repo)
            p["head_sha"] = .string(headSHA)
            if let headAt { p["head_at"] = .number(headAt.timeIntervalSince1970 * 1000) }
        }
        return p
    }
}
