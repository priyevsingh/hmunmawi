import Foundation

/// The small row the database keeps per Short, so the page never has to read folders to draw its lists.
public struct ShortRow: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var folder: String
    public var state: ShortState
    public var title: String
    public var app: String
    public var publicAt: Date?
    public var updated: Date
    public var videoID: String?
    public var views: Int?
    public var viewsAt: Date?
    /// Average percent watched, from YouTube's reports. Missing in rows of earlier versions and without that right.
    public var watched: Double?
    public var watchedAt: Date?
    public var cleaned = false
    /// Taken off the page's lists by the owner. Its folder stays; "Find folder" brings it back.
    public var removed: Bool?
    /// How many paid runs are open, so a start knows which folders to read. Missing in rows of earlier versions.
    public var runs: Int?
    /// Place and outfit, kind and first line, so the next Short can differ. Missing in rows of earlier versions.
    public var look: String?
    public var kind: String?
    public var opening: String?
    /// The folder can't be reached right now. Found out when used, never saved.
    public var missing = false

    public init(id: String, folder: String, state: ShortState, title: String, app: String, publicAt: Date? = nil, updated: Date, videoID: String? = nil,
                views: Int? = nil, viewsAt: Date? = nil, cleaned: Bool = false) {
        self.id = id; self.folder = folder; self.state = state; self.title = title; self.app = app; self.publicAt = publicAt
        self.updated = updated; self.videoID = videoID; self.views = views; self.viewsAt = viewsAt; self.cleaned = cleaned
    }
}

/// Where the rows are kept (the app: its database). Rows are never removed because a folder is missing.
public protocol ShortIndex: Sendable {
    func rows() async throws -> [ShortRow]
    func put(_ row: ShortRow) async throws
}

/// Secrets of the Studio: only upload addresses so far. The app keeps them in the Keychain.
public protocol StudioVault: Sendable {
    func get(_ name: String) -> String?
    /// Throws when it can't be kept: then nothing is sent.
    func set(_ name: String, _ value: String) throws
    func remove(_ name: String)
}

/// Reading and writing one Short's own file.
enum ShortFile {
    static func read(_ folder: URL) throws -> Short {
        let f = StudioFolder(folder)
        let data = try Data(contentsOf: f.file(Short.fileName, maxBytes: 1_000_000))
        guard let short = try? decoder.decode(Short.self, from: data), short.isSane else { throw StudioError("This Short's file can't be read.") }
        return short
    }

    static func write(_ short: Short, _ folder: URL) throws {
        let f = StudioFolder(folder), partial = f.url.appending(path: ".partial-\(Short.fileName)")
        do {
            try encoder.encode(short).write(to: partial)
            try f.swapIn(partial, as: f.url.appending(path: Short.fileName))
        } catch { throw StudioError("This Short can't be saved. Is the disk full or the folder gone?") }
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return e
    }
    static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d }

    static func exists(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: Short.fileName).path) }

    /// "2027-01-05 My topic", without anything a file name can't hold; a number is added when it is taken.
    static func newFolder(for short: Short, in root: URL, now: Date) throws -> URL {
        let fm = FileManager.default
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r\t").union(.controlCharacters)
        let words = short.topic.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let day = now.formatted(.iso8601.year().month().day())
        let name = String("\(day) \(words.isEmpty ? "Short" : words)".prefix(70)).trimmingCharacters(in: .whitespaces)
        do { try fm.createDirectory(at: root, withIntermediateDirectories: true) } catch { throw StudioError("The folder for your Shorts can't be reached.") }
        for n in 1..<1_000 {
            let url = root.appending(path: n == 1 ? name : "\(name) \(n)", directoryHint: .isDirectory)
            do { try fm.createDirectory(at: url, withIntermediateDirectories: false); return StudioFolder(url).url } catch CocoaError.fileWriteFileExists { continue } catch {
                throw StudioError("The folder for your Shorts can't be written to.")
            }
        }
        throw StudioError("The folder for your Shorts can't be written to.")
    }
}

/// New pictures and videos in the Downloads folder since the website was opened.
public enum StudioPickup {
    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey, .addedToDirectoryDateKey, .fileSizeKey]

    static func mark(_ file: URL) -> Short.Taken? {
        guard let v = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: keys), let when = v.addedToDirectoryDate ?? v.creationDate else { return nil }
        return .init(path: file.path, bytes: v.fileSize ?? 0, date: when.timeIntervalSince1970)
    }

    public static func newFiles(in folder: URL, since: Date, known: Set<String>, taken: Set<Short.Taken> = []) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return all.compactMap { url -> (URL, Date)? in
            let end = url.pathExtension.lowercased()
            guard StudioRules.pictureEndings.contains(end) || StudioRules.clipEndings.contains(end), !known.contains(url.path),
                  let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true, v.isSymbolicLink != true, (v.fileSize ?? 0) > 0,
                  let when = v.addedToDirectoryDate ?? v.creationDate, when > since,
                  !taken.contains(.init(path: url.path, bytes: v.fileSize ?? 0, date: when.timeIntervalSince1970)) else { return nil }
            return (url, when)
        }.sorted { ($0.1, $0.0.lastPathComponent) < ($1.1, $1.0.lastPathComponent) }.prefix(20).map(\.0)
    }
}
