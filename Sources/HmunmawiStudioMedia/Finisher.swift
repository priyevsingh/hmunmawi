import AVFoundation
import CoreImage
import Foundation
import HmunmawiStudio
import VideoToolbox

/// Builds the finished Short from a folder: joins the clips, lays the app screen, captions and end card over them,
/// sets the sound level and encodes, in one pass. Runs only inside the helper program.
public struct Finisher: Sendable {
    public static let loudnessTarget = -14.5, peakLimit = -1.5
    static let rate = 30
    static let neededBytes: Int64 = 2_000_000_000

    let folder: StudioFolder
    let progress: @Sendable (String, Double) -> Void

    public init(folder: StudioFolder, progress: @escaping @Sendable (String, Double) -> Void) {
        self.folder = folder; self.progress = progress
    }

    private struct Part {
        var clip: MediaFiles.Clip
        var from: Double
        var frames: Int
        var firstFrame: Int
        var small: CIImage?
        var large: CIImage?
        /// Frame (in the finished video) from which the large app screen is shown.
        var largeFrom: Int?
        var recording: Recording?
        /// An own video: read upright, in normal colours and at an even pace, already as large as the video needs it.
        var even: MediaFiles.Clip?
    }
    /// The app's own recording, large from `playFrom` (frame in the finished video), also through the clips after it.
    private struct Recording {
        var clip: MediaFiles.Clip
        var start: Double
        var playFrom: Int
        var width: Int, height: Int
        var mask: CIImage
    }
    private struct Timed { var from: Int; var to: Int; var image: CIImage }

