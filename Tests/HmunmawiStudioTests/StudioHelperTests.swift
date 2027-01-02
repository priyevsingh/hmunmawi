import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import HmunmawiStudio
@testable import HmunmawiStudioMedia

@Suite struct StudioFolderTests {
    @Test func onlyFilesInsideTheFolderAreOpened() throws {
        let url = try SyntheticMedia.folder(), other = try SyntheticMedia.folder()
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: other) }
        try Data("x".utf8).write(to: url.appending(path: "in.txt"))
        try Data("x".utf8).write(to: other.appending(path: "out.txt"))
        try FileManager.default.createSymbolicLink(at: url.appending(path: "link.txt"), withDestinationURL: other.appending(path: "out.txt"))
        let folder = StudioFolder(url)
        #expect(try folder.file("in.txt", maxBytes: 10).lastPathComponent == "in.txt")
        for bad in ["", "../\(other.lastPathComponent)/out.txt", other.path + "/out.txt", "link.txt", "missing", "."] {
            #expect(throws: StudioError.self) { try folder.file(bad, maxBytes: 10) }
        }
        #expect(throws: StudioError.self) { try folder.file("in.txt", maxBytes: 0) }
    }

    @Test func freeSpaceOnDisksThatAnswerZero() {
        #expect(StudioFolder.freeBytes(important: 0, plain: 5) == 5)
        #expect(StudioFolder.freeBytes(important: nil, plain: 5) == 5)
        #expect(StudioFolder.freeBytes(important: 9, plain: 5) == 9)
        #expect(StudioFolder(FileManager.default.temporaryDirectory).freeBytes() > 0)
    }

    @Test func disguisedFilesAreRefused() async throws {
        let url = try SyntheticMedia.folder()
        defer { try? FileManager.default.removeItem(at: url) }
        let web = url.appending(path: "clip.mp4"), list = url.appending(path: "list.mp4"), cut = url.appending(path: "cut.mp4"), svg = url.appending(path: "icon.png")
        try Data("<html>not a video at all</html>".utf8).write(to: web)
        try Data("#EXTM3U\nhttp://example.com/a.ts\n".utf8).write(to: list)
        try Data([0, 0, 0, 24] + Array("ftypisom".utf8) + [UInt8](repeating: 7, count: 5_000)).write(to: cut)
        try Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8).write(to: svg)
        for bad in [web, list, cut] { await #expect(throws: StudioError.self) { _ = try await MediaFiles.clip(bad) } }
        #expect(throws: StudioError.self) { try MediaFiles.picture(svg) }
    }
}

