import Foundation
import HmunmawiCore

/// Zoho Mail through Claude Code's Zoho Mail MCP connection instead of a Safari tab (`zoho_mcp.py`: one short
/// headless Claude Code run per read or send, only the Zoho tools allowed, data taken from the raw tool results, a send
/// checked against the approved text before it happens). Zoho's MCP server answers only the login Claude Code holds,
/// so this needs Claude Code with a Zoho Mail MCP server (`claude mcp add`, signed in once).
///
/// The Safari login stays as the fallback: it is used only while Claude is paused at its session or weekly limit (the
/// AI pause policy), when a run hits a usage limit, or when the Zoho connection needs signing in again.
@MainActor
enum ZohoMCP {
    /// The server's name in Claude Code's config.
    nonisolated static let serverName = "zoho-mail"
    /// How often the reply watch reads mail this way: each read is one small Claude run.
    static let readInterval: TimeInterval = 30 * 60

    struct Failure: Error, Sendable {
        /// paused | limit | not_connected | no_claude | failed | blocked (nothing sent) | unknown (a send may have gone out)
        let kind: String
        let reason: String
        /// Worth falling back to the Safari login: everything except a send whose outcome is unknown.
        var allowsFallback: Bool { kind != "unknown" }
    }

    /// True when Claude Code on this Mac has the Zoho Mail MCP server (a quick file check, no Claude run).
    nonisolated static var isConnected: Bool {
        let owner = OwnerConfig.current
        var files = [URL.homeDirectory.appending(path: ".claude.json", directoryHint: .notDirectory)]
        if let dir = owner.claudeConfigURL { files.insert(dir.appending(path: ".claude.json", directoryHint: .notDirectory), at: 0) }
        for f in files {
            guard let data = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = obj["mcpServers"] as? [String: Any], servers[serverName] != nil else { continue }
            return true
        }
        return false
    }

    /// The hub's own copy when the owner's workspace has one (the Mac mail job uses the same file), else the app's.
    static var scriptURL: URL? {
        if let hub = OwnerConfig.current.hubURL?.appending(path: "scripts/zoho_mcp.py", directoryHint: .notDirectory),
           FileManager.default.fileExists(atPath: hub.path) { return hub }
        return Bundle.module.url(forResource: "zoho_mcp", withExtension: "py")
            ?? Bundle.main.url(forResource: "zoho_mcp", withExtension: "py")
    }

    /// Nil when Claude may run now, else why not (the AI pause policy: session or weekly limit, or a manual pause).
    static func pauseReason() async -> String? {
        await AIPolicyService.shared.checkAvailability(account: "team") ? nil
            : "Claude is paused (session or weekly limit), so Zoho Mail goes through your Safari login for now."
    }

    /// The newest messages of every Zoho folder as reply-watch rows, with the text of up to 10 outreach messages not
    /// read before. Messages stay unread.
    static func readRows(matching: @escaping @Sendable (MailRow) -> Bool, ownList: [String]) async -> Result<[MailRow], Failure> {
        if let why = await pauseReason() { return .failure(Failure(kind: "paused", reason: why)) }
        let listed = await run(["list", "--limit", "60"])
        guard case .success(let obj) = listed else { if case .failure(let f) = listed { return .failure(f) }; return .failure(Failure(kind: "failed", reason: "")) }
        let messages = obj["messages"] as? [[String: Any]] ?? []
        var rows: [MailRow] = messages.compactMap { m in
            guard let id = m["id"] as? String, ZohoSafariReader.isValidMessageID(id) else { return nil }
            let from = String((m["from"] as? String ?? "").prefix(200))
            let folder = ZohoSafariReader.normalizeFolder(m["folder"] as? String ?? "", from: from, ownList: ownList)
            let ms = (m["received_ms"] as? NSNumber)?.int64Value
            return MailRow(id: "zoho-\(id)", from: from, subject: String((m["subject"] as? String ?? "").prefix(300)),
                           folder: folder, sentMs: ms, messageID: "zoho-\(id)", inReplyTo: nil)
        }
        // Text only for their replies to your outreach (never your own mail), each message once.
        let done = Set(UserDefaults.standard.stringArray(forKey: textIDsKey) ?? [])
        let wanted = rows.filter { $0.folder == "INBOX" && !ReplyMatch.isOwn($0.from, own: ownList) && matching($0) && !done.contains($0.id) }
            .prefix(10).map { String($0.id.dropFirst("zoho-".count)) }
        if !wanted.isEmpty, case .success(let t) = await run(["texts"] + wanted), let texts = t["texts"] as? [String: [String: Any]] {
            var read: [String] = []
            for (i, row) in rows.enumerated() {
                let id = String(row.id.dropFirst("zoho-".count))
                guard let got = texts[id], let html = got["html"] as? String else { continue }
                let clean = MailBodyText.clean(ZohoSafariReader.extractZohoBody(html))
                if !clean.isEmpty { rows[i].text = clean }
                let irt = (got["in_reply_to"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                if !irt.isEmpty { rows[i].inReplyTo = irt }
                read.append(row.id)
            }
            UserDefaults.standard.set(Array((Array(done) + read).suffix(400)), forKey: textIDsKey)
        }
        return .success(rows)
    }

    static let textIDsKey = "HMZohoMCPTextRead"

    /// Sends one approved plain-text mail. Returns Zoho's message id.
    static func send(to: String, subject: String, body: String, from: String, inReplyTo: String?) async -> Result<String, Failure> {
        if let why = await pauseReason() { return .failure(Failure(kind: "paused", reason: why)) }
        let file = FileManager.default.temporaryDirectory.appending(path: "hm-zoho-\(UUID().uuidString).txt", directoryHint: .notDirectory)
        do {
            try Data(body.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { return .failure(Failure(kind: "failed", reason: "Couldn't prepare the mail: \(error.localizedDescription)")) }
        defer { try? FileManager.default.removeItem(at: file) }
        var args = ["send", "--to", to, "--subject", subject, "--body-file", file.path, "--from", from]
        if let inReplyTo, !inReplyTo.isEmpty { args += ["--in-reply-to", inReplyTo] }
        switch await run(args, timeout: 240) {
        case .success(let obj): return .success(obj["message_id"] as? String ?? "")
        case .failure(let f): return .failure(f)
        }
    }

    /// Runs the script; its JSON answer on success, or the failure it names.
    static func run(_ args: [String], timeout: TimeInterval = 300) async -> Result<[String: Any], Failure> {
        guard let script = scriptURL else { return .failure(Failure(kind: "failed", reason: "zoho_mcp.py is missing from this copy of Hmunmawi.")) }
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        if let dir = OwnerConfig.current.claudeConfigURL { env["ZOHO_MCP_CONFIG_DIR"] = dir.path }
        env["ZOHO_MCP_SERVER"] = serverName
        let (code, out) = await Task.detached(priority: .utility) { () -> (Int32, String) in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [script.path] + args
            proc.environment = env
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            proc.standardInput = FileHandle.nullDevice
            do { try proc.run() } catch { return (-1, "") }
            let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            killer.cancel()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        }.value
        let line = out.split(separator: "\n").last.map(String.init) ?? ""
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            return .failure(Failure(kind: code == -1 ? "no_claude" : "failed",
                                    reason: code == -1 ? "Couldn't start /usr/bin/python3." : "The Zoho Mail run gave no answer (exit \(code))."))
        }
        if obj["ok"] as? Bool == true { return .success(obj) }
        return .failure(Failure(kind: obj["kind"] as? String ?? "failed", reason: obj["reason"] as? String ?? "Zoho Mail through Claude failed."))
    }
}
