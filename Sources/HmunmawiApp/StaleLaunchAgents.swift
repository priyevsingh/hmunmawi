import Foundation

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
