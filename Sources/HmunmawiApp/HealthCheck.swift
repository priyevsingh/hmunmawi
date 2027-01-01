import HmunmawiCore
import SwiftUI

/// Everything about how the business is running, in one glance on Pulse: a seal in the middle saying
/// whether all is well, and a pill for each check around it. A pill turns amber or red only when it needs
/// you; click any pill for its detail (the crash history lives there as real bars).
struct HealthCheck: View {
    let model: AppModel

    struct Check: Identifiable {
        /// What a screen shows of it, to tell whether a refresh changed anything (no redraw when it didn't).
        var signature: String { "\(id)|\(title)|\(value)|\(level.rawValue)|\(unknown)|\(apps.joined(separator: ","))" }
        let id: String
        let symbol: String
        let title: String
        let value: String
        var apps: [String] = []
        var level: Level = .good
        /// Nobody has looked: a grey dash, never a green tick.
        var unknown = false
        var detail: InfoModel
        enum Level: Int { case good, caution, bad }
        var mark: String { unknown ? "minus.circle" : level == .good ? "checkmark.circle.fill" : "exclamationmark.circle.fill" }
        var tint: Color { unknown ? Brand.secondaryText : level == .good ? Brand.good : level == .caution ? Brand.caution : Brand.bad }
    }

