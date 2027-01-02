import Foundation

/// Starts the helper program for one Short, inside its sandbox, and stops it when it stops moving.
public actor FinishingHelper {
    public struct Step: Codable, Sendable, Equatable {
        public var step: String
        public var done: Double
        public var message: String?
        public init(step: String, done: Double, message: String? = nil) { self.step = step; self.done = done; self.message = message }
    }

    static let sandboxExec = "/usr/bin/sandbox-exec"
    /// One Short at a time on this Mac: a second start is refused until the first program is really gone.
    public static let shared = FinishingHelper()

    private var process: Process?
    private var stopped = false
    private var lastStep: SuspendingClock.Instant = .now
    private var problem: String?

    public init() {}

    /// What the helper may touch. Reading: the system, its own program and this Short's folder. Writing: this Short's
    /// folder. No network, no other program, no Keychain, no permission question, no microphone, camera or screen, no clipboard, no opening of files in
    /// other apps. Files it may not read are refused by default, so a new folder on the Mac is closed without a change here.
    public static func sandboxProfile(executable: URL, folder: URL) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let program = q(StudioFolder.real(executable).path), job = q(StudioFolder.real(folder).path)
        return """
        (version 1)
        (allow default)
        (deny network*)
        (deny process-fork)
        (deny process-exec (require-not (literal \(program))))
        (deny signal (target others))
        (deny file-read*)
        (allow file-read-metadata)
        (allow file-read* (literal "/") (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share") (subpath "/Library/Apple")
                          (subpath "/Library/Fonts") (subpath "/Library/Video") (subpath "/Library/Audio") (subpath "/Library/CoreMediaIO")
                          (subpath "/private/etc") (subpath "/private/var/db/timezone") (subpath "/private/var/db/dyld")
                          (subpath "/private/var/db/mds") (subpath "/private/var/MobileAsset") (subpath "/dev"))
        (deny file-read* (subpath "/System/Volumes/Data"))
        (allow file-read* (subpath "/System/Volumes/Data/System") (literal \(program)) (subpath \(job)))
        (deny file-write*)
        (allow file-write* (subpath \(job)) (literal "/dev/null"))
        (deny appleevent-send)
        (deny lsopen)
        (deny job-creation)
        (deny device-microphone)
        (deny device-camera)
        (deny mach-lookup (global-name "com.apple.nsurlsessiond") (global-name "com.apple.nsurlsessiond.NSURLSessionProxyService")
                          (global-name "com.apple.pasteboard.1") (global-name "com.apple.SecurityServer")
                          (global-name "com.apple.securityd.xpc") (global-name "com.apple.coreservices.launchservicesd")
                          (global-name "com.apple.tccd") (global-name "com.apple.tccd.system")
                          (global-name "com.apple.metadata.mds")
                          (global-name "com.apple.audio.audiohald") (global-name "com.apple.audio.coreaudiod")
                          (global-name "com.apple.replayd") (global-name "com.apple.windowserver.active"))
        """
    }

    /// Finishes the Short in `folder`. `quiet` is how long the helper may go without progress; a sleeping Mac doesn't count.
    public func finish(folder url: URL, helper: URL, quiet: Duration = .seconds(180),
                       onStep: @escaping @Sendable (Step) -> Void = { _ in }) async throws -> StudioResult {
        let folder = StudioFolder(url)
        try? FileManager.default.removeItem(at: folder.result)
        try await run("finish", folder: folder, helper: helper, quiet: quiet, onStep: onStep)
        guard let data = try? Data(contentsOf: folder.file(StudioFolder.resultName, maxBytes: 5_000_000)), let result = try? JSONDecoder().decode(StudioResult.self, from: data) else {
            throw StudioError("Finishing the video stopped unexpectedly.")
        }
        return result
    }

    /// Opens files that came from a website and makes safe copies, all inside the sandbox. One answer per item.
    public func check(_ intake: StudioIntake, folder url: URL, helper: URL, quiet: Duration = .seconds(180)) async throws -> [StudioIntake.Answer] {
        let folder = StudioFolder(url), fm = FileManager.default
        let ask = folder.url.appending(path: StudioIntake.askName), answer = folder.url.appending(path: StudioIntake.answerName)
        defer { try? fm.removeItem(at: ask); try? fm.removeItem(at: answer) }
        try? fm.removeItem(at: answer)
        try JSONEncoder().encode(intake).write(to: ask, options: .atomic)
        try await run("check", folder: folder, helper: helper, quiet: quiet, onStep: { _ in })
        guard let data = try? Data(contentsOf: folder.file(StudioIntake.answerName, maxBytes: 1_000_000)),
              let answers = try? JSONDecoder().decode([StudioIntake.Answer].self, from: data),
              answers.map(\.file) == intake.items.map(\.file) else { throw StudioError("Checking the files stopped unexpectedly.") }
        return answers
    }

    private func run(_ job: String, folder: StudioFolder, helper: URL, quiet: Duration, onStep: @escaping @Sendable (Step) -> Void) async throws {
        guard process == nil else { throw StudioError("Another Short is being finished.") }
        guard FileManager.default.isExecutableFile(atPath: Self.sandboxExec), FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw StudioError("The finishing helper can't be started on this Mac.")
        }
        let fm = FileManager.default
        try? fm.removeItem(at: folder.work)
        for d in [folder.home, folder.temporary] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: folder.work); folder.removeLeftovers() }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.sandboxExec)
        p.arguments = ["-p", Self.sandboxProfile(executable: helper, folder: folder.url), StudioFolder.real(helper).path, job, folder.url.path]
        p.currentDirectoryURL = folder.url
        // A clean environment: no variable of the user's (which may hold keys) reaches the helper, and everything it
        // or the system's frameworks want to keep goes into this Short's work folder.
        p.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": folder.home.path, "CFFIXED_USER_HOME": folder.home.path,
                         "TMPDIR": folder.temporary.path + "/"]
        p.qualityOfService = .utility
        // The helper ends by itself when this pipe closes: also when the app crashes.
        let life = Pipe(), output = Pipe()
        p.standardInput = life
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        stopped = false; problem = nil; lastStep = .now
        let (gone, tell) = AsyncStream<Int32>.makeStream()
        p.terminationHandler = { tell.yield($0.terminationStatus); tell.finish() }
        process = p
        defer { process = nil }
        try p.run()
        try? life.fileHandleForReading.close()

        // Newest 1000 only: whatever a broken file makes the helper print, the app's memory stays small.
        let (steps, feed) = AsyncStream<Step>.makeStream(bufferingPolicy: .bufferingNewest(1_000))
        let lines = StepLines()
        output.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; feed.finish() } else { for s in lines.add(data) { feed.yield(s) } }
        }
        let reading = Task {
            for await step in steps { self.moved(step); onStep(step) }
        }
        let watch = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: min(quiet / 4, Duration.seconds(5)), clock: .suspending)
                self.stopIfStuck(quiet)
            }
        }
        // Waits for the program to be really gone, also when the caller has given up.
        let ending = Task { () -> Int32 in
            for await s in gone { return s }
            return -1
        }
        let status = await withTaskCancellationHandler { await ending.value } onCancel: { Task { await self.stop() } }
        watch.cancel()
        await reading.value
        try? life.fileHandleForWriting.close()

        if let problem { throw StudioError(problem) }
        if stopped { throw CancellationError() }
        guard status == 0 else { throw StudioError("Finishing the video stopped unexpectedly.") }
    }

    /// Ends the helper at once; the Short keeps its clips and can be finished again.
    public func stop() {
        guard let process, process.isRunning else { return }
        stopped = true
        kill(process.processIdentifier, SIGKILL)
    }

    private func moved(_ step: Step) {
        lastStep = .now
        if step.step == "problem" { problem = step.message ?? "Finishing the video stopped unexpectedly." }
    }

    private func stopIfStuck(_ quiet: Duration) {
        guard lastStep.duration(to: .now) > quiet, let process, process.isRunning else { return }
        problem = "Finishing the video took too long without progress, so it was stopped."
        kill(process.processIdentifier, SIGKILL)
    }
}

/// Cuts the helper's output into lines. Called from one queue only, the pipe's.
private final class StepLines: @unchecked Sendable {
    private var rest = Data()

    func add(_ data: Data) -> [FinishingHelper.Step] {
        rest.append(data)
        var steps: [FinishingHelper.Step] = []
        while let end = rest.firstIndex(of: 10) {
            if let step = try? JSONDecoder().decode(FinishingHelper.Step.self, from: Data(rest[rest.startIndex..<end])) { steps.append(step) }
            rest = Data(rest[rest.index(after: end)...])
        }
        if rest.count > 100_000 { rest = Data() }
        return steps
    }
}
