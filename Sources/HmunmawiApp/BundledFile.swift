import Foundation

/// A file that ships with the app (`Resources/`), or nil when it isn't there.
/// Never `Bundle.module`: it crashes the app when its bundle isn't where SwiftPM expects, and inside the built .app
/// that bundle sits next to the program in Contents/MacOS.
enum BundledFile {
    private final class Here {}

    static func url(_ file: String) -> URL? {
        let name = "Hmunmawi_HmunmawiApp.bundle"
        let places = [Bundle.main.executableURL?.deletingLastPathComponent().appending(path: name),
                      Bundle.main.resourceURL?.appending(path: name),
                      Bundle.main.bundleURL.appending(path: name),
                      Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appending(path: name),   // unit tests
                      Bundle.main.resourceURL]
        for dir in places.compactMap({ $0 }) {
            for sub in ["Contents/Resources/" + file, file] {
                let u = dir.appending(path: sub, directoryHint: .notDirectory)
                if FileManager.default.isReadableFile(atPath: u.path) { return u }
            }
        }
        return nil
    }
}