    /// Silent while everything is fine (the greeting and the toolbar's status pill already say so); a banner
    /// only for checks that need you, gone once they're fixed. The full list lives in the status pill.
    var body: some View {
        let problems = Self.checks(model).filter { $0.level != .good }
        if !problems.isEmpty {
            KitCard {
                CardHeader(symbol: "exclamationmark.triangle.fill", title: "Needs you",
                           tint: problems.contains { $0.level == .bad } ? Brand.bad : Brand.caution)
                ForEach(problems) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.title): \(c.value)").font(Kit.outcome).foregroundStyle(c.tint)
                        if let line = c.detail.paragraphs.first { Text(line).font(.callout).foregroundStyle(.secondary) }
                    }
                    .clickForDetail(c.detail)
                }
            }
        }
    }

    // MARK: The checks

    private static func latest(_ model: AppModel, _ kind: String, within days: Millis = 2) -> [StoredEvent] {
        let cutoff = Millis(Date.now.timeIntervalSince1970 * 1000) - days * TodayBuilder.day
        let matching = model.events.filter { $0.kind == kind && $0.occurredAt > cutoff }
        return Dictionary(grouping: matching, by: { $0.app ?? "" }).compactMap { $0.value.max { $0.occurredAt < $1.occurredAt } }
            .sorted { ($0.app ?? "") < ($1.app ?? "") }
    }

    /// A job failure counts only while the job is still failing: when launchd now reports its last run as fine
    /// (it recovered on its own), yesterday's error isn't news, and Automations already says "all fine".
    /// A failure newer than launchd's last reading always counts (the reading can't have seen it recover).
    static func stillFailing(_ events: [StoredEvent], successes: [StoredEvent] = []) -> [StoredEvent] {
        let mac = MacAutomations.shared
        if mac.lastRead == nil || Date.now.timeIntervalSince(mac.lastRead!) > 300 { Task { await mac.refresh() } }
        return JobFailures.stillFailing(events, states: macJobStates(), readAt: macReadAt(), successes: successes,
                                        routines: MyRoutines.ids(), paused: MyRoutines.pausedIDs())
    }

    /// True once a failure, "needs a look" or website-down row is over (the job recovered, is gone or off, or the site is back).
    static func isOver(_ e: StoredEvent, events: [StoredEvent]) -> Bool {
        let successes = events.filter { JobFailures.successKinds.contains($0.kind) }
        switch e.kind {
        case "job.failed": return stillFailing([e], successes: successes).isEmpty
        case JobFailures.attentionKind:
            return JobFailures.needingLook([e], successes: successes, states: macJobStates(), readAt: macReadAt(),
                                           routines: MyRoutines.ids(), paused: MyRoutines.pausedIDs()).isEmpty
        case SiteStatus.downKind: return SiteStatus.stillDown([e], closers: events).isEmpty
        default: return false
        }
    }

    /// launchd's latest reading of every job (label -> running / ok / failed / off) and when it was taken.
    static func macJobStates() -> [String: String] {
        Dictionary(MacAutomations.shared.jobs.map { ($0.label, $0.state) }, uniquingKeysWith: { a, _ in a })
    }
    static func macReadAt() -> Millis {
        Millis((MacAutomations.shared.lastRead ?? .distantPast).timeIntervalSince1970 * 1000)
    }

    /// The little crash-free chart: one point per complete day, all apps together (the shared rule, see `CrashFree`).
    static func crashTrend(_ model: AppModel) -> [(Date, Double)] {
        crashPoints(CrashFree.trend(model.events))
    }

    static func crashPoints(_ trend: [(day: String, percent: Double)]) -> [(Date, Double)] {
        trend.compactMap { t in
            let p = t.day.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return nil }
            return (d, t.percent)
        }
    }

    /// App Store Connect lists every cert; the health row should reflect the **newest still-valid cert per type**
    /// (old ones often linger until they expire). Among those per-type bests, the soonest date is when any signing
    /// line would run out. Falls back to `account.snapshot`'s stored field when expiry items aren't loaded yet.
    static func certificateExpiry(for model: AppModel, account: JSONValue?, now: Date = .now) -> JSONValue? {
        let items = model.snapshots("expiry.snapshot").first?.payload[path: "items"]?.array ?? []
        return certificateExpiry(expiryItems: items, account: account, now: now)
    }

    static func certificateExpiry(expiryItems: [JSONValue], account: JSONValue?, now: Date = .now) -> JSONValue? {
        let today = Calendar.current.startOfDay(for: now)
        func parseDay(_ raw: String) -> Date? {
            try? Date(String(raw.prefix(10)) + "T12:00:00Z", strategy: .iso8601)
        }
        func dayISO(_ date: Date) -> String {
            String(date.formatted(.iso8601.year().month().day()))
        }
        var newestByType: [String: Date] = [:]
        for i in expiryItems {
            guard i[path: "kind"]?.string == "Certificate",
                  let expStr = i[path: "expires"]?.string,
                  let exp = parseDay(expStr),
                  exp >= today else { continue }
            let type = (i[path: "type"]?.string ?? "UNKNOWN").uppercased()
            newestByType[type] = max(newestByType[type] ?? .distantPast, exp)
        }
        if !newestByType.isEmpty, let soonest = newestByType.values.min() {
            return .string(dayISO(soonest))
        }
        if let certs = account?[path: "certificates"]?.array {
            for c in certs {
                guard let expStr = c[path: "expires"]?.string,
                      let exp = parseDay(expStr),
                      exp >= today else { continue }
                let type = (c[path: "type"]?.string ?? "UNKNOWN").uppercased()
                newestByType[type] = max(newestByType[type] ?? .distantPast, exp)
            }
            if !newestByType.isEmpty, let soonest = newestByType.values.min() {
                return .string(dayISO(soonest))
            }
        }
        return account?[path: "next_certificate_expiry"]
    }

    private static func dateCheck(_ id: String, _ symbol: String, _ title: String, _ value: JSONValue?, note: String?) -> Check? {
        guard let d = MembershipDate.parse(value?.string) else { return nil }
        return dateCheck(id, symbol, title, date: d, note: note)
    }

    private static func dateCheck(_ id: String, _ symbol: String, _ title: String, date d: Date, note: String?) -> Check? {
        let days = ExpiryWatch.daysLeft(d) ?? 999
        var info = InfoModel(icon: .symbol(symbol), tint: Brand.Category.users, title: title, subtitle: d.dayText)
        let when = days < 0 ? ("Expired", "\(-days) \(days == -1 ? "day" : "days") ago") : ("In", "\(days) \(days == 1 ? "day" : "days")")
        info.facts = [info.fact("calendar", "Date", d.dayText), info.fact("hourglass", when.0, when.1), info.fact("info.circle", "Note", note)].compactMap { $0 }
        info.paragraphs = [days < 0 ? "This has expired. Renew it now; until then it can stop things working."
                           : days <= 30 ? "Coming up soon. Renew it before then so nothing stops." : "Chill for now. It turns amber 30 days out."]
        return Check(id: id, symbol: symbol, title: title, value: days < 0 ? "Expired" : days <= 30 ? "due in \(days) \(days == 1 ? "day" : "days") (\(d.formatted(.dateTime.day().month(.abbreviated))))" : d.formatted(.dateTime.day().month(.abbreviated).year()),
                     level: days < 7 ? .bad : days <= 30 ? .caution : .good, detail: info)
    }

    /// Amber when a required Mac permission is off, so the menu bar and Pulse show it before a job is blocked.
    static func permissionsCheck(_ snapshot: MacPermissionSnapshot) -> Check? {
        let missing = snapshot.requiredMissing
        guard !missing.isEmpty else { return nil }
        var info = InfoModel(icon: .symbol("lock.shield"), tint: Brand.caution, title: "Mac permissions")
        info.paragraphs = [
            "Grant these once in Settings → Permissions. Checking the status never asks, and routines wait instead of showing a system box mid-run.",
            missing.map(\.title).joined(separator: ", ")
        ]
        let names = missing.map(\.title).joined(separator: ", ")
        return Check(id: "permissions", symbol: "lock.shield", title: "Mac permissions",
                     value: names, level: .caution, detail: info)
    }

    /// App Store Connect webhooks whose secret could not be updated, whose ping didn't arrive, or whose newest delivery
    /// failed: a broken check (red, and the "stopped working" Mac alert). Silent while they're fine.
    static func ascWebhooksCheck(_ report: AscWebhookSync.Report?) -> Check? {
        guard let report, !report.ok else { return nil }
        var info = InfoModel(icon: .symbol("antenna.radiowaves.left.and.right"), tint: Brand.bad, title: "App Store webhooks")
        info.paragraphs = [
            "Apple's webhooks no longer reach Hmunmawi, so stage alerts may be late. Deploying the webhook worker again (Settings → Live sales) puts the secret on every webhook and pings each one.",
            report.problems.joined(separator: "\n"),
        ]
        let failing: String
        if let p = report.problem {
            if p.contains("HTTP 401") || p.contains("sign") || p.contains("Keychain") {
                failing = "Auth error"
            } else if p.localizedCaseInsensitiveContains("network") {
                failing = "Offline"
            } else {
                failing = "Check failed"
            }
        } else {
            failing = "\(report.rows.filter { !$0.ok }.count) failing"
        }
        return Check(id: "asc-webhooks", symbol: "antenna.radiowaves.left.and.right", title: "App Store webhooks",
                     value: failing, apps: report.rows.filter { !$0.ok }.map(\.app), level: .bad, detail: info)
    }

    static func checks(_ model: AppModel, permissions: MacPermissionSnapshot? = nil) -> [Check] {
        // One rule for every screen (CrashFree): production sessions, 7 complete days, weighted; red only when an app
        // is below the threshold on enough sessions with more than one person affected.
        let rates = CrashFree.apps(model.events)
        let crashing = rates.filter(\.needsFixing)
        let failed = stillFailing(latest(model, "job.failed", within: 1), successes: model.events.filter { JobFailures.successKinds.contains($0.kind) })
        let down = SiteStatus.stillDown(latest(model, "site.down", within: 1), closers: model.events)
        let ups = latest(model, SiteStatus.upKind, within: 1)
        // A script's "needs a look" (amber): open until a success for the same job arrives, or the job is gone or off.
        let look = JobFailures.needingLook(latest(model, JobFailures.attentionKind, within: 1),
                                           successes: model.events.filter { JobFailures.successKinds.contains($0.kind) },
                                           states: macJobStates(), readAt: macReadAt(), routines: MyRoutines.ids(), paused: MyRoutines.pausedIDs())
        let trend = crashTrend(model), overallRate = CrashFree.overall(model.events)
        let approved = Set(model.addOns.filter(\.approved).map(\.id))
        let hasJobStates = !Self.macJobStates().isEmpty
        var out: [Check] = []

        if !rates.isEmpty || approved.contains("sentry") {
            // The add-on writes on each row which builds it counted, so the text follows its TestFlight switch.
            let withTestFlight = model.events.first { $0.kind == "crash.daily" }?.payload[path: "environments"]?.string?.contains("testflight") == true
            var crash = InfoModel(icon: .symbol("checkmark.shield.fill"), tint: Brand.Category.users, title: "Crash-free sessions",
                                  subtitle: "From Sentry sessions of \(withTestFlight ? "production and TestFlight builds" : "production builds"), the last 7 complete days, per app. \(withTestFlight ? "Debug builds are" : "TestFlight and debug builds, and versions that weren't on the App Store yet, are") not counted. App Store Connect stays the official release-quality number.")
            crash.facts = rates.compactMap { r in
                crash.fact("app.fill", r.app, r.crashed == 0 ? "No crashes" : "\(r.crashed) of \(r.sessions) sessions crashed" + (r.isNote ? " (too few to call it a problem)" : ""))
            }
            let live = rates.compactMap { Stability.liveLine(app: $0.app, events: model.events).map { l in "\(l)" } }
            if live.count == 1 { crash.paragraphs.append(live[0] + ".") }
            else if rates.count > 1 { crash.paragraphs += zip(rates, rates.map { Stability.liveLine(app: $0.app, events: model.events) }).compactMap { r, l in l.map { "\(r.app): \($0.prefix(1).lowercased() + $0.dropFirst())." } } }
            crash.points = trend
            out.append(Check(id: "crash", symbol: crashing.isEmpty ? "checkmark.shield.fill" : "bolt.trianglebadge.exclamationmark.fill",
                             title: "Crash-free, last 7 days",
                             value: (crashing.first?.percent ?? overallRate).map { String(format: "%.1f%%", $0) } ?? "All apps",
                             apps: rates.map(\.app), level: crashing.isEmpty ? .good : .bad, detail: crash))
        }

        if !failed.isEmpty || approved.contains("macjobs") || hasJobStates {
            var jobs = InfoModel(icon: .symbol("gearshape.2.fill"), tint: Brand.Category.users, title: "Mac jobs")
            jobs.paragraphs = [failed.isEmpty ? "Every watched routine ran fine today." : failed.map { EventText.describe($0) }.joined(separator: "\n")]
            out.append(Check(id: "jobs", symbol: "gearshape.2.fill", title: "Mac jobs",
                             value: failed.isEmpty ? "All ran" : failed.count == 1 ? "\(failed[0].app.map { MacJobRoutine.shortName($0) } ?? "1") failed" : "\(failed.count) failed", level: failed.isEmpty ? .good : .bad, detail: jobs))
        }

        if !look.isEmpty {
            var info = InfoModel(icon: .symbol("exclamationmark.bubble.fill"), tint: Brand.caution, title: "Needs a look")
            info.paragraphs = [look.map { e in
                let detail = e.payload[path: "detail"]?.string ?? e.payload[path: "error"]?.string
                return EventText.describe(e) + (detail.map { ". \($0)" } ?? "")
            }.joined(separator: "\n")]
            out.append(Check(id: "attention", symbol: "exclamationmark.bubble.fill", title: "Needs a look",
                             value: look.count == 1 ? (look[0].app ?? "1 thing") : "\(look.count) things",
                             apps: look.compactMap(\.app), level: .caution, detail: info))
        }

        let web = WebsiteCheck.now(down: down, ups: ups)
        if web.state != .notChecked || !approved.isDisjoint(with: ["vercel", "cloudflare", "searchconsole", "bing"]) {
            var site = InfoModel(icon: .symbol("globe"), tint: Brand.Category.users, title: "Website")
            site.paragraphs = [web.detail]
            out.append(Check(id: "site", symbol: "globe", title: "Website", value: web.headline,
                             level: web.state == .down ? .bad : .good, unknown: web.state == .notChecked, detail: site))
        }

        let account = model.snapshots("account.snapshot").first?.payload
        // The date you typed in the app (works for everyone) wins over the one a feed gives; with neither there is no row.
        if let m = MembershipDate.effective(typed: ExpiryWatch.shared.membership, feed: account?[path: "renews"]?.string),
           let c = dateCheck("member", "person.crop.circle.badge.checkmark", "Developer membership", date: m.date,
                             note: MembershipDate.note(for: m, fee: account?[path: "fee"]?.string)) { out.append(c) }
        if let c = dateCheck("cert", "key.fill", "Certificate", certificateExpiry(for: model, account: account), note: nil) { out.append(c) }
        if let devices = account?[path: "devices"]?.number {
            var info = InfoModel(icon: .symbol("iphone"), tint: Brand.Category.users, title: "Developer account")
            info.facts = [info.fact("iphone", "Devices", "\(Int(devices))"),
                          info.fact("person.2", "Team members", account?[path: "users"]?.number.map { "\(Int(safe: $0))" })].compactMap { $0 }
            out.append(Check(id: "devices", symbol: "iphone", title: "Devices", value: "\(Int(devices))", detail: info))
        }
        if let permissions, let c = permissionsCheck(permissions) { out.append(c) }
        if let c = ascWebhooksCheck(LivePurchases.shared.ascWebhookReport) { out.append(c) }
        return out
    }
}

