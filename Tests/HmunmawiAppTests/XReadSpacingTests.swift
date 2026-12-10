import Foundation
import Testing
@testable import HmunmawiApp

@Suite struct XReadSpacingTests {
    @Test func anotherFreshFileMeansHmunmawiDoesNotOpenX() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let other = dir.appending(path: "native.json"); try Data("{}".utf8).write(to: other)
        let own = dir.appending(path: "x-file.json").path
        #expect(XSafariReader.freshOtherFile(path: other.path, ownFile: own) != nil)                       // written just now
        #expect(XSafariReader.freshOtherFile(path: other.path, ownFile: own, now: .now.addingTimeInterval(7 * 3600)) == nil)
        #expect(XSafariReader.freshOtherFile(path: own, ownFile: own) == nil)                              // its own file doesn't count
        #expect(XSafariReader.freshOtherFile(path: "", ownFile: own) == nil)
        #expect(XSafariReader.freshOtherFile(path: dir.appending(path: "missing.json").path, ownFile: own) == nil)
    }
}
