import Foundation
import HmunmawiPluginKit

/// Cloudflare: zone analytics (visits that pass through Cloudflare's proxy, full UTC days only, every 3 hours) and, with
/// a Worker name set, deploy status every 15 minutes: which commit production runs and whether the branch has a newer
/// commit that never got deployed (`deploy.snapshot`, the same event the Vercel add-on sends). Every 15 minutes it also reads
/// today's Workers requests against the free 100,000 a day (`quota.snapshot`). Read-only.
struct CloudflareVisitors: HmunmawiPlugin {
    static let query = """
        query($zone: String!, $since: Date!, $until: Date!) { viewer { zones(filter: {zoneTag: $zone}) {
          httpRequests1dGroups(limit: 40, filter: {date_geq: $since, date_lt: $until}, orderBy: [date_ASC]) {
            dimensions { date } sum { pageViews requests threats } uniq { uniques } } } } }
        """

    func poll(core: Core) async throws -> [PluginEvent] {
        let settings = await core.settings
        let now = Date()
        var events: [PluginEvent] = []
        // Deploy status every poll (15 minutes), only when a Worker name is set. It never stops the analytics part.
        if !Self.list(settings, "scriptName").isEmpty {
            do { events += try await deployEvents(core, settings, now: now) }
            catch let e as WireError { core.log("deploy status skipped: \(e.message)") }
        }
        // Workers requests today against the free 100,000 a day, every poll (15 minutes). Never stops the rest.
        if CloudflareDeploy.validAccount(Self.text(settings, "accountID")) {
            events.append(await quotaEvent(core, Self.text(settings, "accountID"), now: now))
        }
        // Analytics at most every 3 hours (each read counts against Cloudflare's API limits).
        if Self.analyticsDue(now) {
            do {
                events += try await analyticsEvents(core, settings)
                Self.markAnalytics(now)
            } catch let e as WireError {
                if events.isEmpty { throw e }   // nothing else to deliver: show the failure as before
                core.log("analytics skipped: \(e.message)")
            }
        }
        return events
    }

