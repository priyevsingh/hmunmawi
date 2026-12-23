import AppKit
import HmunmawiCore
import SwiftUI

/// Featuring nominations for one app: your drafts and what's been sent, with Sort it for me (AI polishes the text,
/// saves a draft, or submits, each only after you confirm) and Show me how (open it in App Store Connect).
struct NominationsPart: View {
    let app: String
    let model: AppModel
    @State private var polishing: JSONValue?
    @State private var creating = false
    @State private var submitting: JSONValue?
    @State private var result: String?

    var body: some View {
        if let appID = OfferCodesPart.appID(app, model: model),
           let snap = model.snapshots("nominations.snapshot").first?.payload {
            let mine = (snap[path: "items"]?.array ?? []).filter { ($0[path: "app_ids"]?.array ?? []).contains { $0.string == appID || $0.number.map { String(Int(safe: $0)) } == appID } }   // ids as text or number
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                HStack {
                    Label { Text("Featuring nominations").foregroundStyle(.primary) } icon: { Image(systemName: "star.bubble.fill").foregroundStyle(Brand.Category.users) }
                        .font(.headline)
                    Spacer()
                    Button { creating = true } label: { Label("Sort it for me: Draft one", systemImage: "sparkles") }
                    if let url = URL(string: "https://appstoreconnect.apple.com/apps/\(appID)/distribution/nominations") {
                        Link(destination: url) { Label("Show me how", systemImage: "safari") }
                    }
                }
                .buttonStyle(.pill)
                if mine.isEmpty {
                    Text(Quips.pick(["No nominations yet. Apple's editors can't feature what they don't know about.",
                                     "Nothing nominated. Your app is being suspiciously humble."]))
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(Array(mine.enumerated()), id: \.offset) { _, n in
                    let draft = n[path: "state"]?.string == "DRAFT"
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: draft ? "pencil.circle" : "paperplane.circle.fill").foregroundStyle(draft ? Color.secondary : Brand.good)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n[path: "name"]?.string ?? "Nomination")
                            Text([draft ? "Draft" : "Sent to Apple", Self.type(n[path: "type"]?.string),
                                  n[path: "publish_start"]?.string.map { "for \(String($0.prefix(10)))" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if draft {
                            Button { polishing = n } label: { Label("Sort it for me: Polish", systemImage: "sparkles") }
                            Button { submitting = n } label: { Label("Sort it for me: Submit", systemImage: "paperplane") }
                        }
                    }
                    .buttonStyle(.pill)
                }
                if let result { Text(result).font(.callout).foregroundStyle(result.hasPrefix("Couldn") ? Brand.bad : Brand.good) }
            }
            .sheet(item: Binding(get: { polishing.map { Wrapped(v: $0) } }, set: { polishing = $0?.v })) { w in
                NominationEditor(app: app, appID: appID, existing: w.v) { params in Task { await run(params) } }
                    .buttonStyle(.pill)
            }
            .sheet(isPresented: $creating) {
                NominationEditor(app: app, appID: appID, existing: nil) { params in Task { await run(params) } }
                    .buttonStyle(.pill)
            }
            .confirmationDialog("Submit \u{201C}\(submitting?[path: "name"]?.string ?? "this nomination")\u{201D} to Apple?",
                                isPresented: Binding(get: { submitting != nil }, set: { if !$0 { submitting = nil } })) {
                Button("Sort it for me: Submit to Apple") {
                    if let id = submitting?[path: "id"] { Task { await run(.object(["fix": .string("nomination_submit"), "nomination_id": id])) } }
                }
            } message: { Text("Apple's editors will see it. You can't unsubmit from here, only in App Store Connect.") }
        }
    }

    static func type(_ t: String?) -> String? {
        switch t { case "APP_LAUNCH": "New app"; case "APP_ENHANCEMENTS": "Big update"; case "NEW_CONTENT": "New content"; default: nil }
    }

    private func run(_ params: JSONValue) async {
        let r = await model.shieldFix(params)
        result = r.ok ? r.message : "Couldn't do it: \(r.message)"
    }

    private struct Wrapped: Identifiable { let v: JSONValue; var id: String { v[path: "id"]?.string ?? "new" } }
}

