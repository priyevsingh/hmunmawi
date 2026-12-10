import Foundation

/// A note of every Safari tab an automation job opened, until it has closed it. The app and the hub's scripts share
/// one file (written while the shared Safari lock is held, so there is never a second writer), so a tab left behind by
/// a job that was killed, timed out or lost its tag (some pages wipe `window.name`) can still be found and closed by
/// the next run, or shown to you when it can't be told apart from one of your own tabs.
///
/// Your own tabs have no tag either, so nothing is ever closed just because it is on x.com or Zoho: only the tab at
/// the recorded window and position, on the recorded site, with no other job's tag, and only when it is old enough
/// that the job that opened it is surely gone.
public enum SafariTabLedger {
    public struct Entry: Codable, Equatable, Sendable {
        public var tag: String, job: String
        public var windowID: Int, index: Int
        /// The address part the job waits for (and that the tab must still show), e.g. "x.com" or "zoho.".
        public var needle: String
        /// Where the tab was opened (scheme and host), checked again before anything is closed.
        public var origin: String
        public var at: TimeInterval
        /// True once a later run could not safely tell this tab from yours: it is shown in the app instead.
        public var unmatched: Bool
        public init(tag: String, job: String, windowID: Int, index: Int, needle: String, origin: String,
                    at: TimeInterval, unmatched: Bool = false) {
            self.tag = tag; self.job = job; self.windowID = windowID; self.index = index; self.needle = needle
            self.origin = origin; self.at = at; self.unmatched = unmatched
        }
        enum CodingKeys: String, CodingKey { case tag, job, windowID = "wid", index, needle, origin, at, unmatched }
    }

    /// Entries older than this are forgotten (the tab is long gone, or it is one of yours by now).
    public static let keepFor: TimeInterval = 24 * 3600
    /// A job that has run this long is assumed finished or killed: its tab may be swept.
    public static let leftoverAfter: TimeInterval = 120

    public struct File: Codable, Equatable, Sendable {
        public var version = 1
        public var tabs: [Entry] = []
        public init(tabs: [Entry] = []) { self.tabs = tabs }
    }

    public static func load(_ url: URL) -> File {
        guard let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) else { return File() }
        return f
    }

    public static func save(_ f: File, to url: URL) {
        guard let d = try? JSONEncoder().encode(f) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    public static func recording(_ e: Entry, in f: File, now: TimeInterval) -> File {
        var out = pruned(f, now: now)
        out.tabs.removeAll { $0.tag == e.tag }
        out.tabs.append(e)
        return out
    }

    public static func removing(tag: String, from f: File) -> File {
        var out = f; out.tabs.removeAll { $0.tag == tag }; return out
    }

    public static func pruned(_ f: File, now: TimeInterval) -> File {
        var out = f; out.tabs.removeAll { now - $0.at > keepFor }; return out
    }

    /// "https://mail.zoho.in/zm/#mail" -> "https://mail.zoho.in"
    public static func origin(of url: String) -> String {
        guard let m = url.firstMatch(of: /^(https?:\/\/[^\/?#]+)/) else { return url }
        return String(m.1).lowercased()
    }

    /// What the tab at the recorded place looks like now.
    public struct Peek: Equatable, Sendable {
        public var url: String, name: String
        public init(url: String, name: String) { self.url = url; self.name = name }
    }

    public enum Action: Equatable, Sendable {
        /// Close it (by position, or by tag when it still carries ours).
        case close
        /// The tab is gone: forget the note.
        case forget
        /// Not old enough yet, or not certain: leave the note as it is.
        case wait
        /// Can't be told apart from a tab of yours: keep the note and show it in the app.
        case unmatched
    }

    /// Whether the tab a note points to may be closed after you pressed "Close them": it is still on the site the job
    /// opened (the exact site, or another host of the same family, e.g. a sign-in page) and carries no other job's tag.
    public static func mayCloseByHand(_ e: Entry, peek: Peek) -> Bool {
        let site = origin(of: peek.url) == e.origin || (!e.needle.isEmpty && peek.url.contains(e.needle))
        let blank = peek.name.isEmpty || peek.name == "missing value"
        return site && (blank || peek.name == e.tag)
    }

    /// The decision for one note at sweep time. `peek` is nil when there is no tab at that window and position.
    public static func decide(_ e: Entry, peek: Peek?, now: TimeInterval) -> Action {
        if now - e.at > keepFor { return .forget }
        if now - e.at < leftoverAfter { return .wait }
        guard let peek else { return .forget }
        let sameSite = origin(of: peek.url) == e.origin || (!e.needle.isEmpty && peek.url.contains(e.needle))
        // Another job's tag on it: a tab that job is using right now. Ours is gone and the place was reused.
        if peek.name.hasPrefix("hm-auto:"), peek.name != e.tag { return .forget }
        let ours = peek.name == e.tag
        let blank = peek.name.isEmpty || peek.name == "missing value"
        if sameSite && (ours || blank) {
            // A blank name could also be your own tab that slid into this place; only the exact site makes it ours.
            return ours || origin(of: peek.url) == e.origin ? .close : .unmatched
        }
        return sameSite ? .unmatched : .forget      // a different site there: our tab is gone and the place was reused
    }
}
