import Foundation
import Testing
@testable import HmunmawiCore
@testable import HmunmawiProtocol

@Suite struct StudioRowsTests {
    @Test func newestRowWinsAndStays() async throws {
        let store = try Store(path: ":memory:")
        try await store.putStudioRow(id: "a", updated: 5, row: "new")
        try await store.putStudioRow(id: "a", updated: 4, row: "old")
        try await store.putStudioRow(id: "b", updated: 9, row: "b")
        #expect(try await store.studioRows() == ["b", "new"])
    }

    /// Studio's own Keychain areas can't be taken by an add-on; bundled add-ons whose keys the app reads must keep loading.
    @Test func studioNamesAreReserved() {
        for id in ["studio", "studio-upload", "studio.x", "studiokeys", "ai", "applehistory", "live-x"] { #expect(PluginManifest.isReserved(id)) }
        for id in ["youtube", "appstoreconnect", "sentry", "vercel", "ai-notes", "my-studio"] { #expect(!PluginManifest.isReserved(id)) }
    }
}
