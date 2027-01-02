import Foundation

/// What a Short is made of: read from `project.json` in the Short's folder. Every file name is relative to that folder.
public struct StudioProject: Codable, Sendable {
    public struct Clip: Codable, Sendable {
        /// The raw clip, as it came from the video service.
        public var file: String
        /// What the presenter should say in it. Captions show these words, timed by what was really said.
        public var line: String
        /// A short note above the captions.
        public var label: String?
        public var screen: Screen?
        /// The owner's own video: all of it is used, in normal colours, and without a line the captions show what was heard.
        public var own: Bool?
        /// No captions, also not from what was heard.
        public var silent: Bool?

        public init(file: String, line: String, label: String? = nil, screen: Screen? = nil, own: Bool? = nil, silent: Bool? = nil) {
            self.own = own; self.silent = silent; self.file = file; self.line = line; self.label = label; self.screen = screen
        }
    }

    /// A picture of the app, shown small beside the presenter and, from a spoken word on, large on its own.
    public struct Screen: Codable, Sendable {
        public var image: String
        /// Part of the picture to use (x, y, width, height in its pixels, from the top left). Missing: all of it.
        public var crop: [Int]?
        /// Top left corner and width of the small version, in the 1080x1920 video.
        public var x: Int
        public var y: Int
        public var width: Int
        /// The spoken word at which the picture takes over the whole video. Missing: it stays small.
        public var fullFromWord: String?
        /// The note shown while it is large.
        public var fullLabel: String?
        /// A recording that plays without its sound once it is large; `image` isn't used then. Without a word it is large at once.
        public var video: String?
        /// Second of the recording at which it starts.
        public var start: Double?
        /// Goes on from where the recording was at the end of the clip before.
        public var goesOn: Bool?

        public init(image: String, crop: [Int]? = nil, x: Int, y: Int, width: Int, fullFromWord: String? = nil, fullLabel: String? = nil, video: String? = nil, start: Double? = nil, goesOn: Bool? = nil) {
            self.video = video; self.start = start; self.goesOn = goesOn
            self.image = image; self.crop = crop; self.x = x; self.y = y; self.width = width
            self.fullFromWord = fullFromWord; self.fullLabel = fullLabel
        }
    }

    public struct EndCard: Codable, Sendable {
        public var icon: String
        public var name: String
        public var line: String
        public var note: String
        public var seconds: Double

        public init(icon: String, name: String, line: String, note: String, seconds: Double = 2.4) {
            self.icon = icon; self.name = name; self.line = line; self.note = note; self.seconds = seconds
        }
    }

    public enum Encoder: String, Codable, Sendable { case automatic, software }

    public var clips: [Clip]
    public var end: EndCard?
    /// Language spoken in the clips, for example "en-US".
    public var language: String
    public var encoder: Encoder?

    public init(clips: [Clip], end: EndCard?, language: String, encoder: Encoder? = nil) {
        self.clips = clips; self.end = end; self.language = language; self.encoder = encoder
    }
}

/// What the helper made, saved as `result.json` next to the video.
public struct StudioResult: Codable, Sendable {
    public struct Caption: Codable, Sendable, Equatable {
        public var start: Double
        public var end: Double
        public var text: String
        package init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
    }
    public struct WordCheck: Codable, Sendable {
        /// `notChecked` when this Mac can't recognise the language: never shown as a pass.
        public enum State: String, Codable, Sendable { case matches, differs, notChecked }
        public var state: State
        public var heard: String
        public var likeness: Double
        package init(state: State, heard: String, likeness: Double) { self.state = state; self.heard = heard; self.likeness = likeness }
    }
    public var video: String
    public var seconds: Double
    /// Where each clip starts in the finished video; the last one is the end card's start.
    public var cuts: [Double]
    public var captions: [Caption]
    public var wordChecks: [WordCheck]
    /// Measured on the finished file, not on the sound that went in. Nil for a video without sound.
    public var loudness: Double?
    public var truePeak: Double?
    public var hardwareEncoder: Bool
    public var workSeconds: Double
    public var peakMemoryMB: Double

    package init(video: String, seconds: Double, cuts: [Double], captions: [Caption], wordChecks: [WordCheck], loudness: Double?, truePeak: Double?,
                 hardwareEncoder: Bool, workSeconds: Double, peakMemoryMB: Double) {
        self.video = video; self.seconds = seconds; self.cuts = cuts; self.captions = captions; self.wordChecks = wordChecks
        self.loudness = loudness; self.truePeak = truePeak; self.hardwareEncoder = hardwareEncoder
        self.workSeconds = workSeconds; self.peakMemoryMB = peakMemoryMB
    }
}