    func analyticsEvents(_ core: Core, _ settings: JSONValue) async throws -> [PluginEvent] {
        let account = Self.text(settings, "accountID")
        var zone = Self.text(settings, "zoneID")
        var siteName = Self.text(settings, "siteName")
        let headers = ["Authorization": "Bearer {{secret:apiToken}}", "Content-Type": "application/json"]
        let idPattern = /[0-9a-fA-F]{32}/

        if zone.isEmpty {
            guard account.wholeMatch(of: idPattern) != nil else {
                throw WireError("not_set_up", "Add your Cloudflare Account ID (32 letters and digits) or a Zone ID first")
            }
            let response = try await core.http(HTTPRequestSpec(
                url: "https://api.cloudflare.com/client/v4/zones?account.id=\(account)&per_page=5", headers: headers))
            let json = try Self.checked(response)
            guard let first = json[path: "result"]?.array?.first, let id = first[path: "id"]?.string else {
                throw WireError("cloudflare_failed", "Cloudflare: no website found in this account. Add the Zone ID")
            }
            zone = id
            if siteName.isEmpty { siteName = first[path: "name"]?.string ?? "" }
        }
        guard zone.wholeMatch(of: idPattern) != nil else {
            throw WireError("not_set_up", "The Zone ID should be 32 letters and digits")
        }
        if siteName.isEmpty { siteName = "Website" }

        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.timeZone = TimeZone(identifier: "UTC")
        dayFormat.dateFormat = "yyyy-MM-dd"
        let now = Date()
        let today = dayFormat.string(from: now)
        let since28 = dayFormat.string(from: now.addingTimeInterval(-28 * 86_400))
        let since7 = dayFormat.string(from: now.addingTimeInterval(-7 * 86_400))

        let body = try JSONValue.object([
            "query": .string(Self.query),
            "variables": .object(["zone": .string(zone), "since": .string(since28), "until": .string(today)]),
        ]).canonicalText()
        let response = try await core.http(HTTPRequestSpec(
            method: "POST", url: "https://api.cloudflare.com/client/v4/graphql", headers: headers, body: body))
        let json = try Self.checked(response)
        guard let zones = json[path: "data.viewer.zones"]?.array, let first = zones.first else {
            throw WireError("cloudflare_failed", "Cloudflare: the token cannot read analytics for this website")
        }

        var days: [JSONValue] = [], values: [JSONValue] = []
        var visitors7 = 0.0, pageViews7 = 0.0, visitors28 = 0.0
        var threats7 = 0
        for row in first[path: "httpRequests1dGroups"]?.array ?? [] {
            guard let day = row[path: "dimensions.date"]?.string else { continue }
            let uniques = row[path: "uniq.uniques"]?.number ?? 0
            let pageViews = row[path: "sum.pageViews"]?.number ?? 0
            let threats = Int(row[path: "sum.threats"]?.number ?? 0)
            visitors28 += uniques
            if day >= since7 {
                visitors7 += uniques
                pageViews7 += pageViews
                threats7 += max(0, threats)
            }
            days.append(.string(day))
            values.append(.number(uniques))
        }

        let payload = JSONValue.object([
            "id": .string("cloudflare-visitors"),
            "title": .string("Website traffic (Cloudflare)"),
            "page": .string("growth"),
            "symbol": .string("globe"),
            "order": .number(12),
            "color": .string("web"),
            "outcome": .string("\(Int64(visitors7).formatted()) daily unique addresses added up over 7 days, bots included"),
            "figures": .array([
                .object(["label": .string("Daily unique addresses, added up (7 days)"), "value": .number(visitors7)]),
                .object(["label": .string("Page views, 7 days"), "value": .number(pageViews7)]),
                .object(["label": .string("Daily unique addresses, added up (28 days)"), "value": .number(visitors28)]),
            ]),
            "series": .array([.object([
                "label": .string("Unique addresses each day"), "days": .array(days), "values": .array(values),
            ])]),
        ])
        var out = [PluginEvent(kind: "section.snapshot", app: siteName, payload: payload,
                               occurredAt: Int64(now.timeIntervalSince1970 * 1000),
                               dedupeKey: "section.snapshot-cloudflare-visitors-\(zone.lowercased())-\(today)-\(Self.utcHour())")]   // UTC hour with the UTC date
        // Check zone WAF/rate-limit posture (non-fatal if the token lacks Zone WAF Read).
        if let secResp = try? await core.http(HTTPRequestSpec(
            url: "https://api.cloudflare.com/client/v4/zones/\(zone)/rulesets", headers: headers)) {
            let posture = CloudflareSecurity.parse(status: secResp.status, body: secResp.body ?? "")
            let secPayload = JSONValue.object(CloudflareSecurity.sectionPayload(posture, siteName: siteName, threats7d: threats7))
            out.append(PluginEvent(kind: "section.snapshot", app: siteName, payload: secPayload,
                                   occurredAt: Int64(now.timeIntervalSince1970 * 1000),
                                   dedupeKey: "section.snapshot-cloudflare-security-\(zone.lowercased())-\(today)-\(Self.utcHour())"))
        }
        // When the token itself expires (once a day; a token without an end date says so). Never fails the poll.
        if let login = await Self.tokenExpiry(core: core, account: account, headers: headers, today: today) { out.append(login) }
        return out
    }

    // MARK: Workers requests today (the free plan's daily limit)

    func quotaEvent(_ core: Core, _ account: String, now: Date) async -> PluginEvent {
        let headers = ["Authorization": "Bearer {{secret:apiToken}}", "Content-Type": "application/json"]
        var result: Result<CloudflareQuota.Usage, CloudflareQuota.Problem>
        do {
            let body = try JSONValue.object([
                "query": .string(CloudflareQuota.query),
                "variables": .object(["account": .string(account), "since": .string(CloudflareQuota.sinceText(now))]),
            ]).canonicalText()
            let r = try await core.http(HTTPRequestSpec(method: "POST", url: "https://api.cloudflare.com/client/v4/graphql", headers: headers, body: body))
            result = CloudflareQuota.parse(status: r.status, body: r.body ?? "")
        } catch {
            result = .failure(.failed("Cloudflare didn't answer"))
        }
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        return PluginEvent(kind: "quota.snapshot", app: "Cloudflare Workers", payload: .object(CloudflareQuota.payload(result, now: now)),
                           occurredAt: ms, dedupeKey: "quota-cloudflare-workers-\(Int(now.timeIntervalSince1970 / 900))")
    }

