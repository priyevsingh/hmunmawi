import Foundation
import Synchronization

/// One press of Flow's create button, written down BEFORE it happens. From then on it may have used credits, so it is never
/// pressed again by itself: a restart only looks for what it brought.
public struct FlowAttempt: Codable, Sendable, Equatable, Identifiable {
    public static let picture = -1, allClips = -2
    public enum State: String, Codable, Sendable { case open, done, dropped }
    public var id: String
    public var short: String
    /// The picture, all clips in one message, or one clip from 0.
    public var part: Int
    /// How many new pictures or clips it should bring.
    public var count: Int
    public var account: String
    public var project: String
    public var started: Date
    /// What was in the project before.
    public var before: [String]
    public var failuresBefore: Int
    public var balance: Int
    public var expected: Int
    public var state = State.open
    /// Fingerprint of the words, the prompt and the look it was made from (`Short.flowPrint`).
    public var print: String
    /// Written right before the button goes down. Without it nothing was sent.
    public var pressed = false
    /// Flow's own question about credits was answered for it, at most once.
    public var allowed = false
    /// Media that is on this Mac already: its id and the file's name.
    public var files: [String: String] = [:]

    public init(id: String = UUID().uuidString.lowercased(), short: String, part: Int, count: Int, account: String, project: String, started: Date = .now,
                before: [String], failuresBefore: Int, balance: Int, expected: Int, print: String) {
        self.id = id; self.short = short; self.part = part; self.count = count; self.account = account; self.project = project; self.started = started
        self.before = before; self.failuresBefore = failuresBefore; self.balance = balance; self.expected = expected; self.print = print
    }

    public enum Verdict: Sendable, Equatable {
        case working(Int?), ready([String])
        /// Flow shows nothing of it: the owner decides, nothing is pressed again.
        case nothing
        case stop(String)
    }

    public static let patience: TimeInterval = 20 * 60, quiet: TimeInterval = 4 * 60

    /// What the page says about this attempt. Only media that wasn't there before counts, and exactly the wanted number.
    public func verdict(_ v: FlowView, now: Date = .now) -> Verdict {
        let all = FlowMedia.all(v), age = now.timeIntervalSince(started)
        var seen: Set<String> = []
        let new = all.compactMap { $0 }.filter { !before.contains($0) && seen.insert($0).inserted }
        let percents = v.percents, unnamed = all.contains(nil)
        if new.count > count { return .stop("Flow shows \(new.count) new items; \(count) \(count == 1 ? "was" : "were") expected. Download the right ones yourself and drop them here.") }
        if !percents.isEmpty || unnamed {
            return age < Self.patience ? .working(percents.min()) : .stop("Flow still isn't done after \(Int(Self.patience / 60)) minutes. Look at it on Flow.")
        }
        if new.count == count { return .ready(new) }
        if v.failures > failuresBefore { return .stop("Flow says that making it failed\(new.isEmpty ? "" : " for some of them"). Look at it on Flow; credits for a failed one usually come back.") }
        if age < (new.isEmpty ? Self.quiet : Self.patience) { return .working(nil) }
        return new.isEmpty ? .nothing : .stop("Flow made only \(new.count) of \(count). Download them yourself and drop them here.")
    }
}

/// Lets one attempt press each paid button once. Only the ledger makes one.
public final class FlowTicket: Sendable {
    public let attempt: String
    private let start: Mutex<Bool>
    private let ledger: FlowLedger
    fileprivate init(_ attempt: String, mayStart: Bool, _ ledger: FlowLedger) { self.attempt = attempt; start = Mutex(mayStart); self.ledger = ledger }

    /// The create button hasn't been pressed for it, so it surely used nothing.
    public var isUnused: Bool { start.withLock { $0 } }

    func take(_ t: FlowTarget) throws {
        switch t {
        case .startGeneration:
            guard start.withLock({ let may = $0; $0 = false; return may }) else { throw StudioError("This was pressed already, so it isn't pressed again.") }
            try ledger.pressed(attempt)
        case .creditsOK: try ledger.allow(attempt)
        default: break
        }
    }
}

/// The attempts, in one small file. A record that can't be read or written stops everything that uses credits.
public final class FlowLedger: Sendable {
    private let file: URL
    private let lock = Mutex(())
    public init(file: URL) { self.file = file }

    static let broken = StudioError("Studio's record of what it started on Flow can't be read, so nothing is started.", final: true)

    private func read() throws -> [FlowAttempt] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file), let all = try? JSONDecoder().decode([FlowAttempt].self, from: data) else { throw Self.broken }
        return all
    }
    private func change(_ edit: (inout [FlowAttempt]) throws -> Void) throws {
        try lock.withLock { _ in
            var all = try read()
            try edit(&all)
            // Everything open stays; of the rest only the newest.
            let over = all.filter { $0.state != .open }.suffix(20).map(\.id)
            all.removeAll { $0.state != .open && !over.contains($0.id) }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(all).write(to: file, options: .atomic)
            } catch { throw StudioError("Studio can't write down what it starts on Flow, so nothing is started. Is the disk full?", final: true) }
        }
    }

    public func open() throws -> [FlowAttempt] { try lock.withLock { _ in try read().filter { $0.state == .open } } }
    public func open(short: String) throws -> FlowAttempt? { try open().first { $0.short == short } }

    /// Written down first; only then there is a ticket.
    public func begin(_ a: FlowAttempt) throws -> FlowTicket {
        try change { all in
            // Two at once couldn't be told apart in the project.
            guard !all.contains(where: { $0.state == .open }) else { throw StudioError("Something else Studio started on Flow isn't finished yet.", final: true) }
            all.append(a)
        }
        return FlowTicket(a.id, mayStart: true, self)
    }

    /// For an attempt that was sent before: it can only answer Flow's own question about credits, once.
    public func later(_ a: FlowAttempt) -> FlowTicket { FlowTicket(a.id, mayStart: false, self) }

    fileprivate func pressed(_ id: String) throws {
        try change { all in
            guard let i = all.firstIndex(where: { $0.id == id && $0.state == .open }) else { throw Self.broken }
            all[i].pressed = true
        }
    }
    fileprivate func allow(_ id: String) throws {
        try change { all in
            // Only a question that came after Studio's own press.
            guard all.contains(where: { $0.id == id && $0.pressed }) else { throw StudioError(FlowBlock.question.text) }
            guard let i = all.firstIndex(where: { $0.id == id && $0.state == .open }), !all[i].allowed else { throw StudioError("Flow asks about credits a second time. Decide it on Flow in Safari.") }
            all[i].allowed = true
        }
    }
    public func keep(_ id: String, media: String, file name: String) throws { try change { all in if let i = all.firstIndex(where: { $0.id == id }) { all[i].files[media] = name } } }
    public func end(_ id: String, _ state: FlowAttempt.State) throws { try change { all in if let i = all.firstIndex(where: { $0.id == id }) { all[i].state = state } } }
}
