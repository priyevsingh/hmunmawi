import Foundation
import HmunmawiCore

/// Settings → Jobs → X unfollows (automatic): unfollows accounts that don't follow you back, a few a day, through your
/// own signed-in Safari (the same Safari control Hmunmawi already uses to read your X numbers; no X API, no key).
/// Off until you add and switch it on. Rules, page checks and pacing live in `XUnfollow` (HmunmawiCore).
///
/// Per account: ONE new background tab in Safari's front window, tagged (window.name) once it loads; the page must be
/// the right user (handle and user id), signed in as you, with a "Following" button and no "Follows you" badge. Then
/// Following → Unfollow, a check that the button now says Follow, and the tab is closed whatever happened. Other tabs
/// are never read or touched: only tabs showing that profile are looked at, and only the one carrying our tag is used.
@MainActor
final class XUnfollower {
    static let shared = XUnfollower()
    private(set) var busy = false

    struct Outcome { var ok: Bool; var note: String; var message: String? }

    // MARK: State (one file per routine in the app's folder)

    nonisolated static func stateURL(_ id: String) -> URL {
        let safe = InputRule.identifier.clean(id)
        return URL.hmSupport.appending(path: "x-unfollows", directoryHint: .isDirectory).appending(path: (safe.isEmpty ? "default" : safe) + ".json")
    }

    nonisolated static func load(_ id: String) -> XUnfollow.State {
        guard let d = try? Data(contentsOf: stateURL(id)) else { return .init() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(XUnfollow.State.self, from: d)) ?? .init()
    }

