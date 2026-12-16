import Foundation
import Testing
import HmunmawiProtocol
@testable import HmunmawiCore

/// An add-on may only reach the hosts its manifest lists. 1.7.8 shipped the App Store add-on asking a second rate
/// source that its manifest did not allow, so a currency the ECB lacks stayed unconverted inside the add-on.
@Suite struct AddOnHostsTests {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    private func allowedHosts() throws -> Set<String> {
        let data = try Data(contentsOf: root.appending(path: "AddOns/appstoreconnect/manifest.json"))
        let manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let permissions = try #require(manifest["permissions"] as? [String: Any])
        return Set(try #require(permissions["hosts"] as? [String]))
    }

    @Test func theRateSourcesAreAllowed() throws {
        let hosts = try allowedHosts()
        #expect(hosts.contains("api.frankfurter.dev"))
        #expect(hosts.contains(try #require(URL(string: RateBook.secondaryURL)?.host)))
    }

    @Test func everyHostLiteralInTheAddOnSourcesIsAllowed() throws {
        let hosts = try allowedHosts()
        let dir = root.appending(path: "AddOns/appstoreconnect")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        let pattern = try NSRegularExpression(pattern: #"https://([A-Za-z0-9.-]+)"#)
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let text = String(line)
                for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let host = (text as NSString).substring(with: m.range(at: 1))
                    #expect(hosts.contains(host), "\(file.lastPathComponent) calls \(host), which the manifest does not allow")
                }
            }
        }
    }

    @Test func officialSalesReportKindIsDeclared() throws {
        let data = try Data(contentsOf: root.appending(path: "AddOns/appstoreconnect/manifest.json"))
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        #expect(manifest.mayEmit("revenue.daily"))
        #expect(manifest.mayEmit("cpp_analytics.snapshot"))
        #expect(manifest.mayEmit(OfficialSalesReport.kind),
                "Apple's official daily report event must be in emits, or the core drops it and the ntfy/iMessage rule never fires")
        #expect(manifest.mayEmit(ReleaseStage.stageKind),
                "A confirmed stage change must be in emits, or the Mac and phone alerts are dropped")
        #expect(manifest.poll?.everySeconds == 60)
    }

    @Test func analyticsS3HostsNeverReceiveAscSecrets() throws {
        let data = try Data(contentsOf: root.appending(path: "AddOns/appstoreconnect/manifest.json"))
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        #expect(manifest.permissions.hosts.contains("asp-us-west-2.s3.us-west-2.amazonaws.com"))
        #expect(manifest.permissions.hosts.contains("asp-us-west-2.s3.amazonaws.com"))
        for secret in ["keyID", "issuerID", "privateKey"] {
            #expect(manifest.permissions.secretHosts[secret] == ["api.appstoreconnect.apple.com"],
                    "Secret \(secret) must stay locked exclusively to api.appstoreconnect.apple.com")
        }
    }
}