    // MARK: Deploy status

    func deployEvents(_ core: Core, _ settings: JSONValue, now: Date) async throws -> [PluginEvent] {
        let account = Self.text(settings, "accountID")
        guard CloudflareDeploy.validAccount(account) else {
            throw WireError("not_set_up", "Add your Cloudflare Account ID (32 letters and digits) to read deploys")
        }
        let scripts = Self.list(settings, "scriptName")
        guard scripts.allSatisfy(CloudflareDeploy.validScript) else {
            throw WireError("not_set_up", "The Worker name uses letters, digits, dashes and underscores (up to 63); comma-separated for several")
        }
        let repos = Self.list(settings, "repo"), branches = Self.list(settings, "branch"), names = Self.list(settings, "siteName")
        let headers = ["Authorization": "Bearer {{secret:apiToken}}", "Content-Type": "application/json"]
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        var out: [PluginEvent] = []
        for (i, script) in scripts.enumerated() {
            let repoSetting = repos.count == scripts.count ? repos[i] : (scripts.count == 1 ? (repos.first ?? "") : "")
            let repo = CloudflareDeploy.validRepo(repoSetting) ? repoSetting : nil
            let branch = (branches.count == scripts.count ? branches[i] : (branches.first ?? "")).isEmpty
                ? "main" : (branches.count == scripts.count ? branches[i] : branches[0])
            guard CloudflareDeploy.validBranch(branch) else { throw WireError("not_set_up", "That branch name has characters Git doesn't use") }
            let label = scripts.count == 1 && !(names.first ?? "").isEmpty ? names[0] : script

            let r = try await core.http(HTTPRequestSpec(
                url: "https://api.cloudflare.com/client/v4/accounts/\(account)/workers/scripts/\(script)/deployments?per_page=5", headers: headers))
            let latest = CloudflareDeploy.latest(from: try Self.checkedDeploy(r, script: script))
            let head = repo == nil ? nil : await Self.head(core, repo: repo!, branch: branch)
            var payload = CloudflareDeploy.payload(project: label, script: script, branch: branch, latest: latest, repo: repo,
                                                   headSHA: head?.sha, headAt: head?.at, checkedAtMs: ms)
            // The repository's checks (GitHub Actions) on the branch and open pull requests, for "Watch my services".
            var checks = "none"
            if let repo {
                let reds = await RepoChecks.fetch(core, repo: repo, branch: branch)
                payload.merge(RepoChecks.payload(reds)) { _, new in new }
                checks = RepoChecks.signature(reds)
            }
            let key = (["production_sha", "production_id", "head_sha"].map { payload[$0]?.string ?? "-" } + [checks]).joined(separator: "|")
            out.append(PluginEvent(kind: "deploy.snapshot", app: label, payload: .object(payload), occurredAt: ms,
                                   dedupeKey: "deploy-cloudflare-\(script)-\(key)-\(Int(now.timeIntervalSince1970 / 3600))"))
        }
        return out
    }