    public func run() async throws -> StudioResult {
        let began = ContinuousClock.now
        folder.removeLeftovers()
        let project = try folder.project()
        guard folder.freeBytes() >= Self.neededBytes else { throw StudioError("There isn't enough free space: 2 GB are needed to finish a Short.") }

        var parts: [Part] = [], sounds: [Sound] = [], captions: [StudioResult.Caption] = [], checks: [StudioResult.WordCheck] = []
        var labels: [Timed] = [], frame = 0
        func at(_ seconds: Double) -> Int { Int((seconds * Double(Self.rate)).rounded()) }

        for (index, item) in project.clips.enumerated() {
            progress("listen", Double(index) / Double(project.clips.count))
            let clip = try await MediaFiles.clip(folder.file(item.file, maxBytes: MediaFiles.maxClipBytes))
            let sound = try MediaFiles.sound(clip)
            let heard = try await words(of: sound, language: project.language, number: index)
            let language = project.language

            // Only the spoken part is kept, with a little air around it.
            let own = item.own == true
            let from = own ? 0 : heard?.first.map { max(0, $0.start - 0.25) } ?? 0
            let to = own ? clip.seconds : max(from + 0.2, min(clip.seconds, heard?.last.map { $0.end + 0.35 } ?? clip.seconds))
            let line = own && item.line.isEmpty && item.silent != true ? (heard ?? []).map(\.text).joined(separator: " ") : item.line
            let frames = max(1, at(to - from))
            guard frame + frames <= 180 * Self.rate else { throw StudioError("The Short would be longer than 3 minutes.") }
            let offset = Double(frame) / Double(Self.rate) - from

            let timed = Captions.times(line: line, heard: heard ?? [], from: from, to: to, language: language)
            let end = Double(frame + frames) / Double(Self.rate)
            captions += Captions.groups(timed).map {
                .init(start: $0.start + offset, end: min(end, $0.end + offset), text: $0.text.uppercased(with: Locale(identifier: language)))
            }
            if let heard {
                let said = heard.map(\.text).joined(separator: " ")
                let likeness = Captions.likeness(line, said, language: language)
                checks.append(.init(state: likeness >= 0.9 ? .matches : .differs, heard: said, likeness: likeness))
            } else {
                checks.append(.init(state: .notChecked, heard: "", likeness: 0))
            }

            var part = Part(clip: clip, from: from, frames: frames, firstFrame: frame)
            if own {
                let scale = max(CGFloat(Overlay.width) / clip.size.width, CGFloat(Overlay.height) / clip.size.height)
                func even(_ v: CGFloat) -> CGFloat { (v * scale / 2).rounded(.up) * 2 }
                part.even = .init(asset: clip.asset, video: clip.video, audio: clip.audio, seconds: clip.seconds, size: CGSize(width: even(clip.size.width), height: even(clip.size.height)), transform: .identity)
            }
            if let screen = item.screen, let file = screen.video {
                if screen.goesOn == true, let before = parts.last?.recording {
                    part.recording = before; part.largeFrom = frame
                } else {
                    let film = try await MediaFiles.clip(folder.file(file, maxBytes: MediaFiles.maxClipBytes))
                    let start = min(max(0, screen.start ?? 0), max(0, film.seconds - 0.5)), ratio = film.size.height / film.size.width
                    if let word = screen.fullFromWord {
                        // A word that wasn't heard: from the middle of the clip, so the app is always seen.
                        let wanted = Captions.pieces(word, language: language)
                        let spoken = heard == nil ? nil : timed.first { !wanted.isEmpty && Captions.pieces($0.word, language: language) == wanted }
                        part.largeFrom = spoken.map { min(frame + frames, max(frame, at($0.start + offset - 0.1))) } ?? frame + frames / 2
                        let still = try await Checker.still(film.asset, at: start, side: 960)
                        part.small = try Overlay.card(still, crop: nil, x: screen.x, y: screen.y, width: min(screen.width, Int(717 / ratio)), radius: 34)
                    } else { part.largeFrom = frame }
                    // As wide as the video, or as tall as the room above the captions. Even numbers, as video needs them.
                    let width = max(16, Int(min(1_016, 1_300 / ratio)) / 2 * 2), height = max(16, Int(CGFloat(width) * ratio) / 2 * 2)
                    let y = max(100, (1_400 - height) / 2)
                    part.recording = .init(clip: film, start: start, playFrom: part.largeFrom!, width: width, height: height,
                                           mask: try Overlay.mask(x: (Overlay.width - width) / 2, y: y, width: width, height: height, radius: 48))
                }
            } else if let screen = item.screen {
                let image = try MediaFiles.picture(folder.file(screen.image, maxBytes: MediaFiles.maxPictureBytes))
                part.small = try Overlay.card(image, crop: screen.crop, x: screen.x, y: screen.y, width: screen.width, radius: 34)
                if let word = screen.fullFromWord {
                    let wanted = Captions.pieces(word, language: language)
                    if let spoken = timed.first(where: { !wanted.isEmpty && Captions.pieces($0.word, language: language) == wanted }) {
                        part.largeFrom = min(frame + frames, max(frame, at(spoken.start + offset - 0.1)))
                        let ratio = screen.crop.map { Double($0[3]) / Double(max(1, $0[2])) } ?? Double(image.height) / Double(image.width)
                        // As wide as the video, or as tall as the room above the note.
                        let width = min(1016, Int(1_130 / max(ratio, 0.01)))
                        let tall = Int(Double(width) * ratio)
                        part.large = try Overlay.card(image, crop: screen.crop, x: (Overlay.width - width) / 2, y: min(480, max(100, 1_230 - tall)), width: width, radius: 48)
                    }
                }
            }
            let labelEnd = part.largeFrom ?? (frame + frames)
            if let label = item.label, let image = try Overlay.text(label, .label, centreY: 1_290) {
                labels.append(Timed(from: frame + at(0.15), to: part.largeFrom == nil ? labelEnd - at(0.1) : labelEnd, image: image))
            }
            if let start = part.largeFrom, let label = item.screen?.fullLabel, let image = try Overlay.text(label, .label, centreY: 1_290) {
                labels.append(Timed(from: start, to: frame + frames, image: image))
            }

            var cut = Sound(silence: frames * Sound.rate / Self.rate)
            let first = Int((from * Double(Sound.rate)).rounded()), length = min(cut.count, sound.count - first)
            if length > 0 {
                cut.left.replaceSubrange(0..<length, with: sound.left[first..<(first + length)])
                cut.right.replaceSubrange(0..<length, with: sound.right[first..<(first + length)])
            }
            cut.softenEnds()
            sounds.append(cut); parts.append(part)
            frame += frames
        }
        let clipFrames = frame
        var endImage: CIImage?
        if let end = project.end {
            endImage = try Overlay.endCard(end, icon: MediaFiles.picture(folder.file(end.icon, maxBytes: MediaFiles.maxPictureBytes)))
            frame += at(end.seconds)
            guard frame <= 180 * Self.rate else { throw StudioError("With the end card the Short would be longer than 3 minutes. Use a video of at most 2 minutes 57 seconds.") }
        }
        let total = frame

        progress("sound", 0)
        var joined = Sound(silence: 0)
        for s in Loudness.evened(sounds) { joined.append(s) }
        joined.append(Sound(silence: (total - clipFrames) * Sound.rate / Self.rate))
        let sound = try await levelled(joined)

        let texts = try captions.compactMap { c in
            try Overlay.text(c.text, .caption, centreY: 1_500).map { Timed(from: at(c.start), to: at(c.end), image: $0) }
        }
        let layers = labels + texts
        let hardware = project.encoder != .software && Self.hasHardwareEncoder()
        var usedHardware = hardware
        do {
            try await write(parts: parts, layers: layers, end: endImage, clipFrames: clipFrames, total: total, sound: sound, hardware: hardware)
        } catch is EncoderProblem where hardware {
            // The video chip is busy or refused: once more without it.
            usedHardware = false
            try await write(parts: parts, layers: layers, end: endImage, clipFrames: clipFrames, total: total, sound: sound, hardware: false)
        }
        folder.removeLeftovers()

        // Measured on the finished file.
        progress("measure", 0)
        let made = try await MediaFiles.clip(folder.video)
        let final = try MediaFiles.sound(made)
        let result = StudioResult(video: StudioFolder.videoName, seconds: made.seconds,
                                  cuts: parts.map { Double($0.firstFrame) / Double(Self.rate) } + (endImage == nil ? [] : [Double(clipFrames) / Double(Self.rate)]),
                                  captions: captions, wordChecks: checks, loudness: Loudness.integrated(final),
                                  truePeak: final.left.contains { $0 != 0 } ? Loudness.truePeak(final) : nil, hardwareEncoder: usedHardware,
                                  workSeconds: (ContinuousClock.now - began) / .seconds(1), peakMemoryMB: Self.peakMemoryMB())
        guard abs(made.seconds - Double(total) / Double(Self.rate)) < 0.1 else { throw StudioError("The finished video has the wrong length.") }
        if let peak = result.truePeak, peak > Self.peakLimit { throw StudioError("The sound of the finished video is too loud in one place.") }
        // The cover: the first picture, a moment in so it isn't a closed eye or a fade.
        let cover = try await Checker.still(made.asset, at: min(0.4, made.seconds / 2), side: Overlay.height)
        try Checker.save(cover, as: StudioFolder.coverName, side: Overlay.height, in: folder)
        try folder.save(result)
        progress("done", 1)
        return result
    }