/// A reason the owner can read.
public struct StudioError: LocalizedError, Sendable, Equatable {
    public let message: String
    /// Nothing the owner does on the site and no second try changes it.
    public let final: Bool
    public init(_ message: String, final: Bool = false) { self.message = message; self.final = final }
    public var errorDescription: String? { message }
}

/// One Short's folder. Nothing outside it is ever opened, also not through a link inside it.
public struct StudioFolder: Sendable {
    public static let projectName = "project.json"
    public static let videoName = "short.mp4"
    public static let resultName = "result.json"
    public static let coverName = "cover.jpg"
    package static let workName = ".work"

    public let url: URL
    public init(_ url: URL) { self.url = Self.real(url) }

    package var work: URL { url.appending(path: Self.workName) }
    package var home: URL { work.appending(path: "home") }
    package var temporary: URL { work.appending(path: "tmp") }
    public var video: URL { url.appending(path: Self.videoName) }
    public var result: URL { url.appending(path: Self.resultName) }

    /// The path as the kernel sees it (/tmp and /var are links; Foundation's own resolving strips "/private").
    package static func real(_ u: URL) -> URL {
        guard let r = realpath(u.path, nil) else { return u.standardizedFileURL }
        defer { free(r) }
        return URL(fileURLWithPath: String(cString: r))
    }

    /// A file named in the project: must be a normal file inside the folder and below the size limit.
    package func file(_ name: String, maxBytes: Int) throws -> URL {
        let problem = StudioError("“\(name)” isn't a file in this Short's folder.")
        guard !name.isEmpty, !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else { throw problem }
        let full = Self.real(url.appending(path: name))
        guard full.path.hasPrefix(url.path + "/") else { throw problem }
        let values = try? full.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true, let size = values?.fileSize else { throw problem }
        guard size > 0 else { throw StudioError("“\(name)” is empty.") }
        guard size <= maxBytes else { throw StudioError("“\(name)” is too large.") }
        return full
    }

    public func project() throws -> StudioProject {
        let data = try Data(contentsOf: file(Self.projectName, maxBytes: 1_000_000))
        guard let project = try? JSONDecoder().decode(StudioProject.self, from: data) else {
            throw StudioError("This Short's plan can't be read.")
        }
        guard (1...20).contains(project.clips.count) else { throw StudioError("A Short needs 1 to 20 clips.") }
        guard project.clips.allSatisfy({ $0.line.count <= ($0.own == true ? Short.ownWords : 1_000) && ($0.label?.count ?? 0) <= 200 }) else {
            throw StudioError("The text of a clip is too long.")
        }
        if let end = project.end {
            guard end.seconds.isFinite, (0.5...10).contains(end.seconds) else { throw StudioError("The end card must last 0.5 to 10 seconds.") }
            guard [end.name, end.line, end.note].allSatisfy({ $0.count <= 200 }) else { throw StudioError("The end card's text is too long.") }
        }
        return project
    }

    public func save(_ result: StudioResult) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Written beside it and swapped in. Foundation's own atomic write uses a folder the sandbox keeps shut.
        let partial = url.appending(path: ".partial-\(Self.resultName)")
        try encoder.encode(result).write(to: partial)
        try swapIn(partial, as: self.result)
    }

    /// In one step: there is either the old file or the whole new one.
    package func swapIn(_ partial: URL, as final: URL) throws {
        guard rename(partial.path, final.path) == 0 else { throw StudioError("The finished video can't be saved.") }
    }

    /// Free bytes on the folder's disk. Disks that aren't APFS or HFS+ (exFAT) answer 0 to the "important" question,
    /// so the plain number counts there.
    public func freeBytes() -> Int64 {
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return Self.freeBytes(important: v?.volumeAvailableCapacityForImportantUsage, plain: v?.volumeAvailableCapacity)
    }

    package static func freeBytes(important: Int64?, plain: Int?) -> Int64 {
        if let important, important > 0 { return important }
        return Int64(plain ?? 0)
    }

    /// The system's file writer can leave "<name>.sb-…" behind when it is stopped or swaps files in a sandbox.
    package func removeLeftovers() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] where name.contains(".sb-") || name.hasPrefix(".partial-") {
            try? fm.removeItem(at: url.appending(path: name))
        }
    }
}
