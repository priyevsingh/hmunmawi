import AVFoundation
import CoreImage
import Foundation
import HmunmawiStudio
import ImageIO

/// Opens pictures and clips that came from a website or service: only the normal kinds, only within sane sizes.
enum MediaFiles {
    static let maxClipBytes = StudioRules.maxOwnBytes   // the app keeps clips from websites far smaller
    static let maxPictureBytes = 50_000_000

    private static func head(_ url: URL) throws -> [UInt8] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return [UInt8](try handle.read(upToCount: 16) ?? Data())
    }

    static func picture(_ url: URL) throws -> CGImage {
        let bad = StudioError("“\(url.lastPathComponent)” isn't a normal picture (PNG, JPEG or HEIC).")
        let h = try head(url)
        let brand = h.count >= 12 ? String(decoding: h[4..<12], as: UTF8.self) : ""
        guard h.starts(with: [0x89, 0x50, 0x4E, 0x47]) || h.starts(with: [0xFF, 0xD8, 0xFF])
                || ["ftypheic", "ftypheix", "ftypmif1"].contains(brand) else { throw bad }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else { throw bad }
        guard w <= 12_000, h <= 12_000, w * h <= 60_000_000 else { throw StudioError("“\(url.lastPathComponent)” has too many pixels.") }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw bad }
        return image
    }

    struct Clip {
        let asset: AVURLAsset
        let video: AVAssetTrack
        let audio: AVAssetTrack?
        let seconds: Double
        /// Turned upright, top left at zero.
        let size: CGSize
        let transform: CGAffineTransform
    }

    static func clip(_ url: URL) async throws -> Clip {
        let name = url.lastPathComponent
        let bad = StudioError("“\(name)” isn't a normal video (MP4 or MOV).")
        let h = try head(url)
        guard h.count >= 12, String(decoding: h[4..<8], as: UTF8.self) == "ftyp" else { throw bad }
        // A movie file can point at other files or addresses for its picture or sound: never followed.
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true,
                                                   AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        do {
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw bad }
            let (size, turn, range) = try await video.load(.naturalSize, .preferredTransform, .timeRange)
            let audio = try await asset.loadTracks(withMediaType: .audio).first
            let seconds = range.end.seconds
            guard seconds.isFinite, seconds >= 0.2, size.width >= 64, size.height >= 64 else { throw bad }
            guard seconds <= 180 else { throw StudioError("“\(name)” is longer than 3 minutes.") }
            guard size.width <= 8_192, size.height <= 8_192 else { throw StudioError("“\(name)” has too many pixels.") }
            let box = CGRect(origin: .zero, size: size).applying(turn)
            return Clip(asset: asset, video: video, audio: audio, seconds: seconds, size: box.size,
                        transform: turn.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY)))
        } catch let e as StudioError { throw e } catch { throw bad }
    }

    /// The clip's whole sound as 48 kHz stereo, placed by its own time stamps. No sound track: silence.
    static func sound(_ clip: Clip) throws -> Sound {
        var out = Sound(silence: Int((clip.seconds * Double(Sound.rate)).rounded()))
        guard let track = clip.audio else { return out }
        let reader = try AVAssetReader(asset: clip.asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Sound.rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw StudioError("The sound of a clip can't be read.") }
        reader.add(output)
        guard reader.startReading() else { throw StudioError("The sound of a clip can't be read.") }
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let frames = CMSampleBufferGetNumSamples(buffer)
            var samples = [Float](repeating: 0, count: frames * 2)
            guard CMBlockBufferGetDataLength(block) >= frames * 8,
                  CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: frames * 8, destination: &samples) == noErr else { continue }
            let start = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * Double(Sound.rate)).rounded())
            for i in 0..<frames where start + i >= 0 && start + i < out.count {
                let l = samples[i * 2], r = samples[i * 2 + 1]
                out.left[start + i] = l.isFinite ? l : 0
                out.right[start + i] = r.isFinite ? r : 0
            }
        }
        guard reader.status == .completed else { throw StudioError("The sound of a clip can't be read.") }
        return out
    }
}

/// Reads a clip's pictures in order and answers which one is on screen at a time. Holds two pictures at most.
final class ClipPictures {
    private let reader: AVAssetReader
    private let output: AVAssetReaderOutput
    private var current: CVPixelBuffer?
    private var next: (at: Double, picture: CVPixelBuffer)?
    private(set) var failed = false

    /// A recording of the app: upright, in the asked size, in normal colours whatever it was recorded in (also HDR), and at
    /// an even 30 pictures a second, which a phone's own recording doesn't have.
    init(recording clip: MediaFiles.Clip, from: Double, to: Double, width: Int, height: Int) throws {
        reader = try AVAssetReader(asset: clip.asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: min(to, clip.seconds), preferredTimescale: 600))
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: clip.video)
        layer.setTransform(clip.transform.concatenating(CGAffineTransform(scaleX: CGFloat(width) / clip.size.width, y: CGFloat(height) / clip.size.height)), at: .zero)
        let whole = AVVideoCompositionInstruction.Configuration(layerInstructions: [.init(configuration: layer)], timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: clip.seconds + 1, preferredTimescale: 600)))
        let plan = AVVideoComposition(configuration: .init(colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2, colorTransferFunction: AVVideoTransferFunction_ITU_R_709_2, colorYCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2,
                                                           frameDuration: CMTime(value: 1, timescale: 30), instructions: [AVVideoCompositionInstruction(configuration: whole)], renderSize: CGSize(width: width, height: height)))
        let pictures = AVAssetReaderVideoCompositionOutput(videoTracks: [clip.video], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](), kCVPixelBufferMetalCompatibilityKey as String: true])
        pictures.videoComposition = plan
        pictures.alwaysCopiesSampleData = false
        output = pictures
        guard reader.canAdd(output) else { throw StudioError("The recording of the app can't be read.") }
        reader.add(output)
        guard reader.startReading() else { throw StudioError("The recording of the app can't be read.") }
        advance()
    }

    init(_ clip: MediaFiles.Clip, from: Double, to: Double) throws {
        reader = try AVAssetReader(asset: clip.asset)
        // Starts one picture early, so the first one asked for is always there.
        let start = max(0, from - 0.1)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000), end: CMTime(seconds: to + 0.1, preferredTimescale: 48_000))
        let pictures = AVAssetReaderTrackOutput(track: clip.video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](), kCVPixelBufferMetalCompatibilityKey as String: true])
        pictures.alwaysCopiesSampleData = false
        output = pictures
        guard reader.canAdd(output) else { throw StudioError("The picture of a clip can't be read.") }
        reader.add(output)
        guard reader.startReading() else { throw StudioError("The picture of a clip can't be read.") }
        advance()
    }

    private func advance() {
        next = nil
        while let buffer = output.copyNextSampleBuffer() {
            guard let picture = CMSampleBufferGetImageBuffer(buffer) else { continue }
            next = (CMSampleBufferGetPresentationTimeStamp(buffer).seconds, picture)
            return
        }
        if reader.status == .failed { failed = true }
    }

    /// The picture nearest to `time` in the video's own 30 per second rhythm; the last one stays when the clip runs out.
    func picture(at time: Double) -> CVPixelBuffer? {
        while let n = next, current == nil || n.at <= time + 1.0 / 60 { current = n.picture; advance() }
        return current
    }
}
