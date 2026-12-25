import Foundation

/// Reads one of your own lists (subscribers, outreach marks, listings) and tells "no file yet" from "a file that can't
/// be read". A damaged list must never look like an empty one: the next save would replace it, and a lost "Don't
/// contact again" list would let mail go to people who asked you to stop.
public enum OwnFile {
    public static let maxBytes = 50_000_000

    public enum Reading<T: Decodable> {
        case missing
        case ok(T)
        case unreadable

        public var value: T? { if case .ok(let v) = self { v } else { nil } }
        public var isUnreadable: Bool { if case .unreadable = self { true } else { false } }
    }

    public static func read<T: Decodable>(_ type: T.Type, from url: URL) -> Reading<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue
        if size == 0 { return .missing }
        guard let size, size <= maxBytes, let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(type, from: data) else { return .unreadable }
        return .ok(value)
    }

    /// Plain words for a list that can't be read.
    public static func problem(_ name: String) -> String {
        "Your \(name) can't be read, so nothing is saved over it. Bring it back under Settings → Backups."
    }
}
