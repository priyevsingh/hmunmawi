import CryptoKit
import Foundation

/// Where a Short stands. Every state before `scheduled` can be stopped and continued.
public enum ShortState: String, Codable, Sendable, CaseIterable {
    case idea, picture, clips, finishing, ready, approved, uploading, scheduled, `public`, saved, stopped, problem

    /// On YouTube for good: only YouTube Studio can change or stop it.
    public var isOnYouTube: Bool { self == .scheduled || self == .public }
    /// Nothing is left to do for it.
    public var isOver: Bool { isOnYouTube || self == .saved || self == .stopped }
}

/// One Short, kept as `short.json` in its own folder. The folder is the truth; the database only holds a small row.
public struct Short: Codable, Sendable, Equatable, Identifiable {
    public static let fileName = "short.json"
    public static let clipCount = 4
    /// Most characters of the words said in an own video.
    public static let ownWords = 8_000

    public struct Line: Codable, Sendable, Equatable {
        /// What the presenter says in this clip.
        public var text: String
        /// A short note above the captions.
        public var label: String?
        public init(text: String, label: String? = nil) { self.text = text; self.label = label }
    }
    public struct Clip: Codable, Sendable, Equatable {
        /// The raw file, opened only by the helper.
        public var file: String
        /// The safe picture the helper made of it.
        public var picture: String
        public var seconds: Double
        public var hasSound: Bool
    }
    public struct Screen: Codable, Sendable, Equatable {
        public var picture: String
        /// In which clip it shows, from 0.
        public var clip: Int
        /// From this spoken word on it fills the video. Missing: it stays small.
        public var word: String?
        /// The raw recording of the app, opened only by the helper; `picture` is then its safe still. Missing: a picture.
        public var video: String?
        public var seconds: Double?
        /// Second of the recording at which it starts to play.
        public var start: Double?
        /// The last clip it goes on through, from 0. Missing: only `clip`.
        public var until: Int?
    }
    public struct Problem: Codable, Sendable, Equatable {
        /// What the one main button does.
        public enum Way: String, Codable, Sendable { case finishAgain, redoClip, continueUpload, newTime, lookOnYouTube, openSettings, payAgain }
        public var text: String
        public var way: Way
        public var clip: Int?
    }
    public struct Checks: Codable, Sendable, Equatable {
        public var seconds: Double
        /// One per clip: "matches", "differs" or "notChecked" (never shown as a pass).
        public var words: [StudioResult.WordCheck.State]
        public var heard: [String]
        public var loudness: Double?
    }
    public struct Upload: Codable, Sendable, Equatable {
        /// Written BEFORE the first byte can go out. Without `videoID` it means "may have happened".
        public var started: Date
        public var approval: Approval
        public var sent: Int64 = 0
        public var videoID: String?
        /// YouTube's answer to the upload named the AI mark. It isn't given again later.
        public var aiMarkConfirmed: Bool?
        public var coverDone: Bool?
        /// Sending stopped and YouTube couldn't be asked how far it got.
        public var unknown: Bool?
    }

    public var id: String
    public var revision = 0
    public var created: Date
    public var updated: Date
    public var state: ShortState = .idea
    /// Where "Continue" goes after a stop or a problem.
    public var resume: ShortState?
    public var problem: Problem?

    public var app: String
    public var topic: String
    public var look: String
    public var language: String
    public var lines: [Line] = []
    /// The owner's own video prompt for the website, sent as written. Nil uses the website's standard text.
    public var ownPrompt: String?
    public var warnings: [String] = []
    /// Which kind of script it is (`ShortKind`), as text. Missing in files of earlier versions and with typed words.
    public var kind: String?
    /// First lines the AI offered, the one it chose itself first. Only to choose from while this is still an idea.
    public var openings: [String]?

    /// A file from Downloads that was handed in already: never picked up again by itself, also not after Remove or a restart.
    public struct Taken: Codable, Sendable, Hashable {
        public var path: String
        public var bytes: Int
        /// When it came into the folder, in seconds.
        public var date: Double
    }
    /// Missing in files of earlier versions.
    public var taken: [Taken]?

    /// What came in from Flow for one attempt there, written together with the files themselves.
    public struct FromFlow: Codable, Sendable, Equatable {
        public var attempt: String
        public var media: [String]
        /// Every clip so far clearly says its line.
        public var sure: Bool
    }
    public var fromFlow: FromFlow?