/// AI drafts or polishes the pitch; you edit; confirm saves it as a draft (never submits).
private struct NominationEditor: View {
    let app: String
    let appID: String
    let existing: JSONValue?
    let save: (JSONValue) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type = "APP_ENHANCEMENTS"
    @State private var text = ""
    @State private var hints = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "Draft a featuring nomination" : "Polish this nomination").font(.title2)
            if existing == nil {
                TextField("Name, e.g. \(app) 5.0 widgets", text: $name).input(.name, $name)
                Picker("What's it for", selection: $type) {
                    Text("Big update").tag("APP_ENHANCEMENTS"); Text("New app").tag("APP_LAUNCH"); Text("New content").tag("NEW_CONTENT")
                }
            }
            TextField("What's special? A few words for the AI (optional)", text: $hints, axis: .vertical).lineLimit(2...4).input(.text(1000), $hints)
            Button(busy ? "Drafting" : "Sort it for me: Write it") { Task { await draft() } }.disabled(busy)
            TextField("The pitch Apple's editors read", text: $text, axis: .vertical).lineLimit(6...14).input(.text(4000), $text)
            if let error { Text(error).foregroundStyle(Brand.bad).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction)
                Button("Save draft") { confirming = true }.buttonStyle(.pillProminent).keyboardShortcut(.defaultAction)
                    .buttonStyle(.pillProminent).disabled(text.isEmpty || (existing == nil && name.isEmpty))
            }
        }
        .padding(22).frame(minWidth: 560, idealWidth: 640, maxWidth: 900)
        .onAppear { text = existing?[path: "description"]?.string ?? "" }
        .confirmationDialog("Save this as a draft in App Store Connect?", isPresented: $confirming) {
            Button("Save draft") {
                if let id = existing?[path: "id"] {
                    save(.object(["fix": .string("nomination_update"), "nomination_id": id, "description": .string(text)]))
                } else {
                    save(.object(["fix": .string("nomination_create"), "app_id": .string(appID), "name": .string(name),
                                  "type": .string(type), "description": .string(text)]))
                }
                dismiss()
            }
        } message: { Text("It stays a draft; nothing goes to Apple until you press Submit.") }
    }

    private func draft() async {
        busy = true; error = nil
        defer { busy = false }
        do {
            text = try await AIWriter.draft("""
            Write a featuring nomination pitch for Apple's App Store editors about the iOS app "\(app)".
            \(existing.map { "Current draft to improve:\n\($0[path: "description"]?.string ?? "")" } ?? "")
            Notes from the developer: \(hints)
            Under 1,200 characters. Concrete: what's new, who it helps, what makes it special, any Apple tech it uses well.
            No hype words like "revolutionary". Plain text.
            """).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            self.error = (error as? WireError)?.message ?? "Couldn't draft it."
        }
    }
}

/// Pure formatting and comparison math for Custom Product Page (CPP) UI cards.
enum CppCardFormatting {
    enum Window: String, CaseIterable {
        case w7 = "7d"
        case w30 = "30d"
        var label: String { self == .w7 ? "Last 7 days" : "Last 30 days" }
        var shortLabel: String { self == .w7 ? "7d" : "30d" }
    }

    struct WindowMetrics: Equatable {
        let impressions: Int
        let views: Int
        let uniqueViews: Int
        let downloads: Int
        let cvr: Double?
        let topSource: String?

        init(json: JSONValue?) {
            self.impressions = Int(safe: json?[path: "impressions"]?.number ?? 0)
            self.views = Int(safe: json?[path: "views"]?.number ?? 0)
            self.uniqueViews = Int(safe: json?[path: "unique_views"]?.number ?? 0)
            self.downloads = Int(safe: json?[path: "downloads"]?.number ?? 0)
            if let c = json?[path: "cvr"]?.number, c.isFinite {
                self.cvr = c
            } else {
                self.cvr = nil
            }
            self.topSource = json?[path: "top_source"]?.string
        }
    }

