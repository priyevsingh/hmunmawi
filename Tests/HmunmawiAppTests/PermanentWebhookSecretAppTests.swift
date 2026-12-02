import Foundation
import Testing
@testable import HmunmawiApp

/// Update worker / redeploy uploads the worker with the same webhook secret it is given (never a new one), and the
/// app has exactly one place that can create it.
@Suite struct PermanentWebhookSecretAppTests {
    @MainActor @Test func redeployMetadataCarriesTheSameSecret() {
        for v2 in [false, true] {
            let m = LivePurchases.hooksWorkerUploadMetadata(kv: "kv", relayKey: "relay", ascSecret: "kept-secret",
                                                            bundleIDs: "com.example.app", deployV2: v2)
            let bindings = m["bindings"] as? [[String: Any]] ?? []
            let asc = bindings.first { $0["name"] as? String == "ASC_WEBHOOK_SECRET" }
            #expect(asc?["text"] as? String == "kept-secret")
        }
    }

    @Test func onlyFirstSetupCanCreateTheSecret() throws {
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/HmunmawiApp/LivePurchases.swift")
        let text = try String(contentsOf: src, encoding: .utf8)
        // One write of the secret, guarded by "no item exists"; no delete anywhere.
        let writes = text.split(separator: "\n").filter { $0.contains("setSecret(") && $0.contains("\"ascWebhookSecret\"") }
        #expect(writes.count == 1)
        #expect(!text.contains("deleteSecret(plugin: \"live\", name: \"ascWebhookSecret\")"))
        #expect(!text.contains("\"hookCloudflareToken\", \"hookRelayKey\", \"ascWebhookSecret\""))
        #expect(!text.contains("SecRandomCopyBytes"))   // the secret is only made by PermanentWebhookSecret.make()
    }
}