    /// When the website was opened for the current step; files older than this are never picked up.
    public var openedSite: Date?
    public var picture: String?
    /// One place per line; nil = still missing.
    public var clips: [Clip?] = []
    /// Only this clip is being made again.
    public var redo: Int?
    /// The clip that is being replaced, until the new one is here.
    public var kept: Clip?
    public var screen: Screen?
    public var icon: String?
    /// Files that were refused, in plain words, until the next ones arrive.
    public var refused: [String] = []

    /// Open paid runs. The protected record counts their cost; here they are kept so a result finds its place.
    public var runs: [PaidRun]?
    /// Its clips were made with the owner's own key.
    public var paid: Bool?
    /// Why a paid run brought nothing, said once the others are in.
    public var lost: String?

    public var title: String
    public var about: String
    public var publicAt: Date?
    public var checks: Checks?
    public var upload: Upload?
    /// The owner's own video instead of a presenter: one clip, captions from what is said. Missing: made with a presenter.
    public var own: Bool?
    /// Whether it shows realistic people or scenes made with AI. Missing counts as yes.
    public var aiMade: Bool?
    /// The related video was set by hand, or isn't wanted.
    public var related: Bool?
    /// On YouTube, private, and taken off the schedule.
    public var held: Bool?
    /// A change was sent to YouTube and its end isn't known yet.
    public var unsettled: Bool?
    /// The owner wants no captions in their own video. Missing: what is heard is shown.
    public var noCaptions: Bool?
    /// Things worth saying that don't stop anything.
    public var note: String?

    public init(id: String = Short.newID(), app: String, topic: String, look: String, language: String, now: Date = .now) {
        self.id = id; created = now; updated = now
        self.app = app; self.topic = topic; self.look = look; self.language = language
        title = String(topic.prefix(StudioRules.titleMax))
        about = app.isEmpty ? "Made with AI." : "Made with AI. \(app) is linked on my channel."
    }

    public static func newID() -> String { UUID().uuidString.lowercased() }

    public var clipsMissing: [Int] {
        if let redo { return clips.indices.contains(redo) && clips[redo] == nil ? [redo] : [] }
        return clips.indices.filter { clips[$0] == nil }
    }
    /// Something paid is on its way.
    public var isMaking: Bool { !(runs ?? []).isEmpty }
    public var clipsArrived: Int { clips.count { $0 != nil } }

    /// A file from disk is data from outside: sizes and names are checked before anything uses it.
    public var isSane: Bool {
        func name(_ s: String?) -> Bool { s.map { !$0.isEmpty && $0.count <= 120 && !$0.contains("/") && !$0.hasPrefix(".") } ?? true }
        return id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && !id.isEmpty
            && app.count <= 200 && topic.count <= 500 && look.count <= 1_000 && title.count <= 500 && about.utf8.count <= 20_000
            && lines.count <= 20 && clips.count <= 20 && lines.allSatisfy { $0.text.count <= (own == true ? Short.ownWords : 1_000) && ($0.label?.count ?? 0) <= 200 }
            && (kind?.count ?? 0) <= 40 && (openings?.count ?? 0) <= 5 && (openings ?? []).allSatisfy { $0.count <= 1_000 }
            && (clips.isEmpty || clips.count == lines.count) && warnings.count <= 50 && refused.count <= 50 && (taken?.count ?? 0) <= 200 && (fromFlow?.media.count ?? 0) <= 200
            && name(picture) && name(icon) && name(screen?.picture) && name(screen?.video) && (clips + [kept]).allSatisfy { name($0?.file) && name($0?.picture) }
            && (runs?.count ?? 0) <= 21 && (runs ?? []).allSatisfy { $0.isSane && $0.short == id } && (lost?.count ?? 0) <= 1_000
            && (redo.map { clips.indices.contains($0) } ?? true) && (screen.map { (0..<20).contains($0.clip) && ($0.clip..<20).contains($0.until ?? $0.clip) && (0...180).contains($0.start ?? 0) && (0...200).contains($0.seconds ?? 0) && ($0.word?.count ?? 0) <= 200 } ?? true)
    }
}

