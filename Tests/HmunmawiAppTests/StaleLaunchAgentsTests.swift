import Foundation
import Testing
@testable import HmunmawiApp

@Suite struct StaleLaunchAgentsTests {
    @Test func missingProgramIsDetectedAndCleanedWithoutTouchingHealthyAgents() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "stale-la-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let existing = root.appending(path: "ok.sh")
        try "#!/bin/sh\n".write(to: existing, atomically: true, encoding: .utf8)
        let missing = root.appending(path: "gone.sh")

        let stalePlist = root.appending(path: "io.github.priyevsingh.Hmunmawi.keychain-watch.plist")
        let healthyPlist = root.appending(path: "com.example.healthy.plist")
        try writeAgent(label: "io.github.priyevsingh.Hmunmawi.keychain-watch", program: missing.path, to: stalePlist)
        try writeAgent(label: "com.example.healthy", program: existing.path, to: healthyPlist)

        let found = StaleLaunchAgents.agentsWithMissingProgram(in: root)
        #expect(found.map(\.label) == ["io.github.priyevsingh.Hmunmawi.keychain-watch"])
        #expect(found.first?.program == missing.path)

        var booted: [String] = []
        let cleaned = StaleLaunchAgents.clean(found, domain: "gui/501", bootout: { domain, label in
            booted.append("\(domain)/\(label)")
        }, remove: { url in try FileManager.default.removeItem(at: url) })

        #expect(booted == ["gui/501/io.github.priyevsingh.Hmunmawi.keychain-watch"])
        #expect(cleaned == ["io.github.priyevsingh.Hmunmawi.keychain-watch"])
        #expect(!FileManager.default.fileExists(atPath: stalePlist.path))
        #expect(FileManager.default.fileExists(atPath: healthyPlist.path))
    }

    @Test func tildeInProgramArgumentsIsExpanded() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "stale-tilde-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let plist = root.appending(path: "tilde.plist")
        try writeAgent(label: "com.example.tilde", program: "~/definitely-not-a-real-hmunmawi-helper-7913.sh", to: plist)
        let found = StaleLaunchAgents.agentsWithMissingProgram(in: root)
        #expect(found.map(\.label) == ["com.example.tilde"])
        #expect(found.first?.program.hasPrefix("/") == true)
        #expect(!found.first!.program.contains("~"))
    }

    @Test func emptyDirectoryIsANoOp() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "stale-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(StaleLaunchAgents.agentsWithMissingProgram(in: root).isEmpty)
        #expect(StaleLaunchAgents.clean([]).isEmpty)
    }

    private func writeAgent(label: String, program: String, to url: URL) throws {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [program]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)
    }
}
