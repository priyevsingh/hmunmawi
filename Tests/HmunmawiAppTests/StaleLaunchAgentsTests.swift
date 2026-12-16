import Foundation
import Synchronization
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

    @Test func loginAgentPrintParserDetectsStaleLWCRAndHealthyStates() {
        let broken = """
        gui/501/io.github.priyevsingh.Hmunmawi.agent = {
            parent bundle version = 220
            last exit code = 78: EX_CONFIG
            job state = spawn failed
            properties = partial import | runatload | resolve program | needs LWCR update | has LWCR
        }
        """
        let brokenReason = LoginAgentRepair.repairReason(statusOutput: broken, currentBuildVersion: "220")
        #expect(brokenReason?.contains("needs LWCR update") == true)
        #expect(brokenReason?.contains("spawn failed") == true)
        #expect(brokenReason?.contains("EX_CONFIG") == true)

        let healthySameBuild = """
        gui/501/io.github.priyevsingh.Hmunmawi.agent = {
            parent bundle version = 221
            last exit code = 0
            job state = running
            properties = runatload | resolve program | has LWCR
        }
        """
        #expect(LoginAgentRepair.repairReason(statusOutput: healthySameBuild, currentBuildVersion: "221") == nil)

        let buildDrift = LoginAgentRepair.repairReason(statusOutput: healthySameBuild, currentBuildVersion: "222")
        #expect(buildDrift == "build drift 221 != 222")

        #expect(LoginAgentRepair.repairReason(statusOutput: "", currentBuildVersion: "221") == nil)
    }

    @Test func loginAgentProcessGuardRejectsTestsAndStagingPaths() {
        #expect(!LoginAgentRepair.shouldRunInCurrentProcess(
            bundleURL: URL(fileURLWithPath: "/Applications/Hmunmawi.app"),
            bundleIdentifier: "io.github.priyevsingh.Hmunmawi",
            isTest: true
        ))
        #expect(!LoginAgentRepair.shouldRunInCurrentProcess(
            bundleURL: URL(fileURLWithPath: "/Users/dev/hmunmawi/.build/release/Hmunmawi.app"),
            bundleIdentifier: "io.github.priyevsingh.Hmunmawi",
            isTest: false
        ))
        #expect(!LoginAgentRepair.shouldRunInCurrentProcess(
            bundleURL: URL(fileURLWithPath: "/tmp/Hmunmawi.app"),
            bundleIdentifier: "io.github.priyevsingh.Hmunmawi",
            isTest: false
        ))
        #expect(!LoginAgentRepair.shouldRunInCurrentProcess(
            bundleURL: URL(fileURLWithPath: "/Applications/HmunmawiTest.app"),
            bundleIdentifier: "io.github.priyevsingh.Hmunmawi.freshtest",
            isTest: false
        ))
        #expect(LoginAgentRepair.shouldRunInCurrentProcess(
            bundleURL: URL(fileURLWithPath: "/Applications/Hmunmawi.app"),
            bundleIdentifier: "io.github.priyevsingh.Hmunmawi",
            isTest: false
        ))
    }

    @Test func loginAgentRepairRespectsDisabledUserPreferenceAndOnceGuard() async {
        let steps = Mutex<[String]>([])
        let disabledResult = await LoginAgentRepair.repairIfNeeded(
            ignoreOnceGuard: true,
            settleDelay: .zero,
            currentBuildVersion: "221",
            processEligible: true,
            isAgentEnabled: { false },
            inspectLaunchd: { steps.withLock { $0.append("inspect") }; return (0, "needs LWCR update") },
            unregister: { steps.withLock { $0.append("unregister") } },
            bootoutIfLoaded: { steps.withLock { $0.append("bootout") } },
            register: { steps.withLock { $0.append("register") }; return true },
            pause: { _ in }
        )
        #expect(disabledResult == nil)
        #expect(steps.withLock { $0 }.isEmpty)

        let sessionClaimed = Mutex(false)
        let claim: @Sendable () -> Bool = {
            sessionClaimed.withLock { claimed in
                if claimed { return false }
                claimed = true
                return true
            }
        }
        let repaired = await LoginAgentRepair.repairIfNeeded(
            claimSessionRun: claim,
            settleDelay: .zero,
            currentBuildVersion: "221",
            processEligible: true,
            isAgentEnabled: { true },
            inspectLaunchd: {
                steps.withLock { $0.append("inspect") }
                return (0, "parent bundle version = 220\nlast exit code = 78: EX_CONFIG\nproperties = needs LWCR update")
            },
            unregister: { steps.withLock { $0.append("unregister") } },
            bootoutIfLoaded: { steps.withLock { $0.append("bootout") } },
            register: { steps.withLock { $0.append("register") }; return true },
            pause: { _ in }
        )
        #expect(repaired?.repaired == true)
        #expect(steps.withLock { $0 } == ["inspect", "unregister", "bootout", "register"])

        // Second call in same session must be a strict no-op.
        let second = await LoginAgentRepair.repairIfNeeded(
            claimSessionRun: claim,
            settleDelay: .zero,
            currentBuildVersion: "221",
            processEligible: true,
            isAgentEnabled: { true },
            inspectLaunchd: {
                steps.withLock { $0.append("inspect2") }
                return (0, "needs LWCR update")
            },
            unregister: {},
            bootoutIfLoaded: {},
            register: { true },
            pause: { _ in }
        )
        #expect(second == nil)
        #expect(steps.withLock { $0 } == ["inspect", "unregister", "bootout", "register"])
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
