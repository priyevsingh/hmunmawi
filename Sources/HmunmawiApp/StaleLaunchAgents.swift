import Foundation
import HmunmawiCore
import ServiceManagement
import Synchronization

/// Public-binary launch cleanup: any user LaunchAgent whose program is no longer on disk
/// is booted out and its leftover plist is removed, so a missing helper (for example a
/// previous build's keychain watcher) cannot fail at every login.
enum StaleLaunchAgents {
    struct Agent: Equatable, Sendable {
        var label: String
        var program: String
        var plist: URL
    }

    /// The executable launchd will try to run: Program, or the first ProgramArguments entry.
    static func program(from plist: [String: Any]) -> String? {
        if let args = plist["ProgramArguments"] as? [String], let first = args.first, !first.isEmpty {
            return (first as NSString).expandingTildeInPath
        }
        if let path = plist["Program"] as? String, !path.isEmpty {
            return (path as NSString).expandingTildeInPath
        }
        return nil
    }

    static func agentsWithMissingProgram(in directory: URL, fileManager: FileManager = .default) -> [Agent] {
        let files = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var out: [Agent] = []
        for file in files where file.pathExtension == "plist" {
            guard let data = try? Data(contentsOf: file),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = plist["Label"] as? String, !label.isEmpty,
                  let program = program(from: plist)
            else { continue }
            if !fileManager.fileExists(atPath: program) {
                out.append(Agent(label: label, program: program, plist: file))
            }
        }
        return out.sorted { $0.label < $1.label }
    }

    /// Boots the agent out of the user launchd domain, then removes the leftover plist.
    /// Returns the labels whose plists were removed.
    @discardableResult
    static func clean(
        _ agents: [Agent],
        domain: String = "gui/\(getuid())",
        bootout: (String, String) -> Void = { domain, label in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["bootout", "\(domain)/\(label)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            _ = try? process.run()
            process.waitUntilExit()
        },
        remove: (URL) throws -> Void = { url in try FileManager.default.removeItem(at: url) }
    ) -> [String] {
        var removed: [String] = []
        for agent in agents {
            bootout(domain, agent.label)
            do {
                try remove(agent.plist)
                removed.append(agent.label)
            } catch {
                // Booted out already; the leftover plist is retried on the next launch.
            }
        }
        return removed
    }

    /// Scan `~/Library/LaunchAgents` and clean any whose program is missing. Safe to call at every launch.
    @discardableResult
    static func cleanUserAgentsIfNeeded() -> [String] {
        let directory = URL.homeDirectory.appending(path: "Library/LaunchAgents")
        let stale = agentsWithMissingProgram(in: directory)
        guard !stale.isEmpty else { return [] }
        return clean(stale)
    }
}

/// Self-heals Hmunmawi's ServiceManagement login agent (`io.github.priyevsingh.Hmunmawi.agent`)
/// when macOS Background Task Management (`launchd` / AMFI) leaves a stale LWCR after an OS
/// upgrade, certificate change, or in-place update (`needs LWCR update`, `EX_CONFIG`, or build drift).
enum LoginAgentRepair {
    static let bundleID = "io.github.priyevsingh.Hmunmawi"
    static let agentPlist = "io.github.priyevsingh.Hmunmawi.agent.plist"
    static let agentLabel = "io.github.priyevsingh.Hmunmawi.agent"

    private static let ranThisSession = Mutex(false)

    struct LaunchctlStatus: Equatable, Sendable {
        var needsLWCRUpdate: Bool = false
        var spawnFailed: Bool = false
        var exConfig: Bool = false
        var parentBundleVersion: String? = nil
    }

    struct Outcome: Equatable, Sendable {
        var repaired: Bool
        var reason: String
    }

    static func parseLaunchctlPrint(_ output: String) -> LaunchctlStatus {
        var status = LaunchctlStatus()
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = line.lowercased()
            if lower.contains("needs lwcr update") {
                status.needsLWCRUpdate = true
            }
            if lower.hasPrefix("job state") && lower.contains("spawn failed") {
                status.spawnFailed = true
            }
            if lower.hasPrefix("last exit code") && (lower.contains("= 78") || lower.contains("ex_config")) {
                status.exConfig = true
            }
            if lower.hasPrefix("parent bundle version"), let eq = line.firstIndex(of: "=") {
                let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { status.parentBundleVersion = value }
            }
        }
        return status
    }

