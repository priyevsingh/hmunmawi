import AppKit

/// Closes the menu bar panel when one of Hmunmawi's own windows or sheets becomes key (or is clicked),
/// so a window-style `MenuBarExtra` never stays floating over the app it just opened.
///
/// `MenuBarPanel.open` already calls `dismiss()` when a control inside the panel opens a window. That
/// does not run when the main window is already open, when a sheet such as Outreach appears, or when
/// the window is brought forward from the Dock — and `.menuBarExtraStyle(.window)` does not dismiss
/// itself in those cases (unlike a regular menu).
enum MenuBarPanelDismissal {
    enum Role: Equatable, Sendable {
        /// The 16-point status item chrome. Never close it.
        case statusItem
        /// The MenuBarExtra panel or the shortcut-opened `PanelController` panel.
        case menuBarPanel
        /// The main window, Settings, About, or a sheet attached to one of them.
        case regular
        case other
    }

    /// AppKit facts about a window, so tests can classify without creating real windows.
    struct Record: Equatable, Sendable {
        var className: String
        var title: String
        var level: Int
        var width: CGFloat
        var height: CGFloat
        var isSheet: Bool
        var hasSheetParent: Bool
    }

    /// The MenuBarExtra panel is 340 points wide (see `MenuBarPanel`); allow a little chrome.
    static let panelWidth = 340 as CGFloat
    static let panelWidthSlack = 80 as CGFloat

    static func role(_ r: Record) -> Role {
        if r.className.contains("StatusBar") { return .statusItem }
        if r.title == "Hmunmawi panel" { return .menuBarPanel }
        if r.isSheet || r.hasSheetParent { return .regular }
        let status = Int(NSWindow.Level.statusBar.rawValue)
        let popUp = Int(NSWindow.Level.popUpMenu.rawValue)
        let isPanelLevel = r.level == status || r.level == popUp || r.level == Int(NSWindow.Level.floating.rawValue)
        let isPanelSize = abs(r.width - panelWidth) <= panelWidthSlack && r.height >= 100
        if isPanelLevel && isPanelSize { return .menuBarPanel }
        if r.level == Int(NSWindow.Level.normal.rawValue) { return .regular }
        return .other
    }

    static func record(of window: NSWindow) -> Record {
        Record(className: String(describing: type(of: window)),
               title: window.title,
               level: Int(window.level.rawValue),
               width: window.frame.width,
               height: window.frame.height,
               isSheet: window.isSheet,
               hasSheetParent: window.sheetParent != nil)
    }

    /// A regular app window or sheet coming forward should hide the panel.
    static func shouldDismissPanels(whenKey role: Role) -> Bool { role == .regular }

    @MainActor private static var started = false
    @MainActor private static var clickMonitor: Any?
    @MainActor private static let keyObserver = KeyObserver()

    @MainActor static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(keyObserver, selector: #selector(KeyObserver.windowBecameKey(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: nil)
        // didBecomeKey does not fire when the main window was already key and you click it (or a
        // control that opens a sheet after the click). A click in a regular window must also close
        // a leftover panel.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if let window = event.window, shouldDismissPanels(whenKey: role(record(of: window))) {
                closeOpenPanels()
            }
            return event
        }
    }

    @MainActor private final class KeyObserver: NSObject {
        @objc func windowBecameKey(_ note: Notification) {
            guard let window = note.object as? NSWindow else { return }
            if shouldDismissPanels(whenKey: role(record(of: window))) { closeOpenPanels() }
        }
    }

    @MainActor static func closeOpenPanels() {
        PanelController.shared.close()
        for window in NSApp.windows where role(record(of: window)) == .menuBarPanel && window.isVisible {
            window.orderOut(nil)
        }
    }
}