    /// The branch's newest commit from GitHub. A public repository needs no token; a private one uses the optional one.
    static func head(_ core: Core, repo: String, branch: String) async -> (sha: String, at: Date?)? {
        let url = "https://api.github.com/repos/\(repo)/commits/\(branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch)"
        var h = ["Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "Hmunmawi"]
        h["Authorization"] = "Bearer {{secret:githubToken}}"
        var response = try? await core.http(HTTPRequestSpec(url: url, headers: h))   // fails at once when no token is saved
        if response?.status != 200 {
            h["Authorization"] = nil
            response = try? await core.http(HTTPRequestSpec(url: url, headers: h))
        }
        guard let r = response, r.status == 200, let json = try? JSONValue.parse(r.body ?? ""), let sha = json[path: "sha"]?.string else {
            core.log("GitHub: couldn't read \(repo)@\(branch) (\(response.map { "status \($0.status)" } ?? "no answer"))")
            return nil
        }
        let at = (json[path: "commit.committer.date"]?.string ?? json[path: "commit.author.date"]?.string).flatMap(CloudflareDeploy.date)
        return (sha, at)
    }

    static func checkedDeploy(_ response: HTTPResponseSpec, script: String) throws -> JSONValue {
        let json = (try? JSONValue.parse(response.body ?? "")) ?? .null
        let message = json[path: "errors"]?.array?.first?[path: "message"]?.string
        switch response.status {
        case 200:
            if let message { throw WireError("cloudflare_failed", "Cloudflare: \(message)") }
            return json
        case 401, 403:
            throw WireError("cloudflare_failed", "Cloudflare did not accept the token for deploys. Add Account → Workers Scripts → Read to it")
        case 404:
            throw WireError("cloudflare_failed", "Cloudflare could not find a Worker named \(script) in this account")
        default:
            throw WireError("cloudflare_failed", "Cloudflare: \(message ?? "status \(response.status)")")
        }
    }

    // MARK: Analytics pacing (the poll runs every 15 minutes for deploys)

    static func stamp() -> URL {
        let d = URL.applicationSupportDirectory.appending(path: "Hmunmawi/AddOnState/cloudflare", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d.appending(path: "analytics.txt")
    }
    static func analyticsDue(_ now: Date) -> Bool {
        guard let t = (try? String(contentsOf: stamp(), encoding: .utf8)).flatMap(Double.init) else { return true }
        return now.timeIntervalSince1970 - t >= 3 * 3600 - 60
    }
    static func markAnalytics(_ now: Date) { StateFile.write(String(now.timeIntervalSince1970), to: stamp()) }

    static func list(_ settings: JSONValue, _ key: String) -> [String] {
        text(settings, key).split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Cloudflare's own answer to "is this token valid, and until when?". A user token is checked at
    /// /user/tokens/verify, an account-owned one at /accounts/<id>/tokens/verify.
    static func tokenExpiry(core: Core, account: String, headers: [String: String], today: String) async -> PluginEvent? {
        var urls = ["https://api.cloudflare.com/client/v4/user/tokens/verify"]
        if account.wholeMatch(of: /[0-9a-fA-F]{32}/) != nil { urls.append("https://api.cloudflare.com/client/v4/accounts/\(account)/tokens/verify") }
        for url in urls {
            guard let r = try? await core.http(HTTPRequestSpec(url: url, headers: headers)), r.status == 200,
                  let json = try? JSONValue.parse(r.body ?? ""), json[path: "success"] == .bool(true) else { continue }
            let expires = json[path: "result.expires_on"]?.string
            return PluginEvent(kind: "login.cloudflare.snapshot", app: nil,
                               payload: .object(["name": .string("Cloudflare API token"), "connection": .string("cloudflare"),
                                                 "expires": expires.map(JSONValue.string) ?? .null,
                                                 "status": .string(json[path: "result.status"]?.string ?? "active")]),
                               occurredAt: Int64(Date.now.timeIntervalSince1970 * 1000), dedupeKey: "login-cloudflare-\(today)")
        }
        return nil
    }

    static func text(_ settings: JSONValue, _ key: String) -> String {
        settings[path: key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func checked(_ response: HTTPResponseSpec) throws -> JSONValue {
        let json = (try? JSONValue.parse(response.body ?? "")) ?? .null
        let message = json[path: "errors"]?.array?.first?[path: "message"]?.string
        switch response.status {
        case 200:
            if let message { throw WireError("cloudflare_failed", "Cloudflare: \(message)") }
            return json
        case 401, 403:
            throw WireError("cloudflare_failed", "Cloudflare did not accept the API token. It needs Analytics Read for this website")
        default:
            throw WireError("cloudflare_failed", "Cloudflare: \(message ?? "status \(response.status)")")
        }
    }
}

extension CloudflareVisitors {
    /// The hour in UTC, matching the UTC date in the same key (a local hour repeated within one UTC day).
    static func utcHour() -> Int {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        return c.component(.hour, from: .now)
    }
}

await PluginRuntime.run(CloudflareVisitors())