/// The six checks as a plain list, for the status pill's popover.
struct HealthList: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your apps").font(.callout).foregroundStyle(.secondary)
            ForEach(model.healthChecks) { c in
                HStack(spacing: 8) {
                    Image(systemName: c.mark)
                        .foregroundStyle(c.tint)
                    Text(c.title)
                    Spacer()
                    Text(c.value).foregroundStyle(c.level == .good ? Brand.secondaryText : c.tint).monospacedDigit().liveNumber(c.value)
                }
                .font(.callout)
                .help(c.detail.paragraphs.first ?? "")
            }
        }
    }
}

/// What is really known about the website: a "site is down" note from a script, or the last answer of the "Watch your
/// website" routine. With neither, it says "Not checked" and how to switch the check on, never "all pages loading".
struct WebsiteCheck: Equatable {
    enum State { case up, down, notChecked }
    var state: State
    var headline: String
    var detail: String

    /// One answer of the watch routine or a `site.up` event from a script, kept per routine.
    struct Answer: Codable, Equatable {
        var at: Date
        var up: Bool
        var host: String
        /// Number of pages checked when a script reports `site.up` (nil for the built-in single-page watch or unspecified scripts).
        var pages: Int? = nil
    }
    static func key(_ routine: String) -> String { "HMSiteAnswer-\(routine)" }
    static func save(_ a: Answer, routine: String) { UserDefaults.standard.set(try? JSONEncoder().encode(a), forKey: key(routine)) }

