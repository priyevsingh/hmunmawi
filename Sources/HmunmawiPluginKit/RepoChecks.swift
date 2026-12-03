import Foundation
import HmunmawiProtocol

/// A repository's checks (GitHub Actions) as the website connections see them: which workflows are red right now on
/// the production branch and on open pull requests. One read of `GET /repos/{repo}/actions/runs` (newest 50 runs) per
/// poll. A public repository needs no token; a private one needs the connection's GitHub token with
/// **Actions: Read**. Shared by the Vercel and Cloudflare connections so "Watch my services" reads one shape.
public enum RepoChecks {
    /// One workflow that is red: the newest finished run of that workflow on that branch failed.
    public struct Red: Equatable, Sendable {
        public var workflow: String
        public var branch: String
        public var sha: String
        public var pr: Int?
        public var url: String?
        public init(workflow: String, branch: String, sha: String, pr: Int? = nil, url: String? = nil) {
            self.workflow = workflow; self.branch = branch; self.sha = sha; self.pr = pr; self.url = url
        }
    }

    static let failed: Set<String> = ["failure", "timed_out", "startup_failure"]

    /// The red workflows in a runs listing (newest first, as GitHub returns it). Only the production `branch` and branches
    /// with an open pull request count (GitHub lists a run's pull requests only while they are open), so a closed or
    /// merged branch never stays red. Runs still going are skipped: the newest *finished* run decides. At most 10.
    public static func red(fromRuns json: JSONValue, branch: String) -> [Red] {
        var seen = Set<String>()
        var out: [Red] = []
        for run in json[path: "workflow_runs"]?.array ?? [] {
            guard let name = run[path: "name"]?.string, let head = run[path: "head_branch"]?.string,
                  let sha = run[path: "head_sha"]?.string, run[path: "status"]?.string == "completed" else { continue }
            let prs = (run[path: "pull_requests"]?.array ?? []).compactMap { $0[path: "number"]?.number }.map { Int($0) }
            guard head == branch || !prs.isEmpty else { continue }
            let key = name + "\u{1F}" + head
            guard seen.insert(key).inserted else { continue }      // an older run of the same workflow on the same branch
            if failed.contains(run[path: "conclusion"]?.string ?? "") {
                out.append(Red(workflow: name, branch: head, sha: sha, pr: head == branch ? nil : prs.first,
                               url: run[path: "html_url"]?.string))
            }
        }
        return Array(out.prefix(10))
    }

    /// The `checks` part of a `deploy.snapshot` payload: `checks_read` (false when GitHub refused, e.g. a private
    /// repository and a token without Actions: Read) and `checks_red`.
    public static func payload(_ reds: [Red]?) -> [String: JSONValue] {
        guard let reds else { return ["checks_read": .bool(false)] }
        return ["checks_read": .bool(true), "checks_red": .array(reds.map { r in
            var o: [String: JSONValue] = ["workflow": .string(r.workflow), "branch": .string(r.branch), "sha": .string(r.sha)]
            if let pr = r.pr { o["pr"] = .number(Double(pr)) }
            if let url = r.url { o["url"] = .string(url) }
            return .object(o)
        })]
    }

    /// A short fingerprint of the red list for event dedupe keys (changes when a workflow turns red or green).
    public static func signature(_ reds: [Red]?) -> String {
        guard let reds else { return "unread" }
        if reds.isEmpty { return "green" }
        return reds.map { "\($0.workflow.prefix(12))@\($0.branch.prefix(20))@\($0.sha.prefix(7))" }.sorted().joined(separator: ",")
    }

    /// Reads the newest 50 runs (token first, then without one for a public repository). nil when GitHub can't be read.
    public static func fetch(_ core: Core, repo: String, branch: String) async -> [Red]? {
        let url = "https://api.github.com/repos/\(repo)/actions/runs?per_page=50"
        var h = ["Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "Hmunmawi"]
        h["Authorization"] = "Bearer {{secret:githubToken}}"
        var response = try? await core.http(HTTPRequestSpec(url: url, headers: h))   // fails at once when no token is saved
        if response?.status != 200 {
            h["Authorization"] = nil
            response = try? await core.http(HTTPRequestSpec(url: url, headers: h))
        }
        guard let r = response, r.status == 200, let json = try? JSONValue.parse(r.body ?? "") else {
            core.log("GitHub: couldn't read \(repo)'s checks (\(response.map { "status \($0.status)" } ?? "no answer")); a private repository needs Actions: Read on the token")
            return nil
        }
        return red(fromRuns: json, branch: branch)
    }
}