    // MARK: Sound

    private func words(of sound: Sound, language: String, number: Int) async throws -> [HeardWord]? {
        let file = folder.temporary.appending(path: "speech-\(number).wav")
        try FileManager.default.createDirectory(at: folder.temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: file) }
        try SpeechWords.write(sound, to: file)
        // Nothing recognised counts as not checked: the clip is then kept whole.
        guard let heard = await SpeechWords.heard(in: file, language: language), !heard.isEmpty else { return nil }
        return heard
    }

    private static var audioSettings: [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Sound.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000]
    }

    /// Encoding can push peaks up again. So the sound is encoded on its own first, measured, and given more room until
    /// the encoded version keeps the limit; the same samples then go into the video.
    private func levelled(_ raw: Sound) async throws -> Sound {
        guard Loudness.integrated(raw) != nil else { return raw }
        var ceiling = Self.peakLimit - 0.3
        var sound = raw
        let file = folder.temporary.appending(path: "level.m4a")
        defer { try? FileManager.default.removeItem(at: file) }
        for round in 0..<6 {
            sound = Loudness.levelled(raw, to: Self.loudnessTarget, ceiling: ceiling)
            try? FileManager.default.removeItem(at: file)
            let writer = try AVAssetWriter(outputURL: file, fileType: .m4a)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
            writer.add(input)
            guard writer.startWriting() else { throw StudioError("The sound can't be encoded.") }
            writer.startSession(atSourceTime: .zero)
            var fed = 0
            while fed < sound.count {
                guard writer.status == .writing else { throw StudioError("The sound can't be encoded.") }
                if input.isReadyForMoreMediaData { fed = try Self.append(sound, from: fed, to: input) } else { try await Task.sleep(for: .milliseconds(2)) }
            }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw StudioError("The sound can't be encoded.") }
            let peak = try await Loudness.truePeak(Self.encodedSound(file))
            progress("sound", Double(round + 1) / 6)
            if peak <= Self.peakLimit - 0.05 { return sound }
            ceiling -= peak - Self.peakLimit + 0.1
        }
        return sound
    }

    private static func encodedSound(_ url: URL) async throws -> Sound {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw StudioError("The sound can't be read.") }
        let seconds = try await asset.load(.duration).seconds
        return try MediaFiles.sound(.init(asset: asset, video: track, audio: track, seconds: seconds, size: .zero, transform: .identity))
    }

    static func append(_ sound: Sound, from: Int, to input: AVAssetWriterInput) throws -> Int {
        let problem = StudioError("The sound can't be encoded.")
        let n = min(4_800, sound.count - from), bytes = n * 8
        var samples = [Float](repeating: 0, count: n * 2)
        for i in 0..<n { samples[i * 2] = sound.left[from + i]; samples[i * 2 + 1] = sound.right[from + i] }
        var format = AudioStreamBasicDescription(mSampleRate: Double(Sound.rate), mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
                                                 mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?, block: CMBlockBuffer?, buffer: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &description)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let description, let block, CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: n,
                                                                   presentationTimeStamp: CMTime(value: CMTimeValue(from), timescale: CMTimeScale(Sound.rate)),
                                                                   packetDescriptions: nil, sampleBufferOut: &buffer) == noErr,
              let buffer, input.append(buffer) else { throw problem }
        return from + n
    }

    // MARK: Picture

    private struct EncoderProblem: Error {}

    /// Asked with a real session: a Mac in a virtual machine lists encoders it can't use.
    static func hasHardwareEncoder() -> Bool {
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: nil, width: 1080, height: 1920, codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary,
                                                imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &session)
        if let session { VTCompressionSessionInvalidate(session) }
        return status == noErr
    }

    private func write(parts: [Part], layers: [Timed], end: CIImage?, clipFrames: Int, total: Int, sound: Sound, hardware: Bool) async throws {
        let partial = folder.url.appending(path: ".partial-\(StudioFolder.videoName)")
        try? FileManager.default.removeItem(at: partial)
        let writer = try AVAssetWriter(outputURL: partial, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let color = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                     AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let encoder: [CFString: Bool] = hardware ? [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
                                                 : [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: false]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Overlay.width, AVVideoHeightKey: Overlay.height,
            AVVideoColorPropertiesKey: color, AVVideoEncoderSpecificationKey: encoder,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                              AVVideoMaxKeyFrameIntervalKey: 60, AVVideoExpectedSourceFrameRateKey: Self.rate]])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Overlay.width, kCVPixelBufferHeightKey as String: Overlay.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](), kCVPixelBufferMetalCompatibilityKey as String: true])
        guard writer.canAdd(video), writer.canAdd(audio) else { throw EncoderProblem() }
        writer.add(video); writer.add(audio)
        guard writer.startWriting() else { throw EncoderProblem() }
        writer.startSession(atSourceTime: .zero)
        var finished = false
        defer { if !finished { writer.cancelWriting(); try? FileManager.default.removeItem(at: partial) } }

        // No colour management: the clip's own values go through unchanged, as the websites that show it expect.
        let painter = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false, .name: "studio"])
        let plain = try Overlay.plainBackground()
        var fed = 0, partIndex = -1, pictures: ClipPictures?, film: (from: Int, pictures: ClipPictures)?
        /// Gives the writer all the sound it will take, and tells it at once when that was the last of it: while it still
        /// expects sound it takes no more pictures, and both would wait for each other for ever.
        func feedSound() throws {
            guard fed < sound.count else { return }
            while fed < sound.count, audio.isReadyForMoreMediaData { fed = try Self.append(sound, from: fed, to: audio) }
            if fed == sound.count { audio.markAsFinished() }
        }
        for frame in 0..<total {
            try feedSound()
            while !video.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw EncoderProblem() }
                try feedSound()
                try await Task.sleep(for: .milliseconds(1))
            }
            while frame < clipFrames, partIndex < 0 || frame >= parts[partIndex].firstFrame + parts[partIndex].frames {
                partIndex += 1
                let p = parts[partIndex]
                let to = p.from + Double(p.frames) / Double(Self.rate)
                pictures = try p.even.map { try ClipPictures(recording: p.clip, from: p.from, to: to, width: Int($0.size.width), height: Int($0.size.height)) } ?? ClipPictures(p.clip, from: p.from, to: to)
            }
            if frame < clipFrames, let r = parts[partIndex].recording, frame >= parts[partIndex].largeFrom ?? .max {
                if film?.from != r.playFrom {
                    film = (r.playFrom, try ClipPictures(recording: r.clip, from: r.start, to: r.start + Double(clipFrames - r.playFrom) / Double(Self.rate), width: r.width, height: r.height))
                }
            } else { film = nil }
            try autoreleasepool {
                let image: CIImage
                if frame >= clipFrames, let end {
                    image = end
                } else {
                    let p = parts[partIndex]
                    image = try composed(p, pictures: pictures, film: film?.pictures, frame: frame, plain: plain, layers: layers)
                }
                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw EncoderProblem() }
                CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                painter.render(image, to: buffer, bounds: CGRect(x: 0, y: 0, width: Overlay.width, height: Overlay.height), colorSpace: nil)
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(Self.rate))) else { throw EncoderProblem() }
            }
            if frame % 15 == 0 { progress("video", Double(frame) / Double(total)) }
        }
        pictures = nil; film = nil
        video.markAsFinished()
        while fed < sound.count {
            guard writer.status == .writing else { throw EncoderProblem() }
            try feedSound()
            if fed < sound.count { try await Task.sleep(for: .milliseconds(1)) }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(total), timescale: CMTimeScale(Self.rate)))
        await writer.finishWriting()
        guard writer.status == .completed else { throw EncoderProblem() }
        finished = true
        try folder.swapIn(partial, as: folder.video)
    }

    private func composed(_ part: Part, pictures: ClipPictures?, film: ClipPictures?, frame: Int, plain: CIImage, layers: [Timed]) throws -> CIImage {
        let inClip = Double(frame - part.firstFrame) / Double(Self.rate)
        var image: CIImage
        if let from = part.largeFrom, frame >= from, let r = part.recording {
            guard let picture = film?.picture(at: r.start + Double(frame - r.playFrom) / Double(Self.rate)), film?.failed == false else { throw StudioError("The recording of the app can't be read to the end.") }
            let place = r.mask.extent.origin
            image = CIImage(cvPixelBuffer: picture).transformed(by: CGAffineTransform(translationX: place.x, y: place.y))
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: r.mask]).composited(over: plain)
        } else if let from = part.largeFrom, frame >= from, let large = part.large {
            image = large.composited(over: plain)
        } else {
            guard let picture = pictures?.picture(at: part.from + inClip), pictures?.failed == false else { throw StudioError("The picture of a clip can't be read to the end.") }
            image = filled(CIImage(cvPixelBuffer: picture), part.even ?? part.clip)
            if let small = part.small, inClip >= 0.3 {
                let seen = min(1, (inClip - 0.3) / 0.25)
                let card = seen >= 1 ? small : small.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: seen, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: seen, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: seen, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: seen)])
                image = card.composited(over: image)
            }
        }
        for layer in layers where layer.from <= frame && frame < layer.to { image = layer.image.composited(over: image) }
        return image
    }

    /// Upright, and large enough to fill the whole vertical video; what sticks out is cut off evenly.
    private func filled(_ image: CIImage, _ clip: MediaFiles.Clip) -> CIImage {
        var image = image
        if !clip.transform.isIdentity {
            // The track's turn counts from the top left, Core Image from the bottom left.
            let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: image.extent.height)
            let back = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: clip.size.height)
            image = image.transformed(by: flip.concatenating(clip.transform).concatenating(back))
        }
        let w = CGFloat(Overlay.width), h = CGFloat(Overlay.height)
        let scale = max(w / image.extent.width, h / image.extent.height)
        if abs(scale - 1) > 0.0001 {
            image = image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        }
        let x = (clip.size.width * scale - w) / 2, y = (clip.size.height * scale - h) / 2
        return image.transformed(by: CGAffineTransform(translationX: -x.rounded(), y: -y.rounded())).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    static func peakMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? Double(info.ledger_phys_footprint_peak) / 1_048_576 : 0
    }
}