/// Exactly what the owner's Yes covers. Anything different needs a new look and a new Yes.
public struct Approval: Codable, Sendable, Equatable {
    public var shortID: String
    public var file: String
    public var fileBytes: Int64
    public var cover: String
    public var title: String
    public var about: String
    public var publicAt: Date
    public var channelID: String
    public var channelTitle: String
    public var madeForKids: Bool
    /// On for everything a presenter was made for; off only for the owner's own video, when they said so.
    public var aiMark = true
}

public enum StudioRules {
    /// YouTube's own limits: title 100 characters, description 5,000, neither with < or >.
    public static let titleMax = 100, aboutMax = 5_000
    /// Less time than this before the public time: a new time is needed, because YouTube publishes at once when it has passed.
    public static let leadTime: TimeInterval = 15 * 60
    public static let freeBytesNeeded: Int64 = 2_000_000_000
    public static let maxFileBytes = 500_000_000
    /// Longest own video: YouTube's three minutes less the end card.
    public static let ownSeconds = 177.0
    /// An own video may come straight from an iPhone in full size.
    public static let maxOwnBytes = 2_000_000_000
    public static let pictureEndings: Set<String> = ["png", "jpg", "jpeg", "heic"], clipEndings: Set<String> = ["mp4", "mov", "m4v"]

    public static func textProblem(title: String, about: String) -> String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "The title is empty." }
        if title.count > titleMax { return "The title is longer than \(titleMax) characters." }
        if about.utf8.count > aboutMax { return "The description is longer than \(aboutMax) characters." }
        if (title + about).contains(where: { "<>".contains($0) }) { return "YouTube doesn't allow < or > in the title and description." }
        return nil
    }

    /// YouTube doesn't pay for AI presenters who act as health experts, so a script that sounds like one is pointed out.
    public static func healthWarning(_ lines: [String]) -> String? {
        let words = ["diagnos", "cure", "cures", "cured", "treatment", "treats", "disease", "illness", "symptom", "medication", "medicine", "medical",
                     "doctor", "physician", "therapist", "as a nurse", "prescri", "dosage", "blood pressure", "diabet", "cancer", "depression",
                     "heart attack", "lose weight fast", "detox", "clinically proven", "you should take", "supplement"]
        for line in lines {
            let plain = " " + line.lowercased() + " "
            if let hit = words.first(where: { w in
                plain.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w), options: .regularExpression) != nil
            }) {
                return "This sounds like health advice (“\(hit)”). YouTube doesn't pay for AI presenters who act as health experts. Better to say what the app shows."
            }
        }
        return nil
    }

    /// SHA-256 of a file, read in pieces. Never call it on the main thread.
    public static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var sum = SHA256()
        while let part = try autoreleasepool(invoking: { try handle.read(upToCount: 1_048_576) }), !part.isEmpty { sum.update(data: part) }
        return sum.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// A file's identity on disk: any write changes it, also one that puts size and date back (the last change can't be set).
struct FileStamp: Equatable, Sendable {
    let device: Int64, file: UInt64, bytes: Int64, written: [Int], changed: [Int]
    init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        device = Int64(s.st_dev); file = s.st_ino; bytes = s.st_size
        written = [s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec]; changed = [s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec]
    }
}

/// The days and the time at which Shorts go public.
public struct PostingPlan: Codable, Sendable, Equatable {
    /// 1 = Sunday … 7 = Saturday, as in Calendar.
    public var days: Set<Int>
    /// Minutes after midnight.
    public var minute: Int
    public init(days: Set<Int>, minute: Int) { self.days = days.filter { (1...7).contains($0) }; self.minute = min(max(minute, 0), 1_439) }

    /// The next free time at least an hour away. A time counts as taken when another video goes public within half an hour of it.
    public func next(after now: Date, taken: [Date], calendar: Calendar = .current) -> Date? {
        guard !days.isEmpty else { return nil }
        let earliest = now.addingTimeInterval(3_600), start = calendar.startOfDay(for: now)
        for offset in 0..<400 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start), days.contains(calendar.component(.weekday, from: day)),
                  let time = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) else { continue }
            if time >= earliest, !taken.contains(where: { abs($0.timeIntervalSince(time)) < 1_800 }) { return time }
        }
        return nil
    }
}
