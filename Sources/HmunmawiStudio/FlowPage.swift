import CoreGraphics
import CryptoKit
import Foundation

/// What Google Flow's page holds right now, as `FlowScript.view` reads it. Everything in it is data from outside.
public struct FlowView: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        /// Its place in the list the page script keeps until the next look.
        public var i: Int
        public var role: String
        public var label: String
        /// The label is the element's own accessible name; otherwise its text, which can start with the name of an icon.
        public var aria: Bool
        public var on: Bool
        public var checked: Bool?
    }
    /// One picture or clip of the project: the place of its "More options" and the addresses it is drawn from.
    public struct Tile: Codable, Sendable, Equatable {
        public var menu: Int
        public var sources: [String]
    }
    /// A button that could agree to something, with the words around it.
    public struct Ask: Codable, Sendable, Equatable {
        public var i: Int
        public var label: String
        public var text: String
    }
    public var url: String
    public var account: String
    public var text: String
    public var items: [Item]
    public var tiles: [Tile]
    public var dialogs: [String]
    public var asks: [Ask]
    public var robotCheck: Bool
    /// Prompt boxes on the page, and the text in the first one.
    public var boxes: Int
    public var written: String

    public init(url: String = "", account: String = "", text: String = "", items: [Item] = [], tiles: [Tile] = [], dialogs: [String] = [], asks: [Ask] = [],
                robotCheck: Bool = false, boxes: Int = 1, written: String = "") {
        self.url = url; self.account = account; self.text = text; self.items = items; self.tiles = tiles; self.dialogs = dialogs; self.asks = asks
        self.robotCheck = robotCheck; self.boxes = boxes; self.written = written
    }

    /// The one usable button with exactly this name. Nil when there is none, or more than one.
    public func item(_ t: FlowTarget) -> Item? {
        let all = found(t)
        return all.count == 1 && all[0].on ? all[0] : nil
    }
    public func found(_ t: FlowTarget) -> [Item] { items.filter { t.roles.contains($0.role) && FlowName.isExactly($0.label, t.name, aria: $0.aria) } }

    /// Pictures added to the prompt box.
    public var attached: Int { items.count { i in ["Image ingredient", "Ingredient"].contains { FlowName.isExactly(i.label, $0, aria: i.aria) } } }

    /// Lines that are only a percent number: something is being made.
    public var percents: [Int] {
        text.split(separator: "\n").compactMap { l in
            l.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(\d{1,3})\s?%/).flatMap { Int($0.1) }
        }.filter { $0 <= 100 }
    }
    public var failures: Int { text.matches(of: /(?i)generation failed|couldn['’]t generate|can['’]t generate|failed to generate|something went wrong/).count }
}

/// Names on the page. Only whole names count, never a part of one.
public enum FlowName {
    public static func plain(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// `label` is exactly `name`. A label made of text may have the name of its icon in front ("download Download").
    public static func isExactly(_ label: String, _ name: String, aria: Bool = false) -> Bool {
        let l = plain(label), n = plain(name)
        if l == n { return true }
        guard !aria, !n.isEmpty, l.hasSuffix(" " + n) else { return false }
        return l.dropLast(n.count + 1).wholeMatch(of: /[a-z0-9_]+/) != nil
    }

    /// Any button whose name hints at making, paying or agreeing. Nothing like it is ever pressed on the free path.
    public static func spends(_ label: String) -> Bool {
        let l = label.lowercased()
        return ["generat", "create", "confirm", "approve", "allow", "accept", "agree", "buy", "purchase", "upgrade", "subscrib", "top up", "credit", "pay", "send", "submit",
                "retry", "try again", "redo", "animate", "extend", "delete", "remove", "upsample"].contains { l.contains($0) }
    }
    /// Flow's own words for "yes, use the credits". Never "always".
    public static let agree = ["Approve", "Confirm", "Allow", "Generate"]

    /// Which entry of a Download menu to take. Nil: none of the known ones is there, so nothing is pressed.
    public static func download(_ items: [FlowView.Item], hd: Bool) -> String? {
        func has(_ n: String) -> Bool { items.count { $0.role == "menuitem" && $0.on && isExactly($0.label, n, aria: $0.aria) } == 1 }
        for n in hd ? [clipHD, clipPlain] : [clipPlain] where has(n) { return n }
        return ["1K Original size", "2K Original size", "Original size", "1K Original size (1K)", "2K Original size (2K)"].first(where: has)
    }
    public static let clipHD = "1080p Upscaled", clipPlain = "720p Original size"
}

/// Everything Studio may press on Flow's page.
public enum FlowTarget: Sendable, Equatable {
    case accountDetails, addIngredients, uploadMedia, asset(String), addToPrompt, clearPrompt, agentSwitch, moreOptions, download, quality(String)
    /// Uses credits.
    case startGeneration, creditsOK(String)

