import Foundation

/// Files that came from a website: opened only by the helper, which answers with safe copies it made itself.
/// Written by the app as `check.json`, answered by the helper as `checked.json`, both in the Short's folder.
public struct StudioIntake: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case picture, clip }
    public struct Item: Codable, Sendable {
        /// The raw copy in the Short's folder.
        public var file: String
        /// Missing: the helper finds out by itself.
        public var kind: Kind?
        /// Name (without ending) of the safe copies to make.
        public var name: String
        public init(file: String, kind: Kind?, name: String) { self.file = file; self.kind = kind; self.name = name }
    }
    /// What the helper found. `problem` is set when the file was refused.
    public struct Answer: Codable, Sendable, Equatable {
        public var file: String
        public var kind: Kind?
        /// The safe picture (of a clip: its middle), the only thing the app shows.
        public var picture: String?
        public var seconds: Double?
        public var hasSound: Bool?
        public var upright: Bool?
        public var problem: String?
        public init(file: String, kind: Kind? = nil, picture: String? = nil, seconds: Double? = nil, hasSound: Bool? = nil, upright: Bool? = nil, problem: String? = nil) {
            self.file = file; self.kind = kind; self.picture = picture; self.seconds = seconds
            self.hasSound = hasSound; self.upright = upright; self.problem = problem
        }
    }
    package static let askName = "check.json", answerName = "checked.json"
    public var items: [Item]
    public init(items: [Item]) { self.items = items }
}