    nonisolated static func save(_ s: XUnfollow.State, _ id: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(s) else { return }
        let url = stateURL(id)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    nonisolated static func fromSafari(_ r: MyRoutine) -> Bool { r.params?["source"] != "bot" }
    nonisolated static func file(_ r: MyRoutine) -> URL { UnfollowList.file(r) }
    var me: String? { XNative.validHandle(XSafariReader.shared.handle) }

    /// Settings → Jobs: the `x` channel switch or the `x_unfollows` switch in your switch file turns this off too.
    nonisolated static func switchedOff() -> String? {
        guard let url = SwitchFile.locate(chosen: UserDefaults.standard.string(forKey: "HMSwitchFile")),
              case .success(let l) = SwitchFile.load(url) else { return nil }
        if l.switches.first(where: { $0.id == "x" })?.value == false { return "X is switched off in Settings → Jobs." }
        if l.switches.first(where: { $0.id == "x_unfollows" })?.value == false { return "X unfollows are switched off in Settings → Jobs." }
        return nil
    }

    /// One line for the routine form: the plan's status, the list, what's done and today's state.
    func status(_ r: MyRoutine, now: Date = .now) -> String {
        let s = Self.load(r.id), keep = XUnfollowPlan.settings(r.params).keep
        let st = XUnfollowPlan.status(s, on: r.off != true, keep: keep)
        guard s.snapshotAt != nil else { return "Not started. Press Start to choose what to unfollow and read your Following list." }
        let p = XUnfollowPlan.progress(s, keep: keep)
        let made = s.snapshotAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
        var t = "\(st.rawValue) · \(p.done) unfollowed · \(p.skipped) skipped · \(p.left) left (list made \(made))"
        if st == .complete, let c = s.completedAt { t = "Complete · \(p.done) unfollowed · \(p.skipped) skipped · finished \(c.formatted(date: .abbreviated, time: .omitted))" }
        if let d = s.days[now.localDay] { t += " · today \(d.done) done" + (d.stopped.map { ", stopped: \($0)" } ?? "") }
        if let h = s.hold { t += " · HELD: \(h)" }
        return t
    }

    func resume(_ r: MyRoutine) {
        var s = Self.load(r.id)
        s.hold = nil
        s.days[Date.now.localDay]?.stopped = nil
        Self.save(s, r.id)
    }

    // MARK: The frozen list

    /// Makes the list once, from what you chose (a new plan replaces it). Done and skipped accounts are remembered
    /// across rebuilds. Only ever started by you: reading a long Following list needs Safari in front for a minute,
    /// so it is never done by a background run.
    func rebuild(_ r: MyRoutine) async -> String {
        guard !busy else { return "X unfollows is busy; try again in a minute." }
        busy = true; defer { busy = false }
        let settings = XUnfollowPlan.settings(r.params)
        let list: [XUnfollow.Account], source: String
        if Self.fromSafari(r) {
            switch await readFollowing() {
            case .failure(let why): return why.text
            case .success(let rows):
                var rng = SystemRandomNumberGenerator()
                list = XUnfollowPlan.build(rows: rows, settings: settings, using: &rng)
                source = "your Following page (\(rows.count) accounts read)"
            }
        } else {
            guard let d = try? Data(contentsOf: Self.file(r)), let any = try? JSONSerialization.jsonObject(with: d) else {
                return "No unfollow list from Grok Bot yet (\(Self.file(r).path))."
            }
            list = XUnfollow.snapshot(fromFile: any); source = "Grok Bot's file"
        }
        var s = Self.load(r.id)
        XUnfollowPlan.startPlan(&s, list: list, criteria: settings.criteria, source: source, now: .now)
        s.tryOutAt = nil                      // a new list needs its own dry run
        Self.save(s, r.id)
        let left = XUnfollow.remaining(s, keep: settings.keep).count
        let what = settings.criteria == .random ? "\(left) accounts chosen at random" : "\(left) accounts that don't follow you back"
        return "Made the list from \(source): \(what). Your \(settings.protectRecent) most recent follows and your Keep list are left out. It stays as it is until you rebuild it."
    }

    struct Why: Error { let text: String }

    /// Every account you follow, newest follow first, with whether it follows you back. Opens your Following page in
    /// its own Safari tab and brings it to the front, because X draws only the first few rows in a hidden tab; scrolls
    /// a screen at a time, keeping the rows seen so far; closes the tab.
    private func readFollowing() async -> Result<[XUnfollowPlan.Row], Why> {
        guard XSafariReader.shared.enabled, let me else { return .failure(Why(text: "Switch on Read via your Safari login and enter your handle (Settings → General → X numbers).")) }
        if let wait = Permissions.shared.deferIfNeeded([.safari]) { return .failure(Why(text: wait)) }
        let tab = SafariTab(path: "\(me)/following")
        guard await tab.open() else {
            return .failure(Why(text: tab.wasBusy ? "Safari is busy with another Hmunmawi job. Try again in a minute."
                                                  : "Couldn't use Safari. Allow Hmunmawi to control Safari (Settings → Permissions)."))
        }
        _ = await tab.reveal()
        var rows: [XUnfollowPlan.Row]? = nil, lastCount = -1, still = 0
        for _ in 0..<220 {
            try? await Task.sleep(for: .seconds(1.6))
            guard let out = try? await tab.js(XUnfollow.followingScrollJS(handle: me)) else { continue }
            guard let now = XUnfollowPlan.rows(fromFollowing: out) else { continue }
            rows = now
            if now.count == lastCount { still += 1 } else { still = 0; lastCount = now.count }
            if still >= 6, XUnfollow.followingAtBottom(out) { break }      // nothing new for a while, and at the end
            if still >= 14 { break }                                       // not growing any more
            if now.count >= 5000 { break }
        }
        _ = await tab.close()
        guard let rows, !rows.isEmpty else { return .failure(Why(text: "X didn't show your Following list. Are you signed in to x.com as @\(me) in Safari?")) }
        return .success(rows)
    }

    // MARK: A run (every 5 minutes; most runs only see it isn't time yet)

    func tick(_ r: MyRoutine, now: Date = .now) async -> Outcome {
        guard !busy else { return .init(ok: true, note: "Busy with another X unfollows step.", message: nil) }
        if let off = Self.switchedOff() { return .init(ok: true, note: off, message: nil) }
        guard let me else { return .init(ok: false, note: "Enter your X handle (Settings → General → X numbers).", message: nil) }
        var s = Self.load(r.id)
        // Reading a long Following list needs Safari in front, so it is only ever done when you press Start or Rebuild.
        guard s.snapshotAt != nil else {
            return .init(ok: true, note: "No list yet. Open Settings → Jobs and press Start on X unfollows to choose what to unfollow.", message: nil)
        }
        let keep = XUnfollow.keepSet(r.params?["keep"]), perDay = XUnfollow.perDay(r.params?["per_day"])
        guard let win = XUnfollow.window(r.params?["window"]) else { return .init(ok: false, note: "The window must look like 10:00-20:00.", message: nil) }
        let cal = Calendar.current, midnight = cal.startOfDay(for: now)
        let start = midnight.addingTimeInterval(TimeInterval(win.start * 60)), end = midnight.addingTimeInterval(TimeInterval(win.end * 60))
        let day = now.localDay
        let previous = cal.date(byAdding: .day, value: -1, to: now)?.localDay ?? ""
        // The day's one summary, after the window closes.
        if now >= end, now < end.addingTimeInterval(3 * 3600), let d = s.days[day], !d.summarySent, d.done + d.skipped + d.failed > 0 {
            s.days[day]?.summarySent = true
            Self.save(s, r.id)
            return .init(ok: true, note: "Sent today's summary.", message: XUnfollow.summary(d, left: XUnfollow.remaining(s, keep: keep).count))
        }
        if let h = s.hold { return .init(ok: true, note: "Held: \(h). Press Resume in Settings → Jobs → View list to start again.", message: nil) }
        if XUnfollow.remaining(s, keep: keep).isEmpty {
            let newly = XUnfollowPlan.updateCompletion(&s, keep: keep, now: now)
            if newly { Self.save(s, r.id) }
            return .init(ok: true, note: "Complete. Turn it on again to start a new plan.",
                         message: newly ? "X unfollows are complete: \(s.done.count) unfollowed, \(s.skipped.count) skipped." : nil)
        }
        if let why = s.days[day]?.stopped { return .init(ok: true, note: "Stopped for today: \(why).", message: nil) }
        guard now >= start, now < end else { return .init(ok: true, note: "Outside today's window.", message: nil) }
        guard s.tryOutAt != nil else {
            return .init(ok: true, note: "Waiting for a try-out: press \"Try 3 (no unfollow)\" once before the first real run.", message: nil)
        }
        var rng = SystemRandomNumberGenerator()
        guard let due = s.days[day]?.nextDue else {
            var d = s.days[day] ?? .init()
            d.nextDue = max(now, start).addingTimeInterval(Double.random(in: 0...1200, using: &rng))
            s.days[day] = d; Self.save(s, r.id)
            return .init(ok: true, note: "First unfollow today planned for \(d.nextDue!.formatted(date: .omitted, time: .shortened)).", message: nil)
        }
        guard now >= due else { return .init(ok: true, note: "Next one at \(due.formatted(date: .omitted, time: .shortened)).", message: nil) }
        if let last = s.lastDone, now.timeIntervalSince(last) < XUnfollow.minGap { return .init(ok: true, note: "Waiting for the 10-minute gap.", message: nil) }
        if let wait = Permissions.shared.deferIfNeeded([.safari]) { return .init(ok: true, note: wait, message: nil) }

        busy = true; defer { busy = false }
        var opens = 0
        while opens < XUnfollow.opensPerRun {
            let todo = XUnfollow.remaining(s, keep: keep)
            guard let a = todo.first else {
                let newly = XUnfollowPlan.updateCompletion(&s, keep: keep, now: .now)
                Self.save(s, r.id)
                return .init(ok: true, note: "Complete.", message: newly ? "X unfollows are complete: \(s.done.count) unfollowed, \(s.skipped.count) skipped." : nil)
            }
            let d0 = s.days[day] ?? .init()
            if d0.done >= perDay || d0.opened >= perDay * 2 {
                Self.save(s, r.id)
                return .init(ok: true, note: "Today's number is reached (\(d0.done) done).", message: nil)
            }
            s.days[day, default: .init()].opened += 1; opens += 1
            Self.save(s, r.id)
            let (result, why) = await process(a, me: me, dry: false)
            if result == .safety {
                let msg = XUnfollow.stop(&s, day: day, previousDay: previous, reason: why, left: todo.count)
                Self.save(s, r.id)
                return .init(ok: true, note: "Stopped for today: \(why).", message: msg)
            }
            XUnfollow.record(&s, day: day, account: a, result: result, note: why, at: .now)
            if s.failStreak.count >= XUnfollow.systemicFailures {
                let msg = XUnfollow.stop(&s, day: day, previousDay: previous,
                                         reason: "\(s.failStreak.count) different accounts failed in a row (last: @\(a.handle), \(why))",
                                         left: XUnfollow.remaining(s, keep: keep).count)
                Self.save(s, r.id)
                return .init(ok: true, note: "Stopped for today: accounts kept failing.", message: msg)
            }
            switch result {
            case .unfollowed:
                let done = s.days[day]?.done ?? 0
                s.days[day]?.nextDue = Date.now.addingTimeInterval(XUnfollow.nextGap(secondsLeftInWindow: end.timeIntervalSinceNow, doneToday: done, perDay: perDay, using: &rng))
                Self.save(s, r.id)
                return .init(ok: true, note: "Unfollowed @\(a.handle) (\(done) today).", message: nil)
            case .fail:
                s.days[day]?.nextDue = Date.now.addingTimeInterval(XUnfollow.minGap)
                Self.save(s, r.id)
                return .init(ok: true, note: "@\(a.handle): \(why); tried again later.", message: nil)
            default:
                Self.save(s, r.id)
                try? await Task.sleep(for: .seconds(Double.random(in: 30...75, using: &rng)))   // skipped: the next profile a little later
            }
        }
        s.days[day]?.nextDue = Date.now.addingTimeInterval(Double.random(in: 300...600, using: &rng))
        Self.save(s, r.id)
        return .init(ok: true, note: "Skipped \(opens) accounts; carries on in a few minutes.", message: nil)
    }

    // MARK: Try out (nothing is clicked, nothing is saved)

    /// Opens the next `count` profiles and checks each exactly as a real run would, without clicking. Works before
    /// the routine is saved (the list is then made in memory only).
    func tryOut(_ r: MyRoutine, count: Int = 3) async -> String {
        guard !busy else { return "X unfollows is busy; try again in a minute." }
        guard let me else { return "Enter your X handle (Settings → General → X numbers)." }
        if let wait = Permissions.shared.deferIfNeeded([.safari]) { return wait }
        var s = Self.load(r.id)
        guard s.snapshotAt != nil else { return "Press Start first: the list is read from your Following page before a try-out." }
        let about = "saved list of \(s.snapshot.count) accounts"
        busy = true; defer { busy = false }
        let todo = XUnfollow.remaining(s, keep: XUnfollow.keepSet(r.params?["keep"])).prefix(min(max(count, 1), 5))
        guard !todo.isEmpty else { return "Try-out: nothing left on the list." }
        var lines: [String] = []
        for (i, a) in todo.enumerated() {
            if i > 0 { try? await Task.sleep(for: .seconds(Double.random(in: 8...15))) }
            let (result, why) = await process(a, me: me, dry: true)
            let mark = switch result { case .checked: "✓ would unfollow"; case .skip: "– would skip"; case .safety: "■ would stop"; default: "! failed" }
            lines.append("\(mark) @\(a.handle): \(why)")
            if result == .safety { break }
        }
        // A passing try-out (every account checked, none failed or stopped it) unlocks the first real run.
        let passed = !lines.isEmpty && lines.allSatisfy { $0.hasPrefix("✓") || $0.hasPrefix("–") }
        if passed { s = Self.load(r.id); s.tryOutAt = .now; Self.save(s, r.id) }
        return "Try-out (nothing clicked), \(about):\n" + lines.joined(separator: "\n")
            + (passed ? "\nPassed: the first real run is unlocked." : "\nNot passed: fix what is shown, then try again.")
    }

    // MARK: One account

    private func process(_ a: XUnfollow.Account, me: String, dry: Bool) async -> (XUnfollow.Result, String) {
        let tab = SafariTab(path: a.handle)
        guard await tab.open() else {
            return (.fail, tab.wasBusy ? "Safari was busy with another Hmunmawi job, will be tried again" : "could not open a Safari tab")
        }
        let out = await verifyAndClick(a, me: me, tab: tab, dry: dry)
        if !(await tab.close()) {
            try? await Task.sleep(for: .seconds(2))
            _ = await tab.close()
        }
        return out
    }

    private func probe(_ tab: SafariTab, _ a: XUnfollow.Account) async throws -> XUnfollow.Page {
        XUnfollow.Page(json: try await tab.js(XUnfollow.probeJS(a))) ?? .init()
    }

    private func verifyAndClick(_ a: XUnfollow.Account, me: String, tab: SafariTab, dry: Bool) async -> (XUnfollow.Result, String) {
        do {
            var page = XUnfollow.Page()
            let deadline = Date.now.addingTimeInterval(45)
            while Date.now < deadline {
                try await Task.sleep(for: .seconds(3))
                do {
                    if !tab.marked { _ = try await tab.tag() }
                    page = try await probe(tab, a)
                } catch SafariTab.Failure.noTab { throw SafariTab.Failure.noTab } catch { continue }
                if page.settled, page.ready {
                    try await Task.sleep(for: .seconds(2.5))   // let the "Follows you" badge and toasts appear, then read again
                    page = try await probe(tab, a)
                    break
                }
            }
            let path: XUnfollow.ClickPath
            switch XUnfollow.classify(page, account: a, me: me) {
            case .safety(let why): return (.safety, why)
            case .skip(let why): return (.skip, why)
            case .fail(let why): return (.fail, why)
            case .following(let p): path = p
            }
            guard tab.marked else { return (.fail, "could not tag its tab") }
            if dry { return (.checked, "you follow them, no \"Follows you\" badge") }
            if path == .following {
                guard try await tab.js(XUnfollow.clickFollowingJS(a, pageID: page.pageID)) == "clicked" else { return (.fail, "Following button not found") }
            } else {
                guard try await tab.js(XUnfollow.ariaClickJS(a)) == "clicked" else { return (.fail, "Unfollow icon not found") }
                var opened = false
                for _ in 0..<8 {
                    try await Task.sleep(for: .seconds(0.5))
                    if ["menu", "sheet"].contains(try await tab.js(XUnfollow.ariaMenuJS(a))) { opened = true; break }
                }
                guard opened else { return (.fail, "Unfollow icon clicked but its menu did not open") }
            }
            var confirmed = ""
            for _ in 0..<10 {
                try await Task.sleep(for: .seconds(1.5))
                if confirmed.isEmpty { confirmed = try await tab.js(XUnfollow.confirmJS(a)) }
                let after = try await probe(tab, a)
                if after.trouble, case .safety(let why) = XUnfollow.classify(after, account: a, me: me) { return (.safety, why + " after clicking Unfollow") }
                if XUnfollow.unfollowed(after) { return (.unfollowed, "button now says Follow") }
                if confirmed == "ok" { break }
            }
            for _ in 0..<8 {
                try await Task.sleep(for: .seconds(2))
                if XUnfollow.unfollowed(try await probe(tab, a)) { return (.unfollowed, "button now says Follow") }
            }
            return (.fail, confirmed.isEmpty ? "the Unfollow confirmation did not appear" : "clicked Unfollow but the button did not change to Follow")
        } catch SafariTab.Failure.noTab {
            // The tab is found by its tag, not its position, so other jobs can't cause this any more; it only happens
            // when the tab was closed during the run. Not a safety stop: the account is tried again with a fresh tab.
            return (.fail, "its Safari tab was closed during the run, will be tried again")
        } catch {
            return (.fail, "Safari error: \(error)")
        }
    }
}

extension XUnfollow {
    /// How many followed accounts the Following page has loaded so far (to know when scrolling stops adding more).
    static func allFollowing(_ json: String) -> Int? {
        guard let d = json.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let users = o["users"] as? [Any] else { return nil }
        return users.count
    }
}

/// Exactly one new background Safari tab for one x.com page, through `SafariAuto` (the shared Safari lock, a tag set
/// as soon as the page has loaded, found again only by that tag and never by position, closed on every path). Other
/// jobs adding or closing tabs can no longer make it "lost". Through /usr/bin/osascript, so macOS asks about Hmunmawi
/// controlling Safari once, as for the X numbers read.
@MainActor
final class SafariTab {
    enum Failure: Error { case noTab, script(String) }
    let path: String, url: String
    private var session: SafariAuto.Session?, tab: SafariAuto.Tab?
    private(set) var marked = false
    /// True when opening failed only because another Safari job held Safari for too long.
    private(set) var wasBusy = false