    public var name: String {
        switch self {
        case .accountDetails: "Account details"
        case .addIngredients: "Add ingredients to the prompt box"
        case .uploadMedia: "Upload media"
        case .asset(let n): n + " Image"
        case .addToPrompt: "Add to prompt"
        case .clearPrompt: "Clear prompt"
        case .agentSwitch: "Agent"
        case .moreOptions: "More options"
        case .download: "Download"
        case .quality(let n), .creditsOK(let n): n
        case .startGeneration: "Start generation"
        }
    }
    public var roles: Set<String> {
        switch self {
        case .asset: ["option"]
        case .download, .quality: ["menuitem"]
        case .agentSwitch: ["switch"]
        case .uploadMedia: ["button", "menuitem", "option"]
        default: ["button"]
        }
    }
    public var spends: Bool { switch self { case .startGeneration, .creditsOK: true; default: false } }
    /// Flow ignores anything but a real mouse click here. The rest is pressed inside the page.
    public var needsMouse: Bool { if case .quality = self { true } else { spends } }
}

/// What may be pressed at all. Every press, real or inside the page, asks here first.
public enum FlowGate: Sendable {
    /// Checking only: reads, opens the account panel and the download menu. Nothing can be written, added or made.
    case look
    /// The free steps before something is made.
    case prepare
    /// One noted attempt. Its ticket pays for one press of each kind.
    case spend(FlowTicket)

