import Foundation
import Darwin
import HmunmawiCore

/// The one way Hmunmawi uses a Safari tab on its own (X unfollows and numbers, the Zoho reader, Payouts, Offer codes, Studio on Google Flow).
///
/// 1. A job that needs a page opens its OWN new tab, does its work and closes it, whatever happened. It never depends
///    on a tab already being open.
/// 2. Every tab Hmunmawi opens is closed when the job ends (also on errors), so your Safari never fills up. Your own
///    tabs are never closed, and are only asked for their tag name on a few known hosts.
///
/// How: ONE lock file (`safari.lock` in Hmunmawi's folder, the same file the owner's scripts use) is held while a job has
/// a tab open, so two jobs never change Safari's tab list at the same moment. The tab is opened, waited for and tagged
/// (`window.name = "hm-auto:app:<job>:<epoch>:<rand>"`) inside ONE AppleScript call that holds the tab reference and
/// closes it if the page never loads; afterwards the tab is found by its tag, never by its position. At the start of
/// every session, tabs that carry one of our tags (or an older mark) and are over two minutes old are closed: leftovers
/// of a run that was killed.
enum SafariAuto {
    static let tagPrefix = "hm-auto:"
    static let legacyMarks = ["hmwatch", "etm-uf-", "hm-uf-", "etm-auto"]
    /// Pages automation opens. A sweep only looks at tabs on these hosts.
    static let sweepHosts = ["x.com", "mail.zoho.", "platform.claude.com", "accounts.google.com", "appstoreconnect.apple.com", "flow.google.com"]
    static let leftoverAfter: TimeInterval = 120

    enum Failure: Error, Equatable { case busy, noTab, script(String) }

    // MARK: Tags (pure)