    struct PageRow: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let visible: Bool
        let url: String?
        let metrics: WindowMetrics
    }

    @MainActor
    static func appID(for app: String, model: AppModel) -> String? {
        if let id = OfferCodesPart.appID(app, model: model) { return id }
        let target = ComingSoon.shortName(app)
        func match(_ kind: String) -> String? {
            model.snapshots(kind).first {
                guard let name = $0.app else { return false }
                return name == app || ComingSoon.shortName(name).caseInsensitiveCompare(target) == .orderedSame
            }?.payload[path: "app_id"]?.string
        }
        return match("cpp_analytics.snapshot") ?? match("pagetests.snapshot")
    }

    static func percent(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite, ratio >= 0 else { return "-" }
        let pct = min(ratio * 100, 999.9)
        return String(format: "%.1f%%", pct)
    }

    static func humanSource(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "web referrer": return "Mostly from Web links"
        case "app referrer": return "From other apps"
        case "app store search": return "From App Store search"
        case "app store browse": return "From App Store browse"
        case "apple search ads": return "From Apple Search Ads"
        case "institutional purchase": return "Volume / school installs"
        default: return "From \(raw)"
        }
    }

    /// Returns a readable comparison badge vs the Default App Store page (nil if sample is too small).
    static func comparisonBadge(page: WindowMetrics, defaultPage: WindowMetrics) -> (text: String, tone: Int)? {
        guard page.views > 0 else { return nil }
        if page.views < 20 { return ("Early sample", 0) }
        guard let pCVR = page.cvr, let dCVR = defaultPage.cvr, defaultPage.views >= 20 else { return nil }
        let deltaPct = (pCVR - dCVR) * 100
        if abs(deltaPct) < 0.5 { return ("~Same as Default", 0) }
        let sign = deltaPct > 0 ? "+" : ""
        return ("\(sign)\(String(format: "%.1f", deltaPct))% vs Default", deltaPct > 0 ? 1 : -1)
    }

    /// Relative share (0...1) for the compact visual comparison bar against the highest visible CVR.
    static func barFill(cvr: Double?, maxCVR: Double) -> Double {
        guard let cvr, cvr.isFinite, cvr > 0, maxCVR > 0 else { return 0 }
        return min(1, max(0.08, cvr / maxCVR))
    }

    /// Honest empty-state explanation for Custom Product Pages when all listed `?ppid=` rows show 0 visits.
    static func emptyBannerText(window: Window, latestDate: String?, defaultViews: Int) -> String {
        let asOf = latestDate.map { " (as of \($0))" } ?? ""
        if defaultViews > 0 {
            return "No opt-in visits reported on individual custom pages in the \(window.label.lowercased())\(asOf). Your Default page recorded \(defaultViews.formatted()) views, so tracking is active - Apple hides days under ~5 opt-in visitors per page."
        }
        return "0 opt-in visits reported in the \(window.label.lowercased())\(asOf). Apple hides days under ~5 opt-in visitors, and newly approved pages can take 1-3 days to appear."
    }
}

/// Product page tests (A/B / PPO) and Custom Product Pages (CPP) with opt-in analytics, read from App Store Connect.
struct PageTestsPart: View {
    let app: String
    let model: AppModel

    @State private var window: CppCardFormatting.Window = .w30
    @State private var showAllPages = false
    @State private var showInfo = false
    @State private var enabling = false
    @State private var enableMessage: String?
    @State private var copiedPage: String?

