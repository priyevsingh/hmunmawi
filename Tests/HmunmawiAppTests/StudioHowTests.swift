import AppKit
import SwiftUI
import Testing
@testable import HmunmawiApp

@MainActor struct StudioHowTests {
    @Test func theCardDrawsForEveryWay() throws {
        for (name, key, channel) in [("site", false, "My channel" as String?), ("key", true, "My channel"), ("local", false, nil)] {
            let r = ImageRenderer(content: StudioHowCard(site: "Google Flow", withKey: key, channel: channel).padding(20).frame(width: 820).background(Color(white: 0.13)).environment(\.colorScheme, .dark))
            r.scale = 2
            let image = try #require(r.cgImage)
            if let dir = ProcessInfo.processInfo.environment["HM_HOW_PICTURES"] {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: "how-\(name).png"))
            }
        }
    }
}