    static func newTag(job: String, now: Date = .now) -> String {
        let clean = String(job.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }.prefix(24))
        return "\(tagPrefix)app:\(clean.isEmpty ? "job" : clean):\(Int(now.timeIntervalSince1970)):\(Int.random(in: 1000...9999))"
    }

    /// Seconds since the tag was made, nil when it has no time.
    static func tagAge(_ name: String, now: Date = .now) -> TimeInterval? {
        let parts = name.split(separator: ":", omittingEmptySubsequences: false)
        guard name.hasPrefix(tagPrefix), parts.count >= 5, let t = TimeInterval(parts[parts.count - 2]) else { return nil }
        return now.timeIntervalSince1970 - t
    }

    /// An old tag of ours or a legacy mark: safe to close. A fresh tag belongs to a session that is still working.
    static func isLeftover(_ name: String, now: Date = .now) -> Bool {
        if legacyMarks.contains(where: { name == $0 || name.hasPrefix($0) }) { return true }
        guard name.hasPrefix(tagPrefix) else { return false }
        guard let age = tagAge(name, now: now) else { return true }
        return age >= leftoverAfter
    }

    static func isPlainHTTPS(_ url: String) -> Bool {
        url.wholeMatch(of: /https:\/\/[A-Za-z0-9._\-]+(\/[^\s"'\\]*)?/) != nil
    }

    static func host(of url: String) -> String {
        url.firstMatch(of: /https?:\/\/([^\/?#]+)/).map { String($0.1) } ?? url
    }

    // MARK: The lock

    /// flock on one shared file; released when the process ends, so a crash never leaves Safari blocked.
    final class Lock: @unchecked Sendable {
        private var fd: Int32 = -1
        let path: URL
        init(path: URL = SafariAuto.lockURL) { self.path = path }

        func acquire(timeout: TimeInterval = 240, poll: Double = 1) async throws {
            try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            let f = Darwin.open(path.path, O_CREAT | O_RDWR, 0o600)
            guard f >= 0 else { throw Failure.script("Couldn't open the Safari lock file.") }
            let end = Date.now.addingTimeInterval(timeout)
            while flock(f, LOCK_EX | LOCK_NB) != 0 {
                if Date.now >= end { _ = Darwin.close(f); throw Failure.busy }
                do { try await Task.sleep(for: .seconds(poll)) } catch { _ = Darwin.close(f); throw error }   // cancelled: never spins
            }
            fd = f
        }

        func release() {
            guard fd >= 0 else { return }
            flock(fd, LOCK_UN)
            _ = Darwin.close(fd)
            fd = -1
        }

        deinit { release() }
    }

    static var lockURL: URL { URL.hmSupport.appending(path: "safari.lock") }

    // MARK: AppleScript (the same pieces as the owner's scripts/safari_tabs.py)

    private static let find = #"""
    on findTab(tag, needle)
      tell application "Safari"
        repeat with w in windows
          repeat with t in tabs of w
            try
              if (URL of t) contains needle then
                if ((do JavaScript "window.name" in t) as text) is tag then return t
              end if
            end try
          end repeat
        end repeat
      end tell
      return missing value
    end findTab
    """#

    /// argv: url, tag, needle, seconds. Open, wait, tag; closes the tab itself when anything goes wrong.
    static let openScript = #"""
    on run argv
      set theURL to item 1 of argv
      set tag to item 2 of argv
      set needle to item 3 of argv
      set secs to (item 4 of argv) as integer
      tell application "Safari"
        if (count of windows) is 0 then
          make new document with properties {URL:theURL}
          set w to window 1
          set t to current tab of w
        else
          set w to window 1
          set t to make new tab at end of tabs of w with properties {URL:theURL}
        end if
        set wid to id of w
        set n to count of tabs of w
        try
          set ok to false
          repeat with i from 1 to secs
            delay 1
            try
              if (URL of t) contains needle then
                if ((do JavaScript "document.readyState" in t) as text) is "complete" then
                  set ok to true
                  exit repeat
                end if
              end if
            end try
          end repeat
          if not ok then
            set u to ""
            try
              set u to URL of t
            end try
            if u does not contain needle then error "the page did not open (" & u & ")"
          end if
          do JavaScript ("window.name='" & tag & "'") in t
          if ((do JavaScript "window.name" in t) as text) is not tag then error "the tab could not be tagged"
          return (wid as text) & " " & (n as text)
        on error errMsg
          try
            close t
          end try
          error errMsg
        end try
      end tell
    end run
    """#

    /// The one script that reaches a tab we opened: find it, then act, all inside ONE Safari call so a tab closing in
    /// between (yours, for instance) can't leave a stale position behind ("Invalid index").
    ///
    /// argv: mode ("js" | "close" | "url"), tag, needle, window id, tab position (from the open), allowed address parts
    /// joined by "|", code (js mode). Finds the tab by its tag. Some pages wipe `window.name` after the tag is set (X's
    /// profile page does), and then no tag lookup can ever find the tab again; so when the tag is gone the tab at the
    /// recorded window and position is used, but only while its address still contains an allowed part and it carries
    /// no tag of another job, and it is tagged again at once so the next lookup works. This is safe because the Safari
    /// lock is held (no other job moves tabs) and the tag is checked at every poll (a few seconds), so the position
    /// can't have drifted. Returns "__NOTAB__" when the tab is not there.
    static let actScript = #"""
    on run argv
      set mode to item 1 of argv
      set tag to item 2 of argv
      set needle to item 3 of argv
      set wid to (item 4 of argv) as integer
      set idx to (item 5 of argv) as integer
      set AppleScript's text item delimiters to "|"
      set okList to text items of (item 6 of argv)
      set AppleScript's text item delimiters to ""
      set code to ""
      if (count of argv) > 6 then set code to item 7 of argv
      tell application "Safari"
        set found to missing value
        repeat with w in windows
          try
            repeat with t in tabs of w
              try
                if (URL of t) contains needle then
                  if ((do JavaScript "window.name" in t) as text) is tag then
                    set found to t
                    exit repeat
                  end if
                end if
              end try
            end repeat
          end try
          if found is not missing value then exit repeat
        end repeat
        if found is missing value and wid > 0 and idx > 0 then
          try
            set w to window id wid
            if (count of tabs of w) >= idx then
              set t to tab idx of w
              set u to URL of t
              set good to false
              repeat with a in okList
                if (contents of a) is not "" and u contains (contents of a) then set good to true
              end repeat
              if good then
                set nm to ""
                try
                  set nm to (do JavaScript "window.name" in t) as text
                end try
                if nm is "" or nm is "missing value" then
                  set found to t
                  do JavaScript ("window.name='" & tag & "'") in t
                end if
              end if
            end if
          end try
        end if
        if found is missing value then return "__NOTAB__"
        try
          set u2 to URL of found
        on error
          return "__NOTAB__"
        end try
        if mode is "close" then
          close found
          return "closed"
        end if
        if mode is "url" then return u2
        if mode is "frame" then
          set b to bounds of w
          if code is not "" then
            set AppleScript's text item delimiters to " "
            set p to text items of code
            set AppleScript's text item delimiters to ""
            set bounds of w to {(item 1 of p) as integer, (item 2 of p) as integer, (item 3 of p) as integer, (item 4 of p) as integer}
          end if
          return ((item 1 of b) as text) & " " & ((item 2 of b) as text) & " " & ((item 3 of b) as text) & " " & ((item 4 of b) as text)
        end if
        return (do JavaScript code in found) as text
      end tell
    end run
    """#

    static let closeScript = actScript

    /// argv: window id, left, top, right, bottom. Puts a window back where it was, also when Studio's tab is gone.
    static let restoreScript = #"""
    on run argv
      tell application "Safari" to set bounds of window id ((item 1 of argv) as integer) to {(item 2 of argv) as integer, (item 3 of argv) as integer, (item 4 of argv) as integer, (item 5 of argv) as integer}
    end run
    """#

    /// Brings our tagged tab forward in Safari and activates Safari (used only when the user needs to sign in).
    static let revealScript = #"""
    on run argv
      set tag to item 1 of argv
      set needle to item 2 of argv
      tell application "Safari"
        activate
        repeat with w in windows
          repeat with t in tabs of w
            try
              if (URL of t) contains needle then
                if ((do JavaScript "window.name" in t) as text) is tag then
                  set current tab of w to t
                  set index of w to 1
                  return "shown"
                end if
              end if
            end try
          end repeat
        end repeat
      end tell
      return "__NOTAB__"
    end run
    """#

    /// Clears Hmunmawi's automation tag so an abandoned login tab stays open for the user without future auto-sweep.
    static let untagScript = find + #"""

    on run argv
      set t to my findTab(item 1 of argv, item 2 of argv)
      if t is missing value then return "__NOTAB__"
      tell application "Safari" to do JavaScript "window.name=''" in t
      return "untagged"
    end run
    """#

    /// argv: URL part, JavaScript. Runs it in an already-open tab of yours (read only, nothing else is touched);
    /// "__NONE__" when no tab shows that page.
    static let readExistingScript = #"""
    on run argv
      tell application "Safari"
        repeat with w in windows
          repeat with t in tabs of w
            try
              if (URL of t) contains (item 1 of argv) then return (do JavaScript (item 2 of argv) in t) as text
            end try
          end repeat
        end repeat
      end tell
      return "__NONE__"
    end run
    """#

    /// argv: hosts joined by "|". Lists "url<TAB>name" for tabs on our hosts that have a window name.
    static let listScript = #"""
    on run argv
      set AppleScript's text item delimiters to "|"
      set needleList to text items of (item 1 of argv)
      set AppleScript's text item delimiters to ""
      set out to ""
      tell application "Safari"
        repeat with w in windows
          repeat with t in tabs of w
            try
              set u to URL of t
              set match to false
              repeat with h in needleList
                if u contains (contents of h) then set match to true
              end repeat
              if match then
                set nm to (do JavaScript "window.name" in t) as text
                if nm is not "" and nm is not "missing value" then set out to out & u & (ASCII character 9) & nm & linefeed
              end if
            end try
          end repeat
        end repeat
      end tell
      return out
    end run
    """#

    /// Runs AppleScript through /usr/bin/osascript (macOS asks about Hmunmawi controlling Safari once, as before).
    nonisolated static func run(_ script: String, args: [String] = [], timeout: Int) async -> Result<String, Failure> {
        await Task.detached { () -> Result<String, Failure> in
            let p = Process(), out = Pipe(), err = Pipe(), input = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-"] + args
            p.standardInput = input; p.standardOutput = out; p.standardError = err
            guard (try? p.run()) != nil else { return .failure(.script("osascript did not start")) }
            try? input.fileHandleForWriting.write(contentsOf: Data(script.utf8)); try? input.fileHandleForWriting.close()
            let killer = Task.detached { try? await Task.sleep(for: .seconds(timeout)); if p.isRunning { p.terminate() } }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit(); killer.cancel()
            guard p.terminationStatus == 0 else {
                return .failure(.script(String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).description))
            }
            return .success(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }

    /// argv: window id, tab position. What that place in Safari holds now: "url<TAB>window name", or "__NOTAB__".
    static let peekScript = #"""
    on run argv
      set wid to (item 1 of argv) as integer
      set idx to (item 2 of argv) as integer
      tell application "Safari"
        try
          set w to window id wid
          if (count of tabs of w) < idx then return "__NOTAB__"
          set t to tab idx of w
          set u to URL of t
          set nm to ""
          try
            set nm to (do JavaScript "window.name" in t) as text
          end try
          return u & (ASCII character 9) & nm
        on error
          return "__NOTAB__"
        end try
      end tell
    end run
    """#

    static var ledgerURL: URL { URL.hmSupport.appending(path: "safari-tabs-ledger.json") }
    /// Every read-modify-write happens while the Safari lock is held (sessions and the sweep), so there is one writer.
    static func ledgerEdit(_ change: (SafariTabLedger.File) -> SafariTabLedger.File) {
        SafariTabLedger.save(change(SafariTabLedger.load(ledgerURL)), to: ledgerURL)
    }

    /// How many leftover tabs the app can't tell from yours (shown with a Close button).
    static var unmatchedTabs: [SafariTabLedger.Entry] { SafariTabLedger.load(ledgerURL).tabs.filter(\.unmatched) }

    /// Closes tabs that carry an old tag of ours or an older mark, then handles the notes of tabs that lost their tag.
    /// Returns how many were closed.
    @discardableResult
    static func sweep(hosts: [String] = sweepHosts, now: Date = .now) async -> Int {
        var closed = 0
        if case .success(let listing) = await run(listScript, args: [hosts.joined(separator: "|")], timeout: 45) {
            for line in listing.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
                guard parts.count == 2, isLeftover(parts[1], now: now) else { continue }
                let needle = hosts.first { parts[0].contains($0) } ?? host(of: parts[0])
                if case .success("closed") = await run(actScript, args: ["close", parts[1], needle, "0", "0", "", ""], timeout: 30) {
                    closed += 1
                    ledgerEdit { SafariTabLedger.removing(tag: parts[1], from: $0) }
                }
            }
        }
        closed += await sweepLedger(now: now)
        return closed
    }

    /// Tabs a job opened and never closed, and whose tag the page may have wiped. See `SafariTabLedger.decide`.
    static func sweepLedger(now: Date = .now) async -> Int {
        let t = now.timeIntervalSince1970
        var closed = 0
        for e in SafariTabLedger.pruned(SafariTabLedger.load(ledgerURL), now: t).tabs {
            var peek: SafariTabLedger.Peek?
            if case .success(let out) = await run(peekScript, args: [String(e.windowID), String(e.index)], timeout: 30), out != "__NOTAB__" {
                let p = out.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                peek = .init(url: p.first ?? "", name: p.count > 1 ? p[1] : "")
            }
            switch SafariTabLedger.decide(e, peek: peek, now: t) {
            case .wait: break
            case .forget: ledgerEdit { SafariTabLedger.removing(tag: e.tag, from: $0) }
            case .unmatched:
                ledgerEdit { f in var f = f; if let i = f.tabs.firstIndex(where: { $0.tag == e.tag }) { f.tabs[i].unmatched = true }; return f }
            case .close:
                if case .success("closed") = await run(actScript, args: ["close", e.tag, e.needle, String(e.windowID), String(e.index), e.needle, ""], timeout: 30) {
                    closed += 1
                    ledgerEdit { SafariTabLedger.removing(tag: e.tag, from: $0) }
                }
            }
        }
        return closed
    }

    /// Closes the tab the user was shown as "leftover" (checked again right before closing). True when it is gone.
    static func closeUnmatched(_ e: SafariTabLedger.Entry) async -> Bool {
        guard case .success(let out) = await run(peekScript, args: [String(e.windowID), String(e.index)], timeout: 30) else { return false }
        if out == "__NOTAB__" { ledgerEdit { SafariTabLedger.removing(tag: e.tag, from: $0) }; return true }
        let p = out.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard SafariTabLedger.mayCloseByHand(e, peek: .init(url: p.first ?? "", name: p.count > 1 ? p[1] : "")) else { return false }   // changed since it was listed
        if case .success("closed") = await run(actScript, args: ["close", e.tag, e.needle, String(e.windowID), String(e.index), e.needle, ""], timeout: 30) {
            ledgerEdit { SafariTabLedger.removing(tag: e.tag, from: $0) }
            return true
        }
        return false
    }

    // MARK: Tab and session

    final class Tab: @unchecked Sendable {
        let windowID: Int, index: Int, tag: String, needle: String
        private(set) var closed = false
        init(windowID: Int, index: Int, tag: String, needle: String) {
            self.windowID = windowID; self.index = index; self.tag = tag; self.needle = needle
        }

        /// Runs JavaScript in the tab, found by its tag, or (when the page wiped the tag) by its window and position and
        /// tagged again; see `SafariAuto.actScript`. `allowed` narrows the addresses that fallback may touch.
        func js(_ code: String, timeout: Int = 45, allowed: [String]? = nil) async throws -> String {
            let ok = (allowed ?? (SafariAuto.sweepHosts + [needle])).joined(separator: "|")
            switch await SafariAuto.run(SafariAuto.actScript, args: ["js", tag, needle, String(windowID), String(index), ok, code], timeout: timeout) {
            case .success(let out) where out != "__NOTAB__": return out
            case .success: throw Failure.noTab
            case .failure(let e): throw e
            }
        }

        /// True when the tab is closed or was already gone. Never throws.
        @discardableResult
        func close(allowed: [String]? = nil) async -> Bool {
            if closed { return true }
            let ok = (allowed ?? (SafariAuto.sweepHosts + [needle])).joined(separator: "|")
            guard case .success(let out) = await SafariAuto.run(SafariAuto.actScript, args: ["close", tag, needle, String(windowID), String(index), ok, ""], timeout: 30) else { return false }
            closed = out == "closed" || out == "__NOTAB__"
            // Only a real close forgets the note: "not found" may just be a tag the page wiped, and a later sweep can
            // still try by place.
            if out == "closed" { SafariAuto.ledgerEdit { SafariTabLedger.removing(tag: tag, from: $0) } }
            return closed
        }

        func restoreWindow(_ r: CGRect) async {
            guard windowID > 0 else { return }
            _ = await SafariAuto.run(SafariAuto.restoreScript, args: [windowID, Int(r.minX), Int(r.minY), Int(r.maxX), Int(r.maxY)].map { "\($0)" }, timeout: 20)
        }

        /// The place of the window our tab is in, and with `to` its new one. Gives back the place it had. Nil: not found.
        func windowFrame(to: CGRect? = nil) async -> CGRect? {
            let code = to.map { "\(Int($0.minX)) \(Int($0.minY)) \(Int($0.maxX)) \(Int($0.maxY))" } ?? ""
            let ok = (SafariAuto.sweepHosts + [needle]).joined(separator: "|")
            guard case .success(let out) = await SafariAuto.run(SafariAuto.actScript, args: ["frame", tag, needle, String(windowID), String(index), ok, code], timeout: 20) else { return nil }
            let n = out.split(separator: " ").compactMap { Double($0) }
            return n.count == 4 ? CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]) : nil
        }

        /// Brings the tab forward and activates Safari so the user can sign in interactively.
        @discardableResult
        func revealInSafari() async -> Bool {
            guard case .success("shown") = await SafariAuto.run(SafariAuto.revealScript, args: [tag, needle], timeout: 20) else { return false }
            return true
        }

        /// Clears the automation tag and leaves the tab open in Safari for the user.
        @discardableResult
        func releaseToUser() async -> Bool {
            closed = true
            SafariAuto.ledgerEdit { SafariTabLedger.removing(tag: tag, from: $0) }      // it is yours now, never swept
            guard case .success("untagged") = await SafariAuto.run(SafariAuto.untagScript, args: [tag, needle], timeout: 20) else { return false }
            return true
        }
    }

    /// `let s = Session(job:); try await s.enter(); defer ...; let tab = try await s.open(url:); ...; await s.exit()`.
    /// exit() closes every tab it opened and gives the lock back; call it on every path.
    final class Session: @unchecked Sendable {
        let job: String
        let lock: Lock
        private(set) var tabs: [Tab] = []
        init(job: String, lock: Lock = Lock()) { self.job = job; self.lock = lock }

        func enter(timeout: TimeInterval = 240) async throws {
            try await lock.acquire(timeout: timeout)
            await SafariAuto.sweep()
        }

        func open(url: String, needle: String? = nil, seconds: Int = 40) async throws -> Tab {
            guard SafariAuto.isPlainHTTPS(url) else { throw Failure.script("Not a plain https address.") }
            let needle = needle ?? SafariAuto.host(of: url)
            let tag = SafariAuto.newTag(job: job)
            switch await SafariAuto.run(SafariAuto.openScript, args: [url, tag, needle, String(seconds)], timeout: seconds + 40) {
            case .failure(let e): throw e
            case .success(let out):
                let p = out.split(separator: " ").compactMap { Int($0) }
                let tab = Tab(windowID: p.first ?? 0, index: p.count > 1 ? p[1] : 0, tag: tag, needle: needle)
                tabs.append(tab)
                if tab.windowID > 0, tab.index > 0 {
                    let note = SafariTabLedger.Entry(tag: tag, job: job, windowID: tab.windowID, index: tab.index, needle: needle,
                                                     origin: SafariTabLedger.origin(of: url), at: Date.now.timeIntervalSince1970)
                    SafariAuto.ledgerEdit { SafariTabLedger.recording(note, in: $0, now: note.at) }
                }
                return tab
            }
        }

        /// Leaves `tab` open in Safari (e.g. so the user can finish signing in) while `exit()` frees `safari.lock`.
        func handOffToUser(_ tab: Tab) async {
            _ = await tab.releaseToUser()
            tabs.removeAll { $0 === tab }
        }

        func exit() async {
            for t in tabs { _ = await t.close() }
            tabs = []
            lock.release()
        }
    }
}