    @MainActor static func now(down: [StoredEvent], ups: [StoredEvent] = []) -> WebsiteCheck {
        let watches = MyRoutines.read().filter { $0.does == RoutineKind.siteWatch.rawValue && $0.off != true && $0.elsewhere == nil }
        var answers = watches.compactMap { r in
            UserDefaults.standard.data(forKey: key(r.id)).flatMap { try? JSONDecoder().decode(Answer.self, from: $0) }
        }
        answers += ups.map { e in
            let pages = e.payload[path: "pages"]?.number.map { Int(safe: $0) }.flatMap { $0 > 0 ? $0 : nil }
            return Answer(at: Date(timeIntervalSince1970: Double(e.occurredAt) / 1000),
                          up: true, host: e.app ?? "Website", pages: pages)
        }
        return make(downNote: down.first.map { EventText.describe($0) }, watching: !watches.isEmpty, answers: answers)
    }

    static func make(downNote: String?, watching: Bool, answers: [Answer], now: Date = .now) -> WebsiteCheck {
        if let downNote { return WebsiteCheck(state: .down, headline: "Down", detail: downNote) }
        // An answer older than a day says nothing about now (the Mac was off, or the routine is paused).
        let fresh = answers.filter { now.timeIntervalSince($0.at) < 86_400 }.sorted { $0.at < $1.at }
        if let bad = fresh.last(where: { !$0.up }) {
            return WebsiteCheck(state: .down, headline: "Down", detail: "\(bad.host) didn't answer at \(time(bad.at)).")
        }
        if let oldest = fresh.first {
            let hosts = Array(Set(fresh.map(\.host))).sorted().joined(separator: ", ")
            let maxPages = fresh.compactMap(\.pages).max()
            let scope = if let maxPages, maxPages > 1 {
                " \(maxPages) pages checked."
            } else if maxPages == 1 || watching {
                " One page is checked, not every page."
            } else {
                ""
            }
            return WebsiteCheck(state: .up, headline: "Up", detail: "\(hosts) answered at \(time(oldest.at)).\(scope)")
        }
        return WebsiteCheck(state: .notChecked, headline: "Not checked",
                            detail: watching ? "Your website watch hasn't had an answer in the last day. It runs while Hmunmawi is open."
                                : "Nothing checks your website yet. Add \u{201C}Watch your website\u{201D} in Automations to be told when it goes down.")
    }

    private static func time(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}
