import CryptoKit
import Foundation

/// The engine's side of "Studio works in Google Flow itself". The files still go the same way as every file from a website.
extension StudioEngine {
    /// Only what Studio downloads itself counts from now on, so nothing in Downloads is picked up beside it.
    public func flowStarts(_ id: String) throws -> Short {
        try change(id) { s in try mustBe(s, .picture, .clips); try notMaking(s); s.openedSite = nil; s.refused = [] }
    }

    /// Hands in what Flow made. Several clips are sorted by what is said in them; `sure` only when each one clearly says its line.
    public func addFromFlow(_ files: [URL], to id: String, clip: Int?) async throws -> (short: Short, sure: Bool) {
        try await take(files, to: id, clip: clip, byWords: files.count > 1)
    }

    /// The name a picture gets on Flow: made from its content, so the same picture is uploaded once and never mistaken for another.
    public nonisolated static func flowName(_ picture: Data) -> String {
        "studio-" + SHA256.hash(data: picture).prefix(8).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }
}
