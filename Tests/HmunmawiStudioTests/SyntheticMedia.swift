import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import HmunmawiStudio
@testable import HmunmawiStudioMedia

/// Made-up clips and pictures: flat colours and tones, nothing real.
enum SyntheticMedia {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "studio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return StudioFolder.real(url)
    }

    static func sine(_ hertz: Double, seconds: Double, amplitude: Double, phase: Double = 0) -> Sound {
        let wave = (0..<Int(seconds * Double(Sound.rate))).map { Float(amplitude * sin(2 * .pi * hertz * Double($0) / Double(Sound.rate) + phase)) }
        return Sound(left: wave, right: wave)
    }

    static func picture(_ url: URL, width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) throws {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(out, c.makeImage()!, nil)
        guard CGImageDestinationFinalize(out) else { throw StudioError("no picture") }
    }

    /// 24 pictures a second of one grey level (each picture one step brighter), with or without a tone.
    /// `turned`: filmed like a phone held upright, stored on its side, with a bright band that belongs at the top.
    static func clip(_ url: URL, frames: Int, width: Int = 360, height: Int = 640, turned: Bool = false, tone: Sound?) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        if turned { video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
        writer.add(video)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Sound.rate,
                                                                          AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        if tone != nil { writer.add(audio) }
        guard writer.startWriting() else { throw StudioError("no clip") }
        writer.startSession(atSourceTime: .zero)
        var frame = 0, fed = 0
        while frame < frames || fed < (tone?.count ?? 0) {
            guard writer.status == .writing else { throw StudioError("no clip") }
            var moved = false
            if frame < frames, video.isReadyForMoreMediaData {
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
                CVPixelBufferLockBaseAddress(buffer!, [])
                memset(CVPixelBufferGetBaseAddress(buffer!)!, Int32(60 + frame * 2), CVPixelBufferGetDataSize(buffer!))
                if turned {
                    let row = CVPixelBufferGetBytesPerRow(buffer!), base = CVPixelBufferGetBaseAddress(buffer!)!
                    for y in 0..<height { memset(base + y * row, 250, width / 4 * 4) }
                }
                CVPixelBufferUnlockBaseAddress(buffer!, [])
                adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 24))
                frame += 1; moved = true
                if frame == frames { video.markAsFinished() }
            }
            if let tone, fed < tone.count, audio.isReadyForMoreMediaData {
                fed = try Finisher.append(tone, from: fed, to: audio); moved = true
                if fed == tone.count { audio.markAsFinished() }
            }
            if !moved { try await Task.sleep(for: .milliseconds(1)) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioError("no clip") }
    }
}
