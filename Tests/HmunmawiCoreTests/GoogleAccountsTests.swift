import Foundation
import XCTest
@testable import HmunmawiCore

final class GoogleAccountsTests: XCTestCase {
    func testSaveAndLoadRoundTripWith0600Permissions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hm-google-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(GoogleAccountsStore.fileName)

        let cfg = GoogleAccountConfig(
            searchConsoleEmail: "studio@example.com",
            cloudConsoleEmail: "cloud@example.com",
            defaultCloudProject: "demo-project-123",
            preferAPI: true,
            siteOverrides: ["client.example": "client@example.com"]
        )
        try GoogleAccountsStore.save(cfg, to: file)

        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)

        let loaded = GoogleAccountsStore.load(file)
        XCTAssertEqual(loaded, cfg)
    }

    func testRouteURLInjectsAuthUserAndDefaultProject() {
        let cfg = GoogleAccountConfig(
            searchConsoleEmail: "studio@example.com",
            cloudConsoleEmail: "cloud@example.com",
            defaultCloudProject: "demo-project-123",
            siteOverrides: ["client.example": "client@example.com"]
        )

        let gsc = GoogleAccountsStore.routeURL(
            "https://search.google.com/search-console/inspect?authuser=0&resource_id=sc-domain:example.com",
            config: cfg
        )
        XCTAssertTrue(gsc.contains("authuser=studio@example.com"))
        XCTAssertFalse(gsc.contains("authuser=0"))

        let override = GoogleAccountsStore.routeURL(
            "https://search.google.com/search-console/sitemaps?resource_id=sc-domain:client.example",
            siteOrProject: "client.example",
            config: cfg
        )
        XCTAssertTrue(override.contains("authuser=client@example.com"))

        let gcp = GoogleAccountsStore.routeURL("https://console.cloud.google.com/auth/audience", config: cfg)
        XCTAssertTrue(gcp.contains("authuser=cloud@example.com"))
        XCTAssertTrue(gcp.contains("project=demo-project-123"))

        let unrelated = "https://example.com/page?a=1"
        XCTAssertEqual(GoogleAccountsStore.routeURL(unrelated, config: cfg), unrelated)
    }

    func testSafariFixRoutesURLAndDetectsAccountSwitch() {
        let cfg = GoogleAccountConfig(searchConsoleEmail: "studio@example.com")
        let script = SafariFix.openScript(
            "https://search.google.com/search-console/inspect?resource_id=sc-domain:example.com",
            googleAccounts: cfg
        )
        XCTAssertNotNil(script)
        XCTAssertTrue(script?.contains("authuser=studio@example.com") == true)

        XCTAssertTrue(SafariFix.needsAccountSwitch("You need additional access to the project: foo"))
        XCTAssertTrue(SafariFix.needsAccountSwitch("Missing or blocked permissions"))
        XCTAssertFalse(SafariFix.needsAccountSwitch("Publishing status: Testing"))
    }
}