    init(path: String) {
        self.path = path
        url = "https://x.com/" + path
    }

    func open() async -> Bool {
        guard url.wholeMatch(of: /https:\/\/x\.com\/[A-Za-z0-9_]{1,15}(\/following)?/) != nil else { return false }
        let s = SafariAuto.Session(job: "x_unfollow")
        do { try await s.enter(timeout: 150) } catch { wasBusy = (error as? SafariAuto.Failure) == .busy; return false }
        do { tab = try await s.open(url: url, needle: "x.com", seconds: 40) } catch { await s.exit(); return false }
        session = s
        marked = true
        return true
    }

    func js(_ code: String) async throws -> String {
        guard let tab else { throw Failure.noTab }
        do { return try await tab.js(code) }
        catch SafariAuto.Failure.noTab { throw Failure.noTab }
        catch SafariAuto.Failure.script(let m) { throw Failure.script(m) }
        catch { throw Failure.script("\(error)") }
    }

    /// The tab is tagged when it opens; kept so the callers read the same.
    func tag() async throws -> Bool { tab != nil }

    /// Brings the tab to the front. X draws more of a long list only in a tab you can see.
    @discardableResult
    func reveal() async -> Bool { await tab?.revealInSafari() ?? false }

    func close() async -> Bool {
        guard let session else { return true }
        let ok = await tab?.close() ?? true
        await session.exit()
        self.session = nil; self.tab = nil
        return ok
    }
}
