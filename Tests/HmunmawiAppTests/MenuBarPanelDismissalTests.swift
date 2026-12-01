import AppKit
import Testing
@testable import HmunmawiApp

@Suite struct MenuBarPanelDismissalTests {
    typealias Record = MenuBarPanelDismissal.Record

    func record(className: String = "NSPanel", title: String = "", level: Int, width: CGFloat, height: CGFloat,
                isSheet: Bool = false, hasSheetParent: Bool = false) -> Record {
        Record(className: className, title: title, level: level, width: width, height: height,
               isSheet: isSheet, hasSheetParent: hasSheetParent)
    }

    let status = Int(NSWindow.Level.statusBar.rawValue)
    let popUp = Int(NSWindow.Level.popUpMenu.rawValue)
    let floating = Int(NSWindow.Level.floating.rawValue)
    let normal = Int(NSWindow.Level.normal.rawValue)

    @Test func statusItemChromeIsNeverAPanel() {
        let r = record(className: "NSStatusBarWindow", level: status, width: 30, height: 24)
        #expect(MenuBarPanelDismissal.role(r) == .statusItem)
        #expect(!MenuBarPanelDismissal.shouldDismissPanels(whenKey: .statusItem))
    }

    @Test func shortcutPanelIsIdentifiedByTitle() {
        let r = record(title: "Hmunmawi panel", level: status, width: 340, height: 560)
        #expect(MenuBarPanelDismissal.role(r) == .menuBarPanel)
    }

    @Test func menuBarExtraWindowAtPopUpLevelIsAPanel() {
        // The window-style MenuBarExtra we observed is 340×587 at CG layer 101 (popUpMenu).
        let r = record(level: popUp, width: 340, height: 587)
        #expect(MenuBarPanelDismissal.role(r) == .menuBarPanel)
    }

    @Test func floatingPanelOfTheSameSizeIsAPanel() {
        let r = record(level: floating, width: 340, height: 400)
        #expect(MenuBarPanelDismissal.role(r) == .menuBarPanel)
    }

    @Test func aWideMenuBarStripIsNotThePanel() {
        let r = record(className: "NSWindow", level: normal, width: 1512, height: 33)
        #expect(MenuBarPanelDismissal.role(r) == .regular)
    }

    @Test func mainWindowAndSheetsAreRegular() {
        #expect(MenuBarPanelDismissal.role(record(className: "NSWindow", title: "Log – Tuesday, 1 December",
                                                   level: normal, width: 1291, height: 903)) == .regular)
        #expect(MenuBarPanelDismissal.role(record(level: normal, width: 660, height: 572, isSheet: true)) == .regular)
        #expect(MenuBarPanelDismissal.role(record(level: normal, width: 660, height: 572, hasSheetParent: true)) == .regular)
        #expect(MenuBarPanelDismissal.shouldDismissPanels(whenKey: .regular))
        #expect(!MenuBarPanelDismissal.shouldDismissPanels(whenKey: .menuBarPanel))
        #expect(!MenuBarPanelDismissal.shouldDismissPanels(whenKey: .other))
    }

    @Test func connectionsLabelNamesEveryConnection() {
        let names = ["App Store Connect", "X", "YouTube"]
        #expect(MenuBarPanel.connectionsSummaryLabel(names: names)
                == "All 3 connections working: App Store Connect, X, YouTube")
    }
}
