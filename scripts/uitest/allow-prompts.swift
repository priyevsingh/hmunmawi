// Developer helper for your own Mac: every fresh build of Hmunmawi is a "new" app to macOS, so it asks again for
// the permissions you already gave. This presses Allow on those prompts for you after a rebuild. It only touches
// prompts whose text names Hmunmawi; never password or Keychain prompts, never other apps. Needs Accessibility
// permission for the Terminal you run it from. macOS sometimes ignores the first press, so it tries up to 4 times.
//
// Run:  swift scripts/uitest/allow-prompts.swift           Exit 0 = none left, 1 = one still waiting.
//       swift scripts/uitest/allow-prompts.swift --quit    Ask the running app to quit and, if the
//         "Quit Hmunmawi?" routines-stop confirmation is up, press Quit via Accessibility (same path as Allow).
//         Exit 0 = the app is gone (or was not running), 1 = still running. Use this for a coordinating install
//         so the owner never has to click the dialog. Do not wait on `osascript … quit`: that blocks until the
//         dialog is dismissed and then times out.
import AppKit
import ApplicationServices

func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? {
    var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
}
func text(_ e: AXUIElement, _ d: Int = 0) -> String {
    guard d < 8 else { return "" }
    var s = (attr(e, kAXValueAttribute) as? String).map { $0 + " " } ?? ""
    s += (attr(e, kAXTitleAttribute) as? String).map { $0 + " " } ?? ""
    for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { s += text(c, d + 1) }
    return s
}
func buttonNamed(_ e: AXUIElement, _ title: String, _ d: Int = 0) -> AXUIElement? {
    guard d < 8 else { return nil }
    if (attr(e, kAXRoleAttribute) as? String) == "AXButton", (attr(e, kAXTitleAttribute) as? String) == title { return e }
    for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
        if let b = buttonNamed(c, title, d + 1) { return b }
    }
    return nil
}
func allowButton(_ e: AXUIElement, _ d: Int = 0) -> AXUIElement? { buttonNamed(e, "Allow", d) }

/// Hmunmawi's prompts that are waiting now: (description, Allow button).
func waiting() -> [(String, AXUIElement)] {
    var out: [(String, AXUIElement)] = []
    for app in NSWorkspace.shared.runningApplications where ["com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent"].contains(app.bundleIdentifier ?? "") {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        for w in (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
            let t = text(w)
            guard t.contains("Hmunmawi"), let b = allowButton(w) else { continue }
            out.append((t.trimmingCharacters(in: .whitespaces), b))
        }
    }
    return out
}

func hmunmawiApp() -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first {
        let id = $0.bundleIdentifier ?? ""
        return id == "io.github.priyevsingh.Hmunmawi" || (id.hasPrefix("io.github.priyevsingh.Hmunmawi") && $0.localizedName == "Hmunmawi")
            || ($0.localizedName == "Hmunmawi" && ($0.executableURL?.path.contains("/Hmunmawi.app/") ?? false))
    }
}

/// The "Quit Hmunmawi?" confirmation that appears when routines are running (not a TCC Allow prompt).
func quitConfirmButton(for app: NSRunningApplication) -> (String, AXUIElement)? {
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    for w in (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
        let t = text(w)
        let isQuit = t.contains("Quit Hmunmawi") || (t.contains("routine") && t.contains("stop until"))
        guard isQuit, let b = buttonNamed(w, "Quit") else { continue }
        return (t.trimmingCharacters(in: .whitespacesAndNewlines), b)
    }
    return nil
}

func confirmQuit() {
    if !AXIsProcessTrusted() {
        fputs("allow-prompts --quit: this process needs Accessibility permission (the same one allow-prompts uses).\n", stderr)
        exit(1)
    }
    guard let app = hmunmawiApp() else {
        print("Hmunmawi is not running.")
        exit(0)
    }
    _ = app.terminate()
    let deadline = Date().addingTimeInterval(20)
    var pressed = false
    while Date() < deadline {
        if !app.isTerminated, let (t, b) = quitConfirmButton(for: app) {
            print("Quit (confirm): \(t.prefix(90))")
            let err = AXUIElementPerformAction(b, kAXPressAction as CFString)
            if err == .success { pressed = true }
            else { fputs("allow-prompts --quit: AX press failed (\(err.rawValue))\n", stderr) }
        }
        if app.isTerminated || NSRunningApplication(processIdentifier: app.processIdentifier) == nil {
            print(pressed ? "Quit." : "Quit (no confirmation needed).")
            exit(0)
        }
        Thread.sleep(forTimeInterval: 0.25)
    }
    fputs("allow-prompts --quit: Hmunmawi is still running.\n", stderr)
    exit(1)
}

if CommandLine.arguments.contains("--quit") {
    confirmQuit()
}

for attempt in 1...4 {
    let now = waiting()
    if now.isEmpty { print(attempt == 1 ? "No prompt waiting." : "Allowed."); exit(0) }
    for (t, b) in now { print("Allow (try \(attempt)): \(t.prefix(90))"); _ = AXUIElementPerformAction(b, kAXPressAction as CFString) }
    Thread.sleep(forTimeInterval: 1.5)
}
let left = waiting()
if left.isEmpty { print("Allowed."); exit(0) }
print("Still waiting for the owner: \(left.map { $0.0.prefix(90) }.joined(separator: "; "))"); exit(1)