    public func permits(_ t: FlowTarget, label: String, aria: Bool) -> Bool {
        guard FlowName.isExactly(label, t.name, aria: aria) else { return false }
        switch self {
        case .look:
            guard !t.spends, !FlowName.spends(label) else { return false }
            return switch t { case .accountDetails, .moreOptions, .download, .quality: true; default: false }
        case .prepare: return !t.spends && !FlowName.spends(label)
        case .spend:
            if case .creditsOK(let n) = t { return FlowName.agree.contains(n) }
            return t == .startGeneration
        }
    }
    /// Called at the very last moment before a press that uses credits. Throws when it was pressed before.
    public func take(_ t: FlowTarget) throws {
        guard t.spends else { return }
        guard case .spend(let ticket) = self else { throw StudioError("This would use credits, so it isn't pressed.") }
        try ticket.take(t)
    }
}

/// Where an element is, in the page's own points.
public struct FlowSpot: Codable, Sendable, Equatable {
    public var x: Double, y: Double
    public var innerWidth: Double, innerHeight: Double, outerWidth: Double, outerHeight: Double
    public var screenX: Double, screenY: Double
    /// The element itself is what a click at this place would reach.
    public var hit: Bool
    public var visible: Bool
    public var on: Bool
    public init(x: Double, y: Double, innerWidth: Double, innerHeight: Double, outerWidth: Double, outerHeight: Double, screenX: Double, screenY: Double,
                hit: Bool = true, visible: Bool = true, on: Bool = true) {
        self.x = x; self.y = y; self.innerWidth = innerWidth; self.innerHeight = innerHeight; self.outerWidth = outerWidth; self.outerHeight = outerHeight
        self.screenX = screenX; self.screenY = screenY; self.hit = hit; self.visible = visible; self.on = on
    }
}

public enum FlowGeometry {
    /// The place that fills the screen a window is on, in Safari's own measure: from the top left of the first screen,
    /// downwards. `screens`: each screen's whole and usable part, the first one first, as macOS gives them (upwards).
    public static func filling(_ window: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> CGRect? {
        guard let top = screens.first?.frame.maxY else { return nil }
        func flipped(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        func shared(_ r: CGRect) -> CGFloat { let i = flipped(r).intersection(window); return i.isNull ? 0 : i.width * i.height }
        guard let most = screens.max(by: { shared($0.frame) < shared($1.frame) }) else { return nil }
        return flipped(most.visible)
    }
    /// Places on the screen where the element may be, best first. `areas`: the page's frame as Accessibility gives it. Which
    /// one is right is never assumed: a press also needs Accessibility to name the wanted button at that very place.
    public static func points(_ s: FlowSpot, areas: [CGRect]) -> [CGPoint] {
        guard s.innerWidth > 0, s.innerHeight > 0, s.x >= 0, s.y >= 0, s.x <= s.innerWidth, s.y <= s.innerHeight else { return [] }
        var out: [CGPoint] = []
        func add(_ p: CGPoint) { if p.x.isFinite, p.y.isFinite, !out.contains(where: { hypot($0.x - p.x, $0.y - p.y) < 1 }) { out.append(p) } }
        for a in areas where a.width > 50 && a.height > 50 {
            // The page's zoom is the same in both directions, and the width never lies under Safari's own bars.
            let zoom = a.width / s.innerWidth
            guard (0.25...5).contains(zoom) else { continue }
            add(CGPoint(x: a.minX + s.x * zoom, y: a.minY + s.y * zoom))
            // The frame can reach under the toolbar: then the page's lower edge is the one that fits.
            add(CGPoint(x: a.minX + s.x * zoom, y: a.maxY - (s.innerHeight - s.y) * zoom))
        }
        if s.outerWidth >= s.innerWidth, s.outerHeight >= s.innerHeight {
            add(CGPoint(x: s.screenX + (s.outerWidth - s.innerWidth) + s.x, y: s.screenY + (s.outerHeight - s.innerHeight) + s.y))
        }
        return out
    }
    public static func still(_ a: FlowSpot, _ b: FlowSpot) -> Bool {
        abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1 && a.innerWidth == b.innerWidth && a.innerHeight == b.innerHeight && a.screenX == b.screenX && a.screenY == b.screenY
    }
}

/// What Accessibility says is at a place on the screen, from the innermost element outwards.
public struct FlowHit: Sendable, Equatable {
    public var role: String
    public var names: [String]
    public init(role: String, names: [String]) { self.role = role; self.names = names }

    static let pressable: Set<String> = ["AXButton", "AXMenuItem", "AXPopUpButton", "AXMenuButton", "AXLink", "AXCheckBox", "AXRadioButton"]
    /// The first thing that can be pressed there has to carry exactly the wanted name.
    public static func isOn(_ name: String, _ chain: [FlowHit]) -> Bool {
        guard let first = chain.first(where: { pressable.contains($0.role) }) else { return false }
        func tight(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        return first.names.contains { FlowName.isExactly($0, name) || tight($0) == tight(name) }
    }

    /// Whether what is on top at a place is Flow's page in Safari. `owner`: the program whose window it is, asked of the whole
    /// screen, so another program's window lying over Safari is noticed. `pages`: the web pages around the place.
    public static func isFlow(owner: Int32?, safari: Int32?, pages: [String]) -> Bool {
        guard let owner, let safari, owner == safari else { return false }
        return pages.contains { URLComponents(string: $0)?.host?.lowercased() == "flow.google.com" }
    }
}

/// Whether the owner is using the Mac right now. `idle`: seconds since any key, click or mouse move; `ours`: since Studio's own last one.
public enum FlowCalm {
    public static let needed = 2.0
    public static func isBusy(idle: Double, ours: Double?) -> Bool {
        guard idle < needed else { return false }
        // Studio's own move also counts as one for the system.
        if let ours, abs(idle - ours) < 0.35 { return false }
        return true
    }
}

/// The signed-in Google account, kept only as its name and a fingerprint.
public struct FlowIdentity: Sendable, Equatable {
    public let name: String, mark: String
    public init?(label: String) {
        let l = FlowName.plain(label)
        guard l.lowercased().hasPrefix("google account"), l.count > 16 else { return nil }
        mark = SHA256.hash(data: Data(l.utf8)).map { String(format: "%02x", $0) }.joined()
        // "Google Account: Name (address)": the address is never kept or shown.
        let rest = l.dropFirst(14).drop { $0 == ":" || $0 == " " }.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
        name = rest.isEmpty || rest.contains("@") ? "this account" : String(rest.prefix(60))
    }
}

/// A project's address on Flow. Nothing else is ever opened.
public enum FlowAddress {
    public static let home = "https://flow.google.com/"
    public static func project(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = t.wholeMatch(of: /https:\/\/flow\.google\.com\/((?:u\/\d{1,2}\/)?project\/[A-Za-z0-9\-]{6,64})\/?(?:[?#].*)?/) else { return nil }
        return home + m.1
    }
    public static func id(_ url: String) -> String? { project(url)?.split(separator: "/").last.map(String.init) }
}

/// "954 Google Flow credits" and "Resets on 28 Jan at 14:22", as the account panel shows them.
public struct FlowBalance: Sendable, Equatable {
    public var credits: Int
    public var resets: Date?

    public static func read(_ text: String, now: Date = .now, calendar: Calendar = .current) -> FlowBalance? {
        var numbers: Set<Int> = [], resets: Date?
        for raw in text.split(separator: "\n") {
            let line = FlowName.plain(String(raw))
            if let m = line.wholeMatch(of: /(\d{1,3}(?:[.,' \u{2019}\u{202F}\u{A0}]\d{3})+|\d+) Google Flow credits?/) {
                guard let n = Int(m.1.filter(\.isNumber)), n <= 10_000_000 else { return nil }
                numbers.insert(n)
            }
            if let m = line.wholeMatch(of: /Resets on (\d{1,2}) ([A-Za-z]{3})[a-z]* at (\d{1,2}):(\d{2})/) { resets = date(Int(m.1), String(m.2), Int(m.3), Int(m.4), now, calendar) }
        }
        // Two different numbers: not clear which one counts.
        guard numbers.count == 1, let n = numbers.first else { return nil }
        return .init(credits: n, resets: resets)
    }
    /// The page gives no year: the next such day counts.
    private static func date(_ d: Int?, _ month: String, _ h: Int?, _ m: Int?, _ now: Date, _ calendar: Calendar) -> Date? {
        guard let d, let h, let m, (1...31).contains(d), h < 24, m < 60,
              let mo = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].firstIndex(of: month.lowercased()) else { return nil }
        let year = calendar.component(.year, from: now)
        for y in [year, year + 1] {
            guard let at = calendar.date(from: DateComponents(year: y, month: mo + 1, day: d, hour: h, minute: m)), calendar.component(.day, from: at) == d else { continue }
            if at > now { return at }
        }
        return nil
    }
}

/// Why Studio hands over to the owner. None of these pages is ever clicked.
public enum FlowBlock: Sendable, Equatable {
    case signIn, otherAccount, noAccount, robotCheck, consent, purchase, question, elsewhere

    public var text: String {
        switch self {
        case .signIn: "Google asks you to sign in. Sign in on Flow in Safari, then try again."
        case .otherAccount: "Flow is signed in to another Google account than the one you chose here. Nothing was pressed."
        case .noAccount: "Studio can't read which account Flow is signed in to. Flow has to be shown in English."
        case .robotCheck: "Google wants to know that you are a person. Open Flow in Safari and answer it yourself."
        case .consent: "Google asks you to agree to something. Read it on Flow in Safari and decide yourself."
        case .purchase: "Flow shows an offer to buy something. Studio never buys anything, so it stopped."
        case .question: "Flow asks something Studio doesn't know. Look at it on Flow in Safari."
        case .elsewhere: "Flow didn't open your project. Check its address in Studio settings."
        }
    }

    static let buying = ["buy", "purchase", "upgrade", "subscribe", "payment", "billing", "add credits", "more credits", "top up", "checkout"]
    static let agreeing = ["terms", "privacy", "cookie", "i agree", "consent"]

    /// `ours`: a panel Studio opened itself is on screen, so dialogs aren't judged.
    public static func of(_ v: FlowView, mark: String?, project: String?, ours: Bool = false) -> FlowBlock? {
        let host = URL(string: v.url)?.host() ?? ""
        if host == "accounts.google.com" { return .signIn }
        if v.robotCheck { return .robotCheck }
        guard host == "flow.google.com" else { return .elsewhere }
        guard let who = FlowIdentity(label: v.account) else {
            return v.items.contains { FlowName.isExactly($0.label, "Sign in", aria: $0.aria) } ? .signIn : .noAccount
        }
        if let mark, who.mark != mark { return .otherAccount }
        if !ours, let d = v.dialogs.first?.lowercased() {
            if buying.contains(where: d.contains) { return .purchase }
            return agreeing.contains(where: d.contains) ? .consent : .question
        }
        if let project, FlowAddress.id(v.url) != FlowAddress.id(project) { return .elsewhere }
        return nil
    }
}

/// Flow's own question before it uses credits.
public enum FlowAsk: Sendable, Equatable {
    case none, allow(FlowView.Ask), stop(String)

    /// Any question about credits, whoever caused it. While one shows, nothing is started: it couldn't be told from Studio's own.
    public static func shows(_ v: FlowView) -> Bool { decide(v, expected: 0) != .none }

    /// Only a question that names its credits, at most the expected number, and sells nothing.
    public static func decide(_ v: FlowView, expected: Int) -> FlowAsk {
        let asks = v.asks.filter { $0.text.lowercased().contains("credit") }
        guard let first = asks.first else { return .none }
        let words = first.text.lowercased()
        if FlowBlock.buying.contains(where: words.contains) { return .stop(FlowBlock.purchase.text) }
        let numbers = first.text.matches(of: /(\d[\d.,]*)\s*(?:Google Flow |Flow |AI )?credits?/.ignoresCase()).compactMap { Int($0.1.filter(\.isNumber)) }
        guard let most = numbers.max() else { return .stop("Flow asks before using credits but doesn't say how many. Decide it on Flow in Safari.") }
        guard most <= expected else { return .stop("Flow wants to use \(most) credits; about \(expected) were expected. Decide it on Flow in Safari.") }
        guard asks.count == 1 else { return .stop(FlowBlock.question.text) }
        return .allow(first)
    }
}

/// Tells one picture or clip from another by what its address names, never by its place or title.
public enum FlowMedia {
    public static func id(_ sources: [String], project: String?) -> String? {
        let plain = sources.filter { !$0.hasPrefix("blob:") && !$0.hasPrefix("data:") }
        for s in plain {
            let parts = URLComponents(string: s)
            let places = parts?.host == nil ? [s] : [parts?.path ?? ""] + (parts?.queryItems ?? []).filter { ["name", "id", "mediaid", "media"].contains($0.name.lowercased()) }.compactMap(\.value)
            for p in places {
                for m in p.matches(of: /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/) where String(m.0).lowercased() != project?.lowercased() { return String(m.0).lowercased() }
            }
        }
        for s in plain {
            guard let parts = URLComponents(string: s), parts.host != nil else { continue }
            if let m = parts.path.matches(of: /[A-Za-z0-9_\-]{24,}/).last { return String(m.0) }
        }
        return nil
    }
    /// In the order of the page; nil for one that can't be told apart (still being made, for instance).
    public static func all(_ v: FlowView) -> [String?] {
        let p = FlowAddress.id(v.url)
        return v.tiles.map { id($0.sources, project: p) }
    }
}

/// Which line each clip says, from how alike the words are. `likeness[clip][line]`, 0 to 1.
public enum FlowOrder {
    public static func places(_ likeness: [[Double]]) -> (places: [Int], sure: Bool)? {
        // Fewer clips than lines is fine: one of them may have been refused.
        let n = likeness.count, lines = likeness.first?.count ?? 0
        guard n > 0, lines >= n, likeness.allSatisfy({ $0.count == lines }) else { return nil }
        var places: [Int] = [], sure = true
        for row in likeness {
            guard let best = row.indices.max(by: { row[$0] < row[$1] }), row[best] >= 0.6 else { return nil }
            let second = row.indices.filter { $0 != best }.map { row[$0] }.max() ?? 0
            guard row[best] - second >= 0.15 else { return nil }
            if row[best] < 0.9 { sure = false }
            places.append(best)
        }
        return Set(places).count == n ? (places, sure) : nil
    }
}

/// Files that arrive in Downloads after one press.
public enum FlowDownload: Sendable, Equatable {
    case waiting, growing, one(String), many

    /// `origins`: where macOS says a file was downloaded from. A file that doesn't come from Flow is never counted or touched.
    public static func state(before: Set<String>, now: [String], endings: Set<String>, origins: (String) -> [String]) -> FlowDownload {
        let new = now.filter { !before.contains($0) && !$0.hasPrefix(".") }
        let files = new.filter { endings.contains(($0 as NSString).pathExtension.lowercased()) && isFromFlow(origins($0)) }
        if files.count > 1 { return .many }
        if let one = files.first { return .one(one) }
        return new.contains { $0.lowercased().hasSuffix(".download") } ? .growing : .waiting
    }

    /// The file's own address comes first, the page it was on after it. A file the page put together itself ("blob:") carries
    /// the page's address. Google's file servers also serve other sites, so a page named beside them has to be Flow.
    public static func isFromFlow(_ origins: [String]) -> Bool {
        func host(_ s: String) -> String? {
            let u = URLComponents(string: s.hasPrefix("blob:") ? String(s.dropFirst(5)) : s)
            return u?.scheme == "https" ? u?.host?.lowercased() : nil
        }
        guard let first = origins.first, let file = host(first) else { return false }
        let pages = origins.dropFirst().filter { !$0.isEmpty }
        guard pages.allSatisfy({ host($0) == "flow.google.com" }) else { return false }
        if file == "flow.google.com" { return true }
        return !first.hasPrefix("blob:") && (file == "storage.googleapis.com" || file == "flow-content.google" || file.hasSuffix(".googleusercontent.com") || file.hasSuffix(".usercontent.google.com"))
    }

    /// What macOS noted about a file's origin.
    public static func origins(of file: URL) -> [String] {
        let key = "com.apple.metadata:kMDItemWhereFroms", size = getxattr(file.path, key, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0, size < 100_000 else { return [] }
        var data = Data(count: size)
        guard data.withUnsafeMutableBytes({ getxattr(file.path, key, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }) == size else { return [] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String] ?? []
    }
}
