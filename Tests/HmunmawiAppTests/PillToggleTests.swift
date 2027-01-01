import AppKit
import SwiftUI
import Testing
@testable import HmunmawiApp

/// A chosen day has to look chosen, also where every button is a pill.
@MainActor struct PillToggleTests {
    private func picture(_ on: Bool) -> Data? {
        let r = ImageRenderer(content: Toggle("Tue", isOn: .constant(on)).toggleStyle(.pill).buttonStyle(.pill).padding(8).background(Color.black))
        r.scale = 2
        return r.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    @Test func onAndOffLookDifferent() throws {
        let on = try #require(picture(true)), off = try #require(picture(false))
        #expect(on != off)
        if let dir = ProcessInfo.processInfo.environment["HM_PILL_PICTURES"] {
            try on.write(to: URL(fileURLWithPath: dir).appending(path: "pill-on.png"))
            try off.write(to: URL(fileURLWithPath: dir).appending(path: "pill-off.png"))
        }
    }
}
