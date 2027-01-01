import AppKit
import SwiftUI
import Testing
@testable import HmunmawiApp

@MainActor struct StudioHowTests {
    @Test func theCardDrawsForEveryWay() throws {
        for (name, key, itself, channel) in [("site", false, false, "My channel" as String?), ("flow", false, true, "My channel"), ("key", true, false, "My channel"), ("local", false, false, nil)] {
            let r = ImageRenderer(content: StudioHowCard(site: "Google Flow", withKey: key, itself: itself, channel: channel).padding(20).frame(width: 820).background(Color(white: 0.13)).environment(\.colorScheme, .dark))
            r.scale = 2
            let image = try #require(r.cgImage)
            if let dir = ProcessInfo.processInfo.environment["HM_HOW_PICTURES"] {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: "how-\(name).png"))
            }
        }
    }
}
