import Foundation
import Testing
@testable import HmunmawiPluginKit

@Suite struct CloudflareSecurityTests {
    @Test func detectsProtectedZone() throws {
        let body = """
        {"success":true,"result":[
          {"phase":"http_request_firewall_managed"},
          {"phase":"http_request_firewall_custom"},
          {"phase":"http_ratelimit"}
        ]}
        """
        let p = try CloudflareSecurity.parse(status: 200, body: body).get()
        #expect(p == CloudflareSecurity.Posture(hasCustomWAF: true, hasRateLimit: true, rulesetCount: 3))
        #expect(p.isProtected)

        let payload = CloudflareSecurity.sectionPayload(.success(p), siteName: "mysite.com", threats7d: 42)
        #expect(payload["outcome"]?.string?.contains("Protected:") == true)
        #expect(payload["outcome"]?.string?.contains("42 threats") == true)
    }

    @Test func flagsMissingRulesWithPlainGuidance() throws {
        let body = """
        {"success":true,"result":[{"phase":"ddos_l7"}]}
        """
        let p = try CloudflareSecurity.parse(status: 200, body: body).get()
        #expect(!p.isProtected)
        #expect(!p.hasCustomWAF)
        #expect(!p.hasRateLimit)

        let payload = CloudflareSecurity.sectionPayload(.success(p), siteName: "mysite.com", threats7d: 5)
        #expect(payload["outcome"]?.string?.contains("Needs protection:") == true)
        #expect(payload["outcome"]?.string?.contains("cf CLI") == true)
    }

    @Test func handlesPermissionAndBadResponses() {
        #expect(CloudflareSecurity.parse(status: 403, body: "{}") == .failure(.permission))
        #expect(CloudflareSecurity.parse(status: 401, body: "") == .failure(.permission))
        let err = #"{"success":false,"errors":[{"message":"Authentication error"}]}"#
        #expect(CloudflareSecurity.parse(status: 200, body: err) == .failure(.permission))
        if case .failure(.failed) = CloudflareSecurity.parse(status: 500, body: "oops") {} else {
            Issue.record("expected failed for 500")
        }
    }
}
