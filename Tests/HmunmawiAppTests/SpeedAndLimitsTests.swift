import AppKit
import Foundation
import SwiftUI
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

@MainActor @Observable private final class CardSize { var height: CGFloat = 40 }

@MainActor
@Suite struct SpeedAndLimitsTests {
    private struct Card: View {
        let size: CardSize
        var body: some View { Color.red.frame(height: size.height) }
    }
    private struct Page<L: Layout>: View {
        let layout: L, size: CardSize
        var body: some View {
            layout {
                EqualRowsGrid(minWidth: 40, spacing: 0) { Card(size: size) }
                Color.blue.frame(height: 20)
            }.frame(width: 400)
        }
    }

    /// Remembered card sizes must never outlive the card's own change (a card that opens would be cut off). A plain
    /// stack beside it proves the test itself sees changes.
    @Test func aCardThatGrowsIsMeasuredAgain() async throws {
        let size = CardSize()
        let grid = NSHostingController(rootView: Page(layout: EqualRowsGrid(minWidth: 100, spacing: 10), size: size))
        let stack = NSHostingController(rootView: Page(layout: VStackLayout(spacing: 0), size: size))
        func height<V: View>(_ c: NSHostingController<V>) -> CGFloat { c.sizeThatFits(in: CGSize(width: 400, height: 10_000)).height }
        for h in [40.0, 120, 60] {
            size.height = h
            // Other tests share the main thread: wait until the plain stack has the change, then the grid must have it too.
            for _ in 0..<50 { try await Task.sleep(for: .milliseconds(100)); if abs(height(stack) - h - 20) < 0.5 { break } }
            #expect(abs(height(stack) - h - 20) < 0.5)
            #expect(abs(height(grid) - h) < 0.5)
        }
    }

    @Test func aScriptThatHangsIsStopped() async throws {
        func run(_ script: String) throws -> Process {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script]; try p.run(); return p
        }
        let slow = try run("exec sleep 60"), started = Date.now
        #expect(await AppModel.finished(slow, within: 0.5) == false)
        // Stopped, not finished by itself after its 60 s. A busy test machine may need many seconds for this.
        #expect(!slow.isRunning && Date.now.timeIntervalSince(started) < 55)
        #expect(await AppModel.finished(try run("exit 0"), within: 5))
        #expect(await AppModel.finished(try run("exit 3"), within: 5) == false)
    }

    /// The log is checked in pages: a break is found on any page, also right at a page's edge.
    @Test func aBreakInALongLogIsFound() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hm-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appending(path: "a.sqlite").path
        let store = try Store(path: path)
        for i in 0..<5_050 { try await store.appendAudit(actor: "t", action: "n", subject: "\(i)") }
        #expect(try await store.firstBrokenAuditEntry() == nil)
        for id in [5_001, 5_000, 17] as [Int64] {
            let db = try SQLiteConnection(path: path)
            try db.execute("UPDATE audit SET subject = 'changed' WHERE id = ?", [.integer(id)])
            #expect(try await store.firstBrokenAuditEntry() == id)
        }
    }
}
