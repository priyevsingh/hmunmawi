import Darwin
import Foundation

/// Shared exclusive claim so Hmunmawi and the workspace sales poller never both text
/// ntfy / iMessage for the same official report day.
public enum OfficialSalesAlertClaim {
    public static let envDirectory = "HM_OFFICIAL_SALES_ALERT_DIR"
    public static let kind = OfficialSalesReport.kind

    public static func directory(fileManager fm: FileManager = .default) -> URL {
        if let raw = ProcessInfo.processInfo.environment[envDirectory], !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return base.appendingPathComponent("Hmunmawi", isDirectory: true).appendingPathComponent("alert-claims", isDirectory: true)
    }

    public static func file(day: String, directory dir: URL? = nil, fileManager fm: FileManager = .default) -> URL {
        (dir ?? directory(fileManager: fm)).appending(path: "official-sales-\(day).json")
    }

    /// True when this caller created the claim file (so it may send the alert). False when another
    /// process already claimed the day, or the day string is not an ISO date.
    @discardableResult
    public static func claim(day: String, source: String, at: Date = .now, directory dir: URL? = nil,
                             fileManager fm: FileManager = .default) -> Bool {
        guard day.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return false }
        let folder = dir ?? directory(fileManager: fm)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = file(day: day, directory: folder, fileManager: fm)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let safeSource = source.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
        let body = "{\"day\":\"\(day)\",\"source\":\"\(safeSource)\",\"claimed_at\":\"\(iso.string(from: at))\"}\n"
        return exclusiveCreate(dest, data: Data(body.utf8))
    }

    /// Exclusive create (`O_EXCL`); false if the file already exists.
    public static func exclusiveCreate(_ url: URL, data: Data) -> Bool {
        url.path.withCString { path in
            let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            return data.withUnsafeBytes { raw in
                var written = 0
                let buf = raw.bindMemory(to: UInt8.self)
                while written < buf.count {
                    let n = write(fd, buf.baseAddress! + written, buf.count - written)
                    if n <= 0 { return false }
                    written += n
                }
                return true
            }
        }
    }
}
