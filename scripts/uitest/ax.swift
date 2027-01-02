// UI test driver for Hmunmawi through the macOS Accessibility API (the same API VoiceOver uses).
// Build:  swiftc -O scripts/uitest/ax.swift -o build/ax
// Use:    build/ax list            prints every button and static text in Hmunmawi's windows
//         build/ax press "Allow"   presses the first enabled button with that title (or help/description)
//         build/ax menuitem "<title>"  presses an item of the app's own menu bar, e.g. "Check for Updates…"
//         build/ax menubar         opens Hmunmawi's menu bar panel; build/ax windows lists its window numbers
//         HM_AX_BUNDLE=<bundle id> points it at another copy (scripts/fresh-copy.sh uses ….freshtest)
// Needs Accessibility permission for the process that runs it.
import AppKit
import ApplicationServices

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) ?? []
}

func label(_ element: AXUIElement) -> String {
    let parts: [String?] = [attribute(element, kAXTitleAttribute), attribute(element, kAXDescriptionAttribute),
                            attribute(element, kAXValueAttribute) as String?, attribute(element, kAXHelpAttribute)]
    return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
}

func walk(_ element: AXUIElement, depth: Int = 0, visit: (AXUIElement, String, Int) -> Bool) -> Bool {
    let role: String = attribute(element, kAXRoleAttribute) ?? ""
    if visit(element, role, depth) { return true }
    guard depth < 40 else { return false }
    for child in children(element) where walk(child, depth: depth + 1, visit: visit) { return true }
    return false
}

func rect(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v: AXValue = attribute(e, kAXPositionAttribute) { AXValueGetValue(v, .cgPoint, &p) }
    if let v: AXValue = attribute(e, kAXSizeAttribute) { AXValueGetValue(v, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}

/// Scrolls until the element is in view, as a person would before clicking (macOS opens no tooltip out of view).
func bringIntoView(_ element: AXUIElement) {
    var up: AXUIElement? = attribute(element, kAXParentAttribute)
    while let e = up, (attribute(e, kAXRoleAttribute) as String?) != kAXScrollAreaRole { up = attribute(e, kAXParentAttribute) }
    guard let area = up, let bar: AXUIElement = attribute(area, kAXVerticalScrollBarAttribute) else { return }
    let view = rect(area)
    var low = 0.0, high = 1.0
    for _ in 0..<12 {
        let y = rect(element).midY
        if y > view.minY + 70, y < view.maxY - 30 { return }
        let now = (attribute(bar, kAXValueAttribute) as NSNumber?)?.doubleValue ?? 0
        if y >= view.maxY - 30 { low = now } else { high = now }
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: (low + high) / 2))
        usleep(60_000)
    }
}

guard AXIsProcessTrusted() else {
    FileHandle.standardError.write(Data("This process needs Accessibility permission.\n".utf8))
    exit(2)
}
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: ProcessInfo.processInfo.environment["HM_AX_BUNDLE"] ?? "io.github.priyevsingh.Hmunmawi").first else {
    FileHandle.standardError.write(Data("Hmunmawi is not running.\n".utf8))
    exit(1)
}
let root = AXUIElementCreateApplication(app.processIdentifier)
let allWindows: [AXUIElement] = attribute(root, kAXWindowsAttribute) ?? []
// HM_AX_WINDOW=<identifier> looks only at that window, e.g. "settings" and not the main window behind it.
let windows = ProcessInfo.processInfo.environment["HM_AX_WINDOW"].map { id in
    allWindows.filter { (attribute($0, "AXIdentifier") as String?) == id }
} ?? allWindows
let args = CommandLine.arguments.dropFirst()