    var body: some View {
        if let appID = CppCardFormatting.appID(for: app, model: model) {
            let testsPayload = model.snapshots("pagetests.snapshot").first(where: { $0.payload[path: "app_id"]?.string == appID })?.payload
            let analyticsPayload = model.snapshots("cpp_analytics.snapshot").first(where: { $0.payload[path: "app_id"]?.string == appID })?.payload
            let tests = testsPayload?[path: "tests"]?.array ?? []
            let pageList = (analyticsPayload?[path: "pages"]?.array?.isEmpty == false ? analyticsPayload?[path: "pages"]?.array : testsPayload?[path: "pages"]?.array) ?? []

            if !tests.isEmpty || !pageList.isEmpty {
                let state = analyticsPayload?[path: "state"]?.string ?? "not_loaded"
                let syncedDays = Int(safe: analyticsPayload?[path: "synced_days"]?.number ?? 0)
                let pendingDays = Int(safe: analyticsPayload?[path: "pending_days"]?.number ?? 0)
                let latestDate = analyticsPayload?[path: "latest_date"]?.string
                let blockedHost = analyticsPayload?[path: "blocked_host"]?.string
                let defMetrics = CppCardFormatting.WindowMetrics(json: analyticsPayload?[path: "default_page"]?[path: window.rawValue])
                let rows = sortedRows(from: pageList, window: window)
                let visibleRows = showAllPages ? rows : Array(rows.prefix(3))
                let maxCVR = max(defMetrics.cvr ?? 0, rows.compactMap(\.metrics.cvr).max() ?? 0)

                VStack(alignment: .leading, spacing: 10) {
                    Divider()
                    header(appID: appID, hasTests: !tests.isEmpty, hasPages: !pageList.isEmpty, state: state)

                    if !tests.isEmpty {
                        ForEach(Array(tests.enumerated()), id: \.offset) { _, t in
                            Text([t[path: "name"]?.string ?? "A/B Test",
                                  (t[path: "state"]?.string ?? "").replacingOccurrences(of: "_", with: " ").lowercased(),
                                  t[path: "traffic"]?.number.map { "\(Int(safe: $0))% of visitors" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.callout)
                        }
                    }

                    if !rows.isEmpty {
                        statusBanner(appID: appID, state: state, syncedDays: syncedDays, pendingDays: pendingDays,
                                     latestDate: latestDate, blockedHost: blockedHost, rows: rows, defaultViews: defMetrics.views)

                        if state == "ready" && defMetrics.views > 0 {
                            HStack(spacing: 6) {
                                Text("Default store page:")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text("\(defMetrics.views.formatted()) views · \(defMetrics.downloads.formatted()) installs · \(CppCardFormatting.percent(defMetrics.cvr)) rate (CVR)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(visibleRows) { row in
                                cppRowCard(row: row, defMetrics: defMetrics, maxCVR: maxCVR, analyticsReady: state == "ready")
                            }
                        }

                        if rows.count > 3 {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { showAllPages.toggle() }
                            } label: {
                                Text(showAllPages ? "Show fewer pages" : "Show all \(rows.count) custom pages (CPP)")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func header(appID: String, hasTests: Bool, hasPages: Bool, state: String) -> some View {
        HStack(spacing: 8) {
            Label {
                Text(hasPages && hasTests ? "Product pages (CPP) & A/B" : (hasPages ? "Custom product pages (CPP)" : "Product page tests"))
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "rectangle.split.2x1.fill").foregroundStyle(Brand.Category.web)
            }
            .font(.headline)

            Spacer(minLength: 4)

            if state == "ready" {
                HStack(spacing: 2) {
                    ForEach(CppCardFormatting.Window.allCases, id: \.rawValue) { w in
                        Button {
                            window = w
                        } label: {
                            Text(w.shortLabel)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(window == w ? Color.accentColor.opacity(0.18) : Color.clear))
                                .foregroundStyle(window == w ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(w.label)
                    }
                }
            }

            Button {
                showInfo.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("About Custom Product Page stats")
            .popover(isPresented: $showInfo, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("About Custom Product Page (CPP) stats").font(.headline)
                    Text("Compares each Custom Product Page (CPP) against your Default App Store listing.")
                    Text("Install rate (CVR) = new downloads & redownloads divided by product page views (automatic app updates excluded).")
                    Text("Apple counts users who share App Analytics (~20-30% of devices) and suppresses days with fewer than ~5 opt-in visitors for privacy.")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(14)
                .frame(width: 280)
            }

            if let url = URL(string: hasPages
                ? "https://appstoreconnect.apple.com/apps/\(appID)/distribution/ios/customproductpages"
                : "https://appstoreconnect.apple.com/apps/\(appID)/distribution/ios/product-page-optimization") {
                Link(destination: url) { Label("ASC", systemImage: "safari") }.buttonStyle(.pill)
            }
        }
    }

    @ViewBuilder
    private func statusBanner(appID: String, state: String, syncedDays: Int, pendingDays: Int,
                              latestDate: String?, blockedHost: String?, rows: [CppCardFormatting.PageRow],
                              defaultViews: Int) -> some View {
        switch state {
        case "not_enabled", "stopped_inactivity":
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(state == "stopped_inactivity"
                         ? "Apple paused App Store analytics for inactivity."
                         : "App Store analytics aren't turned on for this app yet.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button(enabling ? "Turning on..." : (state == "stopped_inactivity" ? "Resume stats" : "Turn on stats")) {
                        Task { await enableAnalytics(appID: appID) }
                    }
                    .buttonStyle(.pill)
                    .disabled(enabling)
                }
                if let enableMessage {
                    Text(enableMessage).font(.caption).foregroundStyle(enableMessage.hasPrefix("Couldn") ? Brand.bad : Brand.good)
                }
            }
        case "pending_first_report":
            Text("Analytics tracking is on. Apple delivers the first daily report within 24-48 hours.")
                .font(.callout).foregroundStyle(.secondary)
        case "blocked_host":
            Text("Apple's report used an unapproved download host (\(blockedHost ?? "unknown")). Update Hmunmawi to allow it.")
                .font(.callout).foregroundStyle(Brand.bad)
        case "ready":
            let allZero = rows.allSatisfy { $0.metrics.views == 0 && $0.metrics.downloads == 0 }
            if pendingDays > 0 {
                Text("Loading older history (\(syncedDays) days loaded, \(pendingDays) left)...")
                    .font(.caption).foregroundStyle(.secondary)
            } else if allZero {
                Text(CppCardFormatting.emptyBannerText(window: window, latestDate: latestDate, defaultViews: defaultViews))
                    .font(.caption).foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func cppRowCard(row: CppCardFormatting.PageRow, defMetrics: CppCardFormatting.WindowMetrics,
                            maxCVR: Double, analyticsReady: Bool) -> some View {
        let badge = analyticsReady ? CppCardFormatting.comparisonBadge(page: row.metrics, defaultPage: defMetrics) : nil
        let fill = analyticsReady ? CppCardFormatting.barFill(cvr: row.metrics.cvr, maxCVR: maxCVR) : 0
        let barTint: Color = {
            guard let badge else { return Brand.Category.web }
            if badge.tone > 0 { return Brand.good }
            if badge.tone < 0 { return Color.secondary }
            return Brand.Category.web
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(row.visible ? Brand.good : Color.secondary.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text(row.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(row.visible ? "Live" : "Draft")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let url = row.url, !url.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url, forType: .string)
                        copiedPage = row.name
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            if copiedPage == row.name { copiedPage = nil }
                        }
                    } label: {
                        Label(copiedPage == row.name ? "Copied" : "Copy link",
                              systemImage: copiedPage == row.name ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(copiedPage == row.name ? Brand.good : Color.accentColor)
                }
            }

            if analyticsReady {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    metricPair(value: row.metrics.views.formatted(), label: "Views")
                    metricPair(value: row.metrics.downloads.formatted(), label: "Installs")
                    metricPair(value: CppCardFormatting.percent(row.metrics.cvr), label: "CVR")
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge.text)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(badge.tone > 0 ? Brand.good : (badge.tone < 0 ? Brand.bad : Color.secondary))
                    }
                }

                if fill > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.15))
                            Capsule().fill(barTint.gradient).frame(width: g.size.width * fill)
                        }
                    }
                    .frame(height: 4)
                }

                let details = [
                    CppCardFormatting.humanSource(row.metrics.topSource),
                    row.metrics.impressions > 0 ? "\(row.metrics.impressions.formatted()) impressions" : nil,
                ].compactMap { $0 }
                if !details.isEmpty {
                    Text(details.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    @ViewBuilder
    private func metricPair(value: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.callout.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sortedRows(from list: [JSONValue], window: CppCardFormatting.Window) -> [CppCardFormatting.PageRow] {
        list.compactMap { item -> CppCardFormatting.PageRow? in
            guard let name = item[path: "name"]?.string else { return nil }
            let visible = item[path: "visible"] != .bool(false)
            let url = item[path: "url"]?.string
            let metrics = CppCardFormatting.WindowMetrics(json: item[path: window.rawValue])
            return CppCardFormatting.PageRow(name: name, visible: visible, url: url, metrics: metrics)
        }
        .sorted { a, b in
            if a.metrics.views != b.metrics.views { return a.metrics.views > b.metrics.views }
            if a.metrics.downloads != b.metrics.downloads { return a.metrics.downloads > b.metrics.downloads }
            if a.visible != b.visible { return a.visible && !b.visible }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func enableAnalytics(appID: String) async {
        enabling = true
        enableMessage = nil
        defer { enabling = false }
        let res = await model.shieldFix(.object(["fix": .string("analytics_enable"), "app_id": .string(appID)]))
        if res.ok {
            enableMessage = res.message
            await model.markCppAnalyticsRequested(app: app, appID: appID)
        } else {
            enableMessage = "Couldn't turn on stats: \(res.message)"
        }
    }
}
