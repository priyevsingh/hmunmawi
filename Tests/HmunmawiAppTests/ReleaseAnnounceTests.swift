import Foundation
import Testing

/// scripts/release-announce.py and scripts/publish-release.sh: announcement rules must stay testable and valid bash.
@Suite struct ReleaseAnnounceTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func announcementDecisionSuitePasses() throws {
        let result = try run(["/usr/bin/python3", "Tests/test_release_announce.py"])
        #expect(result.status == 0, "python3 Tests/test_release_announce.py failed:\n\(result.output)")
    }

    @Test func publishReleaseScriptIsValidBash() throws {
        let result = try run(["/bin/bash", "-n", "scripts/publish-release.sh"])
        #expect(result.status == 0, "bash -n scripts/publish-release.sh failed:\n\(result.output)")
    }

    private func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.currentDirectoryURL = Self.root
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }
}
