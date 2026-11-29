import Foundation
import HmunmawiPluginKit
import HmunmawiProtocol
import Testing
@testable import HmunmawiCore

@Suite struct CloudflareDeployTests {
    private let sha40 = "0123456789abcdef0123456789abcdef01234567"
    private func answer(_ extra: String = "") -> JSONValue {
        let text = """
        {"success":true,"result":{"deployments":[
          {"id":"182bd5e5-6e1a-4fe4-a799-aa6d9a6ab26e","created_on":"2026-11-29T10:30:00.123Z","source":"wrangler","strategy":"percentage",
           "versions":[{"percentage":100,"version_id":"023e105f-2a42-4f8b-a1c1-73f6a2a30c0f"}]\(extra)},
          {"id":"older","created_on":"2026-11-28T10:30:00.000Z"}]}}
        """
        return try! JSONValue.parse(text)
    }

    @Test func settingsAreValidatedAsTyped() {
        #expect(CloudflareDeploy.validScript("my-site_1"))
        #expect(!CloudflareDeploy.validScript(""))
        #expect(!CloudflareDeploy.validScript("a b"))
        #expect(!CloudflareDeploy.validScript("../x"))
        #expect(!CloudflareDeploy.validScript(String(repeating: "a", count: 64)))
        #expect(CloudflareDeploy.validRepo("owner/name.site"))
        #expect(!CloudflareDeploy.validRepo("owner"))
        #expect(!CloudflareDeploy.validRepo("a/b/c"))
        #expect(CloudflareDeploy.validBranch("release/1.0"))
        #expect(!CloudflareDeploy.validBranch("bad branch"))
        #expect(CloudflareDeploy.validAccount(String(repeating: "a", count: 32)))
        #expect(!CloudflareDeploy.validAccount("short"))
    }

    @Test func readsTheNewestDeploymentWithFractionalSeconds() throws {
        let latest = try #require(CloudflareDeploy.latest(from: answer(#","annotations":{"workers/message":"Deploy \#(sha40)","workers/triggered_by":"deployment"}"#)))
        #expect(latest.id == "182bd5e5-6e1a-4fe4-a799-aa6d9a6ab26e")
        #expect(latest.message == "Deploy \(sha40)")
        #expect(latest.createdAt == CloudflareDeploy.date("2026-11-29T10:30:00.123Z"))
        #expect(CloudflareDeploy.latest(from: try JSONValue.parse(#"{"success":true,"result":{"deployments":[]}}"#)) == nil)
    }

    @Test func commitIdComesFromTheDeployMessage() {
        #expect(CloudflareDeploy.sha(inMessage: sha40) == sha40)
        #expect(CloudflareDeploy.sha(inMessage: "Deploy \(sha40.uppercased()) from CI") == sha40)
        #expect(CloudflareDeploy.sha(inMessage: "abc1234") == "abc1234")
        #expect(CloudflareDeploy.sha(inMessage: "Deploy bug fix.") == nil)
        #expect(CloudflareDeploy.sha(inMessage: "face") == nil)   // too short to be a commit id
        #expect(CloudflareDeploy.sha(inMessage: nil) == nil)
    }

    @Test func withoutAMessageIdADeployAfterTheCommitCountsAsRunningIt() throws {
        let deployed = CloudflareDeploy.Latest(id: "d", createdAt: CloudflareDeploy.date("2026-11-29T10:30:00Z"), message: nil)
        let before = CloudflareDeploy.date("2026-11-29T10:00:00Z"), after = CloudflareDeploy.date("2026-11-29T11:00:00Z")
        let ok = CloudflareDeploy.production(latest: deployed, headSHA: sha40, headAt: before)
        #expect(ok.sha == sha40 && ok.inferred)
        let behind = CloudflareDeploy.production(latest: deployed, headSHA: sha40, headAt: after)
        #expect(behind.sha == nil && !behind.inferred)
        // A message id always wins over the inference.
        let tagged = CloudflareDeploy.Latest(id: "d", createdAt: deployed.createdAt, message: "abc1234")
        #expect(CloudflareDeploy.production(latest: tagged, headSHA: sha40, headAt: before).sha == "abc1234")
    }

    @Test func payloadFeedsTheExistingDeployWatchAndNeverAsksForARedeploy() throws {
        let latest = CloudflareDeploy.Latest(id: "d", createdAt: CloudflareDeploy.date("2026-11-29T10:30:00Z"), message: nil)
        let head = CloudflareDeploy.date("2026-11-29T11:00:00Z")
        let p = CloudflareDeploy.payload(project: "mysite.com", script: "mysite", branch: "main", latest: latest, repo: "owner/name",
                                         headSHA: sha40, headAt: head, checkedAtMs: 1)
        let snap = try #require(DeployWatch.Snapshot(.object(p)))
        #expect(snap.provider == "cloudflare" && !snap.canRedeploy)
        #expect(snap.productionState == "READY" && snap.headSHA == sha40)
        // The commit is 30 minutes newer than the last deploy: behind, with a Cloudflare-specific sentence.
        let now = try #require(head).addingTimeInterval(30 * 60)
        let status = DeployWatch.status(snap, now: now)
        #expect(status == .behind)
        let text = try #require(DeployWatch.sentence(snap, status: status))
        #expect(text.contains("Cloudflare") && !text.contains("Redeploy"))
        // Deployed after the commit: fine.
        let fresh = CloudflareDeploy.payload(project: "mysite.com", script: "mysite", branch: "main", latest: latest, repo: "owner/name",
                                             headSHA: sha40, headAt: CloudflareDeploy.date("2026-11-29T10:00:00Z"), checkedAtMs: 1)
        #expect(DeployWatch.status(try #require(DeployWatch.Snapshot(.object(fresh))), now: now) == .ok)
    }

    @Test func aVercelSnapshotIsUnchanged() throws {
        let v = try #require(DeployWatch.Snapshot(.object(["project": .string("site"), "production_state": .string("READY")])))
        #expect(v.provider == nil && v.canRedeploy)
    }
}