    static func repairReason(statusOutput: String, currentBuildVersion: String?) -> String? {
        guard !statusOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let s = parseLaunchctlPrint(statusOutput)
        var reasons: [String] = []
        if s.needsLWCRUpdate { reasons.append("needs LWCR update") }
        if s.spawnFailed { reasons.append("spawn failed") }
        if s.exConfig { reasons.append("EX_CONFIG") }
        if let expected = currentBuildVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expected.isEmpty,
           let actual = s.parentBundleVersion,
           actual != expected {
            reasons.append("build drift \(actual) != \(expected)")
        }
        return reasons.isEmpty ? nil : reasons.joined(separator: ", ")
    }

    static func needsRepair(statusOutput: String, currentBuildVersion: String?) -> Bool {
        repairReason(statusOutput: statusOutput, currentBuildVersion: currentBuildVersion) != nil
    }

    static func shouldRunInCurrentProcess(
        bundleURL: URL = Bundle.main.bundleURL,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        isTest: Bool = TestProfile.name != nil || TestProfile.runningUnitTests
    ) -> Bool {
        guard !isTest, bundleURL.pathExtension == "app", bundleIdentifier == bundleID else { return false }
        let path = bundleURL.standardizedFileURL.path
        let forbiddenSegments = ["/.build/", "/DerivedData/", "/.Trash/"]
        if forbiddenSegments.contains(where: { path.contains($0) }) { return false }
        if path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/") { return false }
        return true
    }

    /// Reads `launchctl print` safely by draining pipe output before waiting for exit (avoids pipe buffer deadlock).
    private static func runLaunchctl(_ arguments: [String]) -> (exitCode: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (127, "")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Inspects `io.github.priyevsingh.Hmunmawi.agent` and refreshes its `SMAppService` registration when stale or broken.
    /// Injectable parameters keep unit tests fast and isolated from live `launchd`.
    static func repairIfNeeded(
        ignoreOnceGuard: Bool = false,
        claimSessionRun: @Sendable () -> Bool = {
            ranThisSession.withLock { ran in
                if ran { return false }
                ran = true
                return true
            }
        },
        settleDelay: Duration = .seconds(2),
        currentBuildVersion: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
        processEligible: Bool = shouldRunInCurrentProcess(),
        isAgentEnabled: @Sendable () -> Bool = { SMAppService.agent(plistName: agentPlist).status == .enabled },
        inspectLaunchd: @Sendable () -> (exitCode: Int32, output: String) = {
            runLaunchctl(["print", "gui/\(getuid())/\(agentLabel)"])
        },
        unregister: @Sendable () async -> Void = {
            try? await SMAppService.agent(plistName: agentPlist).unregister()
        },
        bootoutIfLoaded: @Sendable () -> Void = {
            let check = runLaunchctl(["print", "gui/\(getuid())/\(agentLabel)"])
            if check.exitCode == 0 {
                _ = runLaunchctl(["bootout", "gui/\(getuid())/\(agentLabel)"])
            }
        },
        register: @Sendable () -> Bool = {
            let svc = SMAppService.agent(plistName: agentPlist)
            do {
                try svc.register()
                return svc.status == .enabled
            } catch {
                return false
            }
        },
        pause: @Sendable (Duration) async -> Void = { d in
            try? await Task.sleep(for: d)
        }
    ) async -> Outcome? {
        guard processEligible else { return nil }
        if !ignoreOnceGuard, !claimSessionRun() { return nil }
        if settleDelay > .zero {
            await pause(settleDelay)
        }
        guard isAgentEnabled() else { return nil }
        let inspected = inspectLaunchd()
        guard inspected.exitCode == 0,
              let reason = repairReason(statusOutput: inspected.output, currentBuildVersion: currentBuildVersion)
        else { return nil }

        await unregister()
        await pause(.milliseconds(400))
        bootoutIfLoaded()
        await pause(.milliseconds(400))
        let ok = register()
        return Outcome(repaired: ok, reason: reason)
    }
}