switch args.first {
case "menubar":
    // ax menubar  — clicks Hmunmawi's own menu bar icon (its status item), opening its panel.
    if let bar: AXUIElement = attribute(root, "AXExtrasMenuBar"), let item = children(bar).first {
        print(AXUIElementPerformAction(item, kAXPressAction as CFString) == .success ? "opened" : "press failed")
        break
    }
    // Newer macOS hosts status items in MenuBarAgent: the app has no AXExtrasMenuBar, and pressing the agent's copy of
    // the button doesn't reach the app, so it is clicked instead. On a notched screen a full menu bar tucks the icon
    // behind "Show Hidden Menu Bar Items"; that is opened first.
    guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else {
        print("no menu bar icon"); exit(1)
    }
    let agentRoot = AXUIElementCreateApplication(agent.processIdentifier)
    func find(_ match: (AXUIElement) -> Bool) -> AXUIElement? {
        var found: AXUIElement?
        _ = walk(agentRoot) { e, _, _ in if match(e) { found = e; return true }; return false }
        return found
    }
    func frame(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, s = CGSize.zero
        if let v: AXValue = attribute(e, kAXPositionAttribute) { AXValueGetValue(v, .cgPoint, &p) }
        if let v: AXValue = attribute(e, kAXSizeAttribute) { AXValueGetValue(v, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }
    func icon() -> AXUIElement? { find { (attribute($0, kAXTitleAttribute) as String?)?.hasPrefix(app.localizedName ?? "Hmunmawi") == true } }
    guard var item = icon() else { print("no menu bar icon (is it switched on in Settings?)"); exit(1) }
    if let more = find({ (attribute($0, "AXIdentifier") as String?) == "menu-bar-overflow-indicator" }),
       frame(item).intersects(frame(more)) {
        AXUIElementPerformAction(more, kAXPressAction as CFString)
        usleep(800_000)
        item = icon() ?? item
        print("the icon was hidden behind Show Hidden Menu Bar Items (menu bar full)")
    }
    let r = frame(item), point = CGPoint(x: r.midX, y: r.midY)
    let source = CGEventSource(stateID: .hidSystemState)
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(80_000)
    }
    print("opened")
case "windows":
    // ax windows  — window number, size and title of each on-screen Hmunmawi window (for screencapture -l).
    let info = (CGWindowListCopyWindowInfo(ProcessInfo.processInfo.environment["HM_AX_ALL"] == nil ? [.optionOnScreenOnly] : [.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
    for w in info where (w[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier {
        let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        print("\(w[kCGWindowNumber as String] ?? 0) \(b["Width"] ?? 0)x\(b["Height"] ?? 0) layer=\(w[kCGWindowLayer as String] ?? 0) \(w[kCGWindowName as String] ?? "")")
    }
case "list":
    for window in windows {
        _ = walk(window) { element, role, depth in
            if [kAXButtonRole, kAXStaticTextRole, kAXRadioButtonRole, kAXCheckBoxRole].contains(role) {
                let text = label(element)
                if !text.isEmpty { print(String(repeating: "  ", count: min(depth, 12)) + "[\(role.replacingOccurrences(of: "AX", with: ""))] \(text)") }
            }
            return false
        }
    }
case "disclose":
    // ax disclose [nth]  — presses the nth disclosure triangle (a SwiftUI DisclosureGroup) in Hmunmawi's windows.
    let nth = Int(args.dropFirst().first ?? "1").map { $0 - 1 } ?? 0
    var found: [AXUIElement] = []
    for window in windows { _ = walk(window) { element, role, _ in if role == "AXDisclosureTriangle" { found.append(element) }; return false } }
    guard nth < found.count else { print("no disclosure triangle \(nth + 1) (\(found.count) found)"); exit(1) }
    print(AXUIElementPerformAction(found[nth], kAXPressAction as CFString) == .success ? "opened \(nth + 1) of \(found.count)" : "press failed")
case "press":
    guard let title = args.dropFirst().first else { print("usage: ax press <title> [nth]"); exit(2) }
    let skip = Int(args.dropFirst(2).first ?? "1").map { $0 - 1 } ?? 0
    var pressed = false
    // Exact title first ("Today" must not hit "Today's story"), then a partial match.
    for exact in [true, false] where !pressed {
        var left = skip
        for window in windows where !pressed {
            pressed = walk(window) { element, role, _ in
                let text = label(element)
                // A switch in a form has no title of its own: its identifier names it ("settings.studio").
                let names = text.components(separatedBy: " | ") + [attribute(element, "AXIdentifier") as String?].compactMap { $0 }
                guard [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole].contains(role),
                      exact ? names.contains(where: { $0.caseInsensitiveCompare(title) == .orderedSame }) : text.localizedCaseInsensitiveContains(title),
                      (attribute(element, kAXEnabledAttribute) as Bool?) ?? true else { return false }
                if left > 0 { left -= 1; return false }
                bringIntoView(element)
                return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
        }
    }
    print(pressed ? "pressed \(title)" : "no enabled button titled \(title)")
    exit(pressed ? 0 : 1)
case "choose":
    // ax choose "<picker label>" "<item>"  — opens the pop-up or toolbar menu with that label and picks the item with that title.
    let rest = Array(args.dropFirst())
    guard rest.count == 2 else { print("usage: ax choose <picker label> <item>"); exit(2) }
    var popup: AXUIElement?
    for window in windows where popup == nil {
        _ = walk(window) { element, role, _ in
            guard role == "AXPopUpButton" || role == "AXMenuButton", label(element).localizedCaseInsensitiveContains(rest[0]) else { return false }
            popup = element; return true
        }
    }
    guard let popup else { print("no picker labelled \(rest[0])"); exit(1) }
    AXUIElementPerformAction(popup, kAXPressAction as CFString)
    usleep(800_000)
    var picked = false
    // The open menu hangs off the pop-up or, on newer macOS, off the app itself.
    _ = walk(popup) { element, role, _ in
        guard role == "AXMenuItem", (attribute(element, kAXTitleAttribute) as String?) == rest[1] else { return false }
        picked = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success; return true
    }
    if !picked { _ = walk(root) { element, role, _ in
        guard role == "AXMenuItem", (attribute(element, kAXTitleAttribute) as String?) == rest[1] else { return false }
        picked = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success; return true
    } }
    if !picked { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap); CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap) }
    print(picked ? "chose \(rest[1])" : "no item \(rest[1])")
    exit(picked ? 0 : 1)
case "menuitem":
    // ax menuitem "<title>"  — presses an item of the app's own menu bar (for example "Check for Updates…").
    guard let title = args.dropFirst().first else { print("usage: ax menuitem <title>"); exit(2) }
    var done = false
    _ = walk(root) { element, role, _ in
        guard role == "AXMenuItem", (attribute(element, kAXTitleAttribute) as String?) == title else { return false }
        done = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success; return true
    }
    print(done ? "pressed menu item \(title)" : "no menu item \(title)")
    exit(done ? 0 : 1)
case "fill":
    // ax fill "<field label>" < file   — focuses the text field with that label and types the file's text
    // (keystrokes, so the app's own field and Save path are used; the text is never printed).
    guard let title = args.dropFirst().first else { print("usage: ax fill <label> < valuefile"); exit(2) }
    let value = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    var field: AXUIElement?
    for window in windows where field == nil {
        _ = walk(window) { element, role, _ in
            guard role == kAXTextFieldRole || role == "AXSecureTextField" else { return false }
            let text = [attribute(element, kAXTitleAttribute) as String?, attribute(element, kAXDescriptionAttribute) as String?,
                        attribute(element, "AXPlaceholderValue") as String?].compactMap { $0 }.joined(separator: " ")
            guard text.localizedCaseInsensitiveContains(title) else { return false }
            field = element
            return true
        }
    }
    guard let field else { print("no field labelled \(title)"); exit(1) }
    AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    usleep(300_000)
    let src = CGEventSource(stateID: .hidSystemState)
    for chunk in stride(from: 0, to: value.utf16.count, by: 16) {
        let units = Array(value.utf16)[chunk..<min(chunk + 16, value.utf16.count)]
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
            e?.flags = []
            units.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
            e?.post(tap: .cghidEventTap)
        }
        usleep(8_000)
    }
    print("filled \(title) (\(value.count) characters)")
case "set":
    // ax set "<field label>" "<text>"  — puts text in the field with that label without typing, so nothing lands in another app.
    let rest = Array(args.dropFirst())
    guard rest.count == 2 else { print("usage: ax set <label> <text>"); exit(2) }
    var done = false
    for window in windows where !done {
        done = walk(window) { element, role, _ in
            guard [kAXTextFieldRole, kAXTextAreaRole].contains(role) else { return false }
            let names = [attribute(element, kAXTitleAttribute) as String?, attribute(element, kAXDescriptionAttribute) as String?,
                         attribute(element, "AXPlaceholderValue") as String?].compactMap { $0 }
            guard names.contains(where: { $0.caseInsensitiveCompare(rest[0]) == .orderedSame }) else { return false }
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            return AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, rest[1] as CFString) == .success
        }
    }
    print(done ? "set \(rest[0])" : "no field labelled \(rest[0])")
    exit(done ? 0 : 1)
case "scroll-to":
    // ax scroll-to "<static text>"  — scrolls Hmunmawi's main scroll view so that text is near the top (AX only:
    // sets the vertical scroll bar value; no clicks or key events). Used to screenshot cards below the fold.
    guard let title = args.dropFirst().first else { print("usage: ax scroll-to <text> | ax open | ax escape | ax select <row>"); exit(2) }
    var target: AXUIElement?
    var area: AXUIElement?
    for window in windows where target == nil {
        _ = walk(window) { element, role, _ in
            if role == kAXScrollAreaRole as String, area == nil { area = element }
            if role == kAXStaticTextRole, label(element).localizedCaseInsensitiveContains(title) { target = element; return true }
            return false
        }
    }
    guard let target, let area else { print("no text \(title) or no scroll area"); exit(1) }
    func frame(_ e: AXUIElement) -> CGRect? {
        guard let p: AXValue = attribute(e, kAXPositionAttribute), let s: AXValue = attribute(e, kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p, .cgPoint, &pt); AXValueGetValue(s, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }
    guard let bar: AXUIElement = attribute(area, kAXVerticalScrollBarAttribute) else { print("no vertical scroll bar"); exit(1) }
    // Binary-search the bar value (0...1) until the target sits in the top part of the visible area.
    var lo = 0.0, hi = 1.0
    for _ in 0..<18 {
        let mid = (lo + hi) / 2
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: mid))
        usleep(120_000)
        guard let t = frame(target), let a = frame(area) else { break }
        let offset = t.minY - a.minY
        if offset > 80 { lo = mid } else if offset < 20 { hi = mid } else { break }
    }
    print("scrolled to \(title)")
case "open":
    // ax open  — one line for everything open on top of the main window: tooltip, sheet, card (it has a Close button), window.
    for window in windows {
        if (attribute(window, "AXIdentifier") as String?) != "main" { print("window \((attribute(window, kAXTitleAttribute) as String?) ?? "")") }
        _ = walk(window) { element, role, _ in
            if role == "AXPopover" { print("tooltip") }
            if role == kAXSheetRole { print("sheet") }
            if role == kAXButtonRole, label(element).components(separatedBy: " | ").contains("Close") { print("card") }
            return false
        }
    }
case "front":
    // ax front [pid]  — brings the copy (or the app with that pid) to the front and prints the pid that was in front before.
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
    let target = args.dropFirst().first.flatMap { pid_t($0) }.map(AXUIElementCreateApplication) ?? root
    AXUIElementSetAttributeValue(target, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
case "close-windows":
    // ax close-windows  — presses the red button of every window except the main one.
    for window in allWindows where (attribute(window, "AXIdentifier") as String?) != "main" {
        if let button: AXUIElement = attribute(window, kAXCloseButtonAttribute) { AXUIElementPerformAction(button, kAXPressAction as CFString) }
    }
case "escape":
    // ax escape  — sends the Escape key to this copy only, never to the app in front.
    for down in [true, false] {
        CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 53, keyDown: down)?.postToPid(app.processIdentifier)
    }
case "select":
    // ax select "<row>"  — selects the sidebar or list row with that text.
    guard let title = args.dropFirst().first else { print("usage: ax select <row>"); exit(2) }
    var selected = false
    for window in windows where !selected {
        _ = walk(window) { element, role, _ in
            guard role == kAXRowRole, walk(element, visit: { e, _, _ in label(e).components(separatedBy: " | ").contains(title) }) else { return false }
            selected = AXUIElementSetAttributeValue(element, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success
            return true
        }
    }
    print(selected ? "selected \(title)" : "no row \(title)")
    exit(selected ? 0 : 1)
default:
    print("usage: ax list | ax press <title> [nth] | ax fill <label> < file | ax scroll-to <text> | ax open | ax escape | ax select <row>")
}
