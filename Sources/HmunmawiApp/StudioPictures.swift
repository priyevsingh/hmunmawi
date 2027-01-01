import AVKit
import ImageIO
import SwiftUI

/// Small pictures for the Studio page: read and shrunk off the main thread, kept in memory up to 30 MB.
final class StudioThumbs: @unchecked Sendable {
    static let shared = StudioThumbs()
    static let limit = 30 * 1024 * 1024
    private let cache = NSCache<NSString, CGImage>()
    private init() { cache.totalCostLimit = Self.limit }

    func image(_ url: URL, points: CGFloat, turn: Int, version: String = "") async -> CGImage? {
        let key = "\(url.path)|\(Int(points))|\(turn)|\(version)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let made = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: Int(points * 2)] as CFDictionary)
        }.value
        if let made { cache.setObject(made, forKey: key, cost: made.bytesPerRow * made.height) }
        return made
    }
    func clear() { cache.removeAllObjects() }
}

/// An upright picture (9:16) from the helper's safe copy.
struct StudioPicture: View {
    let url: URL?
    let label: String
    var width: CGFloat = 236
    var turn = 0
    /// The hash of the file, where the same name can hold another picture later.
    var version = ""
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.06)
            if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill) }
        }
        .frame(width: width, height: width * 16 / 9)
        .clipShape(.rect(cornerRadius: width > 150 ? 18 : 12))
        .overlay(RoundedRectangle(cornerRadius: width > 150 ? 18 : 12).strokeBorder(Color.primary.opacity(0.1)))
        .accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.isImage)
        .task(id: "\(url?.path ?? "")|\(turn)|\(version)") { image = nil; if let url { image = await StudioThumbs.shared.image(url, points: width * 16 / 9, turn: turn, version: version) } }
    }
}

/// Plays the finished video with the system's controls. Made only while it is on screen and let go with it.
struct StudioPlayer: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .inline; v.videoGravity = .resizeAspect; v.allowsPictureInPicturePlayback = false
        v.player = AVPlayer(url: url)
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if (v.player?.currentItem?.asset as? AVURLAsset)?.url != url { v.player?.pause(); v.player = AVPlayer(url: url) }
    }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) { v.player?.pause(); v.player = nil }
}