/// The real helper program, started the way the app will start it.
@Suite(.serialized) struct StudioHelperTests {
    private static let helper = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: ".build/debug/hmunmawi-studio-helper")

    private func short(encoder: StudioProject.Encoder? = nil) async throws -> URL {
        let url = try SyntheticMedia.folder()
        try await SyntheticMedia.clip(url.appending(path: "a.mp4"), frames: 48, tone: SyntheticMedia.sine(440, seconds: 2, amplitude: 0.05))
        // Wider than tall and without sound: cut to fill the vertical video.
        try await SyntheticMedia.clip(url.appending(path: "b.mp4"), frames: 24, width: 640, height: 360, tone: nil)
        try SyntheticMedia.picture(url.appending(path: "screen.png"), width: 400, height: 300, red: 1, green: 0, blue: 0)
        try SyntheticMedia.picture(url.appending(path: "icon.png"), width: 128, height: 128, red: 0, green: 0, blue: 1)
        let project = StudioProject(clips: [
            .init(file: "a.mp4", line: "One two three four.", label: "First"),
            .init(file: "b.mp4", line: "Look at what you get in this.", screen: .init(image: "screen.png", crop: [0, 0, 400, 200], x: 40, y: 100, width: 400, fullFromWord: "this", fullLabel: "Large")),
        ], end: .init(icon: "icon.png", name: "Example", line: "A line", note: "A note", seconds: 1), language: "en-US", encoder: encoder)
        try JSONEncoder().encode(project).write(to: url.appending(path: StudioFolder.projectName))
        return url
    }

    private func color(_ video: URL, at seconds: Double, x: Int, y: Int) async throws -> [UInt8] {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        maker.requestedTimeToleranceBefore = .zero; maker.requestedTimeToleranceAfter = .zero
        let image = try await maker.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.itur_709)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: 3))
    }

    @Test(arguments: [nil, StudioProject.Encoder.software]) func finishesAShortInsideItsSandbox(encoder: StudioProject.Encoder?) async throws {
        let url = try await short(encoder: encoder)
        defer { try? FileManager.default.removeItem(at: url) }
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
        let result = try await FinishingHelper().finish(folder: url, helper: Self.helper)

        #expect(abs(result.seconds - 4) < 0.05)
        #expect(result.cuts == [0, 2, 3])
        #expect(result.captions.allSatisfy { $0.start < $0.end && $0.end <= 3 })
        #expect(result.wordChecks.allSatisfy { $0.state != .matches })   // a tone isn't speech
        #expect(abs(try #require(result.loudness) + 14.5) < 0.5)
        #expect(try #require(result.truePeak) <= -1.5)
        if encoder == .software { #expect(!result.hardwareEncoder) }

        let video = url.appending(path: StudioFolder.videoName)
        let track = try #require(try await AVURLAsset(url: video).loadTracks(withMediaType: .video).first)
        let (size, rate) = try await track.load(.naturalSize, .nominalFrameRate)
        #expect(size == CGSize(width: 1_080, height: 1_920) && abs(rate - 30) < 0.01)

        // Red app screen: small in its corner first, then large in the middle; blue icon on the end card.
        let small = try await color(video, at: 2.6, x: 240, y: 200), outside = try await color(video, at: 2.6, x: 800, y: 200)
        let large = try await color(video, at: 2.95, x: 540, y: 700), icon = try await color(video, at: 3.5, x: 540, y: 500)
        #expect(small[0] > 200 && small[1] < 60)
        #expect(abs(Int(outside[0]) - Int(outside[1])) < 12)
        #expect(large[0] > 200 && large[1] < 60)
        #expect(icon[2] > 200 && icon[0] < 60)

        // Nothing is left behind: no work folder, no half-written file.
        let after = Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
        #expect(after.subtracting(before) == [StudioFolder.videoName, StudioFolder.resultName, StudioFolder.coverName])
    }

    @Test func aClipStoredOnItsSideIsShownUpright() async throws {
        let url = try SyntheticMedia.folder()
        defer { try? FileManager.default.removeItem(at: url) }
        try await SyntheticMedia.clip(url.appending(path: "a.mp4"), frames: 24, width: 640, height: 360, turned: true, tone: nil)
        try JSONEncoder().encode(StudioProject(clips: [.init(file: "a.mp4", line: "")], end: nil, language: "en-US"))
            .write(to: url.appending(path: StudioFolder.projectName))
        let result = try await FinishingHelper().finish(folder: url, helper: Self.helper)
        #expect(result.loudness == nil && result.truePeak == nil && result.captions.isEmpty)
        let video = url.appending(path: StudioFolder.videoName)
        let (top, bottom) = (try await color(video, at: 0.5, x: 540, y: 200), try await color(video, at: 0.5, x: 540, y: 1_700))
        #expect(top[1] > 220 && bottom[1] < 120)
    }

    /// Brightness of the recording rises with its time, so what is on screen says which second of it plays.
    @Test(arguments: [false, true]) func aRecordingPlaysOnThroughTheNextClip(turned: Bool) async throws {
        let url = try SyntheticMedia.folder()
        defer { try? FileManager.default.removeItem(at: url) }
        for n in ["a.mp4", "b.mp4", "c.mp4"] { try await SyntheticMedia.clip(url.appending(path: n), frames: 48, tone: SyntheticMedia.sine(440, seconds: 2, amplitude: 0.05)) }
        // Three seconds only: its last picture stays until the clips are over. Turned: as an iPhone stores it.
        try await SyntheticMedia.clip(url.appending(path: "app.mov"), frames: 72, width: turned ? 640 : 294, height: turned ? 294 : 640, turned: turned, tone: SyntheticMedia.sine(900, seconds: 3, amplitude: 0.9))
        func film(_ on: Bool?) -> StudioProject.Screen { .init(image: "unused.jpg", x: 690, y: 130, width: 330, video: "app.mov", start: 0.5, goesOn: on) }
        try JSONEncoder().encode(StudioProject(clips: [.init(file: "a.mp4", line: ""), .init(file: "b.mp4", line: "", screen: film(nil)), .init(file: "c.mp4", line: "", screen: film(true))], end: nil, language: "en-US"))
            .write(to: url.appending(path: StudioFolder.projectName))
        let result = try await FinishingHelper().finish(folder: url, helper: Self.helper)
        let loud = try #require(result.loudness)
        #expect(abs(result.seconds - 6) < 0.05 && abs(loud + 14.5) < 0.5)
        #expect(result.peakMemoryMB < 900)
        let video = url.appending(path: StudioFolder.videoName)
        func grey(_ t: Double, x: Int = 540, y: Int = 1_200) async throws -> Int { Int(try await color(video, at: t, x: x, y: y)[1]) }
        // Beside the recording is the plain background, and nothing of the presenter.
        let side = try await grey(2.5, x: 60), sideUp = try await grey(2.5, x: 60, y: 300)
        #expect(side < 30 && sideUp < 30)
        let early = try await grey(2.2), later = try await grey(3.8), next = try await grey(4.2), held = try await grey(5.5), last = try await grey(5.9)
        #expect(early + 40 < later && later < next && next <= held && abs(held - last) < 4)
        if turned { let top = try await grey(2.2, y: 200); #expect(top > 220) }
    }

    /// An own video stays whole, also one stored on its side; only with the end card it may get too long.
    @Test(arguments: [false, true]) func anOwnVideoStaysWhole(turned: Bool) async throws {
        let url = try SyntheticMedia.folder()
        defer { try? FileManager.default.removeItem(at: url) }
        try await SyntheticMedia.clip(url.appending(path: "me.mp4"), frames: 72, width: turned ? 640 : 360, height: turned ? 360 : 640, turned: turned, tone: SyntheticMedia.sine(440, seconds: 3, amplitude: 0.05))
        try SyntheticMedia.picture(url.appending(path: "icon.png"), width: 128, height: 128, red: 0, green: 0, blue: 1)
        let project = StudioProject(clips: [.init(file: "me.mp4", line: "", own: true)], end: .init(icon: "icon.png", name: "Example", line: "A line", note: "A note", seconds: 1), language: "en-US", encoder: nil)
        try JSONEncoder().encode(project).write(to: url.appending(path: StudioFolder.projectName))
        let result = try await FinishingHelper().finish(folder: url, helper: Self.helper)
        #expect(abs(result.seconds - 4) < 0.15 && result.captions.isEmpty)
        #expect(result.loudness.map { abs($0 + 14.5) < 1 } ?? false)
    }

    @Test func problemsAreSaidInPlainWords() async throws {
        let url = try await short()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("<html></html>".utf8).write(to: url.appending(path: "b.mp4"))
        await #expect(throws: StudioError("“b.mp4” isn't a normal video (MP4 or MOV).")) {
            try await FinishingHelper().finish(folder: url, helper: Self.helper)
        }
        #expect(!FileManager.default.fileExists(atPath: url.appending(path: StudioFolder.videoName).path))
    }

    @Test func filesFromAWebsiteAreCheckedAndCopied() async throws {
        let url = try await short()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("<html></html>".utf8).write(to: url.appending(path: "bad.mp4"))
        let answers = try await FinishingHelper().check(StudioIntake(items: [
            .init(file: "a.mp4", kind: .clip, name: "clip-1"), .init(file: "b.mp4", kind: nil, name: "clip-2"),
            .init(file: "screen.png", kind: nil, name: "picture"), .init(file: "bad.mp4", kind: nil, name: "clip-3"),
            .init(file: "a.mp4", kind: .picture, name: "x")]), folder: url, helper: Self.helper)
        #expect(answers.map(\.kind) == [.clip, .clip, .picture, nil, nil])
        #expect(answers[0].hasSound == true && answers[0].upright == true && abs((answers[0].seconds ?? 0) - 2) < 0.1)
        #expect(answers[1].hasSound == false && answers[1].upright == false)
        #expect(answers[3].problem?.contains("isn't a normal video") == true && answers[4].problem?.contains("isn't a normal picture") == true)
        for name in ["clip-1.jpg", "clip-2.jpg", "picture.jpg"] { _ = try MediaFiles.picture(url.appending(path: name)) }
        #expect(!FileManager.default.fileExists(atPath: url.appending(path: "x.jpg").path) && !FileManager.default.fileExists(atPath: url.appending(path: "check.json").path))
    }

    @Test func aStuckHelperIsStoppedAndANewOneCanStart() async throws {
        let url = try await short()
        defer { try? FileManager.default.removeItem(at: url) }
        let runner = FinishingHelper()
        await #expect(throws: StudioError.self) { try await runner.finish(folder: url, helper: Self.helper, quiet: .milliseconds(1)) }
        #expect(try await runner.finish(folder: url, helper: Self.helper).seconds > 3)
    }

    @Test func stopAndOneAtATime() async throws {
        let url = try await short()
        defer { try? FileManager.default.removeItem(at: url) }
        let runner = FinishingHelper()
        let (started, tell) = AsyncStream<Void>.makeStream()
        let helper = Self.helper
        let first = Task {
            defer { tell.finish() }
            return try await runner.finish(folder: url, helper: helper) { _ in tell.yield() }
        }
        for await _ in started { break }
        await #expect(throws: StudioError("Another Short is being finished.")) { try await runner.finish(folder: url, helper: helper) }
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(!FileManager.default.fileExists(atPath: url.appending(path: StudioFolder.resultName).path))
    }

    /// The same sandbox around small system tools: what the helper can't do, whatever a broken file makes it try.
    @Test func theSandboxKeepsEverythingElseShut() throws {
        let job = try SyntheticMedia.folder(), other = try SyntheticMedia.folder()
        defer { try? FileManager.default.removeItem(at: job); try? FileManager.default.removeItem(at: other) }
        try Data("mine".utf8).write(to: job.appending(path: "a.txt"))
        try Data("private".utf8).write(to: other.appending(path: "b.txt"))
        func run(_ tool: String, _ arguments: [String], starting: String? = nil) throws -> (status: Int32, text: String) {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: FinishingHelper.sandboxExec)
            p.arguments = ["-p", FinishingHelper.sandboxProfile(executable: URL(fileURLWithPath: tool), folder: job), starting ?? tool] + arguments
            p.standardOutput = pipe; p.standardError = pipe
            try p.run()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return (p.terminationStatus, text)
        }
        #expect(try run("/bin/cat", [job.path + "/a.txt"]).text == "mine")
        for path in [other.path + "/b.txt", "/Library/Preferences/com.apple.loginwindow.plist"] {
            let r = try run("/bin/cat", [path])
            #expect(r.status != 0 && r.text.contains("not permitted"))
        }
        #expect(try run("/bin/ls", [NSHomeDirectory()]).text.contains("not permitted"))
        #expect(try run("/usr/bin/touch", [job.path + "/new.txt"]).status == 0)
        #expect(try run("/usr/bin/touch", [other.path + "/new.txt"]).status != 0)
        #expect(!FileManager.default.fileExists(atPath: other.path + "/new.txt"))
        #expect(try run("/usr/bin/nc", ["-z", "-w", "2", "127.0.0.1", "9"]).status != 0)
        #expect(try run("/bin/cat", ["hello"], starting: "/bin/echo").text.contains("not permitted"))   // another program
    }
}
