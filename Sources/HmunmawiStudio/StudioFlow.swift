import CryptoKit
import Foundation

extension Short {
    /// Fingerprint of what a picture or clips on Flow are made from. With another one the result belongs to an older version.
    public func flowPrint(_ part: Int) -> String {
        var all = [app, topic, look, language, ownPrompt ?? "-", part == FlowAttempt.picture ? "" : picture ?? ""]
        for l in lines { all.append(l.text) }
        return SHA256.hash(data: (try? JSONEncoder().encode(all)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
    /// What this attempt brought and is in the Short already.
    public func has(_ a: FlowAttempt) -> Set<String> { fromFlow?.attempt == a.id ? Set(fromFlow?.media ?? []) : [] }
    public func hasAll(_ a: FlowAttempt) -> Bool { has(a).count >= a.count }
}

/// The engine's side of "Studio works in Google Flow itself". The files still go the same way as every file from a website.
extension StudioEngine {
    static let flowChanged = StudioError("The words, the look or the picture changed after this was started on Flow, so its result wasn't used.")

    /// Only what Studio downloads itself counts from now on, so nothing in Downloads is picked up beside it.
    public func flowStarts(_ id: String) throws -> Short {
        try change(id) { s in try mustBe(s, .picture, .clips); try notMaking(s); s.openedSite = nil; s.refused = [] }
    }

    /// Whether the Short is still the one this attempt was made for.
    public func stillFits(_ a: FlowAttempt) throws { try Self.fits(short(a.short), a) }
    static func fits(_ s: Short, _ a: FlowAttempt) throws {
        guard a.part == FlowAttempt.picture ? s.state == .picture : s.state == .clips, s.flowPrint(a.part) == a.print else { throw flowChanged }
    }

    /// Hands in what Flow made, each file once: what is in the Short already is left out. Several clips are sorted by what is
    /// said in them, among the lines that still miss one.
    public func addFromFlow(_ files: [(media: String, file: URL)], for a: FlowAttempt) async throws -> Short {
        let s = try short(a.short), rest = files.filter { !s.has(a).contains($0.media) }
        try Self.fits(s, a)
        guard !rest.isEmpty else { return s }
        return try await take(rest.map(\.file), to: a.short, clip: a.part >= 0 ? a.part : nil, flow: (a, rest.map(\.media)))
    }

    /// Goes on with exactly these pictures, if nothing changed since the attempt.
    public func useFromFlow(_ a: FlowAttempt, _ pictures: [String]) throws -> Short {
        let s = try short(a.short)
        try Self.fits(s, a)
        guard s.hasAll(a), let first = pictures.first else { throw StudioError(Self.changedText) }
        return s.state == .picture ? try usePicture(a.short, first) : try useClips(a.short, pictures)
    }

    /// The name a picture gets on Flow: made from its content, so the same picture is uploaded once and never mistaken for another.
    public nonisolated static func flowName(_ picture: Data) -> String {
        "studio-" + SHA256.hash(data: picture).prefix(8).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }
}
