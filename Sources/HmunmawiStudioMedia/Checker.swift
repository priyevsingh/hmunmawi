import AVFoundation
import CoreGraphics
import Foundation
import HmunmawiStudio
import ImageIO
import UniformTypeIdentifiers

/// Opens every file that came from a website and makes safe copies of it. Runs only inside the helper program.
public struct Checker: Sendable {
    /// Longest side of a safe picture: enough for the presenter picture on a website and the screen.
    static let pictureSide = 2_160, thumbnailSide = 960
    let folder: StudioFolder
    public init(folder: StudioFolder) { self.folder = folder }

    public func run(progress: @Sendable (Double) -> Void) async throws {
        guard let ask = try? JSONDecoder().decode(StudioIntake.self, from: Data(contentsOf: folder.file(StudioIntake.askName, maxBytes: 1_000_000))),
              (1...40).contains(ask.items.count) else { throw StudioError("The files can't be checked.") }
        var answers: [StudioIntake.Answer] = []
        for (n, item) in ask.items.enumerated() {
            progress(Double(n) / Double(ask.items.count))
            do { answers.append(try await check(item)) } catch {
                answers.append(.init(file: item.file, problem: (error as? StudioError)?.message ?? "“\(item.file)” can't be opened."))
            }
        }
        let partial = folder.url.appending(path: ".partial-\(StudioIntake.answerName)")
        try JSONEncoder().encode(answers).write(to: partial)
        try folder.swapIn(partial, as: folder.url.appending(path: StudioIntake.answerName))
    }

    private func check(_ item: StudioIntake.Item) async throws -> StudioIntake.Answer {
        guard !item.name.isEmpty, item.name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { throw StudioError("The files can't be checked.") }
        let source = try folder.file(item.file, maxBytes: item.kind == .picture ? MediaFiles.maxPictureBytes : MediaFiles.maxClipBytes)
        if item.kind != .clip, let image = try? MediaFiles.picture(source) {
            return .init(file: item.file, kind: .picture, picture: try save(image, name: item.name, side: Self.pictureSide), upright: image.height > image.width)
        }
        guard item.kind != .picture else { _ = try MediaFiles.picture(source); throw StudioError("“\(item.file)” isn't a normal picture (PNG, JPEG or HEIC).") }
        let clip = try await MediaFiles.clip(source)
        let image = try await Self.still(clip.asset, at: clip.seconds / 2, side: Self.thumbnailSide)
        let sound = try MediaFiles.sound(clip)
        var likeness: [Double]?
        if let lines = item.lines, !lines.isEmpty, lines.count <= 20, let language = item.language {
            let spoken = folder.temporary.appending(path: "check.wav")
            defer { try? FileManager.default.removeItem(at: spoken) }
            if (try? SpeechWords.write(sound, to: spoken)) != nil, let heard = await SpeechWords.heard(in: spoken, language: language) {
                let said = heard.map(\.text).joined(separator: " ")
                likeness = lines.map { Captions.likeness($0, said, language: language) }
            }
        }
        return .init(file: item.file, kind: .clip, picture: try save(image, name: item.name, side: Self.thumbnailSide), seconds: clip.seconds,
                     hasSound: sound.left.contains { abs($0) > 0.001 } || sound.right.contains { abs($0) > 0.001 }, upright: clip.size.height > clip.size.width, likeness: likeness)
    }

    static func still(_ asset: AVAsset, at seconds: Double, side: Int) async throws -> CGImage {
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: side, height: side)
        do { return try await maker.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image } catch { throw StudioError("The picture of a clip can't be read.") }
    }

    private func save(_ image: CGImage, name: String, side: Int) throws -> String {
        let file = name + ".jpg"
        try Self.save(image, as: file, side: side, in: folder)
        return file
    }

    /// Drawn anew and written as a plain JPEG: nothing of the original file itself is kept.
    static func save(_ image: CGImage, as file: String, side: Int, in folder: StudioFolder) throws {
        let problem = StudioError("The picture can't be saved.")
        let scale = min(1, Double(side) / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: Overlay.space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw problem }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let partial = folder.url.appending(path: ".partial-\(file)")
        guard let made = c.makeImage(),
              let out = CGImageDestinationCreateWithURL(partial as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw problem }
        CGImageDestinationAddImage(out, made, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw problem }
        try folder.swapIn(partial, as: folder.url.appending(path: file))
    }
}
