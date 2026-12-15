import Foundation
import HmunmawiProtocol

/// Pure rules for the Cloudflare add-on's zone edge security check (no network), so they can be tested.
/// Inspects `/zones/{zone}/rulesets` to verify whether custom WAF (`http_request_firewall_custom`)
/// and burst rate-limiting (`http_ratelimit`) rules are active on the zone.
public enum CloudflareSecurity {
    public struct Posture: Equatable, Sendable {
        public var hasCustomWAF: Bool
        public var hasRateLimit: Bool
        public var rulesetCount: Int

        public var isProtected: Bool { hasCustomWAF && hasRateLimit }

        public init(hasCustomWAF: Bool, hasRateLimit: Bool, rulesetCount: Int) {
            self.hasCustomWAF = hasCustomWAF
            self.hasRateLimit = hasRateLimit
            self.rulesetCount = rulesetCount
        }
    }

    public enum Problem: Error, Equatable, Sendable {
        /// The token lacks Zone -> Zone WAF -> Read permission.
        case permission
        case failed(String)

        public var plain: String {
            switch self {
            case .permission:
                "Add Zone → Zone WAF → Read to your Cloudflare token to check firewall and rate-limit rules."
            case .failed(let message):
                "Could not read Cloudflare security rules: \(message)"
            }
        }
    }

    public static func parse(status: Int, body: String) -> Result<Posture, Problem> {
        if status == 401 || status == 403 { return .failure(.permission) }
        guard status == 200, let json = try? JSONValue.parse(body) else {
            return .failure(.failed("Cloudflare answered with status \(status)"))
        }
        if json[path: "success"] == .bool(false) {
            let msg = json[path: "errors"]?.array?.first?[path: "message"]?.string ?? "unknown error"
            let lower = msg.lowercased()
            if lower.contains("auth") || lower.contains("permission") || lower.contains("access") {
                return .failure(.permission)
            }
            return .failure(.failed(String(msg.prefix(120))))
        }
        guard let rows = json[path: "result"]?.array else {
            return .failure(.failed("Cloudflare sent no rulesets"))
        }
        var custom = false
        var ratelimit = false
        for row in rows {
            switch row[path: "phase"]?.string {
            case "http_request_firewall_custom": custom = true
            case "http_ratelimit": ratelimit = true
            default: break
            }
        }
        return .success(Posture(hasCustomWAF: custom, hasRateLimit: ratelimit, rulesetCount: rows.count))
    }

    public static func sectionPayload(
        _ result: Result<Posture, Problem>,
        siteName: String,
        threats7d: Int = 0
    ) -> [String: JSONValue] {
        let label = siteName.isEmpty ? "your website" : siteName
        switch result {
        case .success(let p):
            let missing: String
            switch (p.hasCustomWAF, p.hasRateLimit) {
            case (true, true):
                missing = ""
            case (false, false):
                missing = "custom WAF and burst rate-limit rules"
            case (false, true):
                missing = "custom WAF exploit-blocking rules"
            case (true, false):
                missing = "a burst rate-limit rule"
            }
            let outcome = p.isProtected
                ? "Protected: custom WAF and rate-limit rules active on \(label) (\(threats7d) threats stopped in 7 days)."
                : "Needs protection: \(missing) missing on \(label). Add free rules in Cloudflare Dashboard → Security → Security rules or with cf CLI."
            return [
                "id": .string("cloudflare-security"),
                "title": .string("Edge security (Cloudflare)"),
                "page": .string("growth"),
                "symbol": .string("shield.lefthalf.filled"),
                "order": .number(13),
                "color": .string("web"),
                "outcome": .string(outcome),
                "figures": .array([
                    .object(["label": .string("Custom WAF phase active"), "value": .number(p.hasCustomWAF ? 1 : 0)]),
                    .object(["label": .string("Rate limit phase active"), "value": .number(p.hasRateLimit ? 1 : 0)]),
                    .object(["label": .string("Threats stopped (7 days)"), "value": .number(Double(max(0, threats7d)))]),
                ]),
            ]
        case .failure(let problem):
            return [
                "id": .string("cloudflare-security"),
                "title": .string("Edge security (Cloudflare)"),
                "page": .string("growth"),
                "symbol": .string("shield.lefthalf.filled"),
                "order": .number(13),
                "color": .string("web"),
                "outcome": .string(problem.plain),
                "figures": .array([
                    .object(["label": .string("Threats stopped (7 days)"), "value": .number(Double(max(0, threats7d)))]),
                ]),
            ]
        }
    }
}
