import HmunmawiCore
import SwiftUI

/// Shared per-launch state for Today's one-time card and the full Release Notes viewer.
@MainActor @Observable
final class WhatsNewState {
    static let shared = WhatsNewState()
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static let notes: WhatsNew.Notes? = Bundle.main.url(forResource: "WhatsNew", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(WhatsNew.decode)

    private(set) var show: WhatsNew.Show
    var showingHistory = false

    /// Read before Today writes its first "last looked", so a fresh install is told apart from an update.
    init(
        store: WhatsNew.Store = WhatsNew.Store(),
        notes: WhatsNew.Notes? = WhatsNewState.notes,
        current: String = WhatsNewState.current,
        freshInstall: Bool = LastSeen.isFirstLook
    ) {
        guard let notes else {
            self.show = .none
            return
        }
        let decided = WhatsNew.decide(notes, lastSeen: store.lastSeen, current: current, freshInstall: freshInstall)
        if decided == .none { store.markSeen(current) }   // nothing to show: this version counts as seen
        self.show = decided
    }

    func dismiss(store: WhatsNew.Store = WhatsNew.Store(), current: String = WhatsNewState.current) {
        store.markSeen(current)
        show = .none
    }
}

/// Today's one-time card: "What's new" after an update (each change with a button to its screen) or "Start here" on
/// a fresh install. Dismissed with Got it; it never comes back for the same version.
struct WhatsNewCard: View {
    @State private var state = WhatsNewState.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        switch state.show {
        case .none: EmptyView()
        case .whatsNew(let versions):
            card(title: versions.count == 1 ? "What's new in \(versions[0].version)" : "What's new since you last looked",
                 symbol: "sparkles") {
                ForEach(versions, id: \.version) { v in
                    VStack(alignment: .leading, spacing: 10) {
                        if versions.count > 1 { Text(v.version).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                        ForEach(v.items, id: \.title) { row($0) }
                    }
                }
            }
        case .startHere(let items):
            card(title: "Start here", symbol: "hand.wave") { ForEach(items, id: \.title) { row($0) } }
        }
    }

    private func card<Content: View>(title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                Button("Got it") { dismiss() }.buttonStyle(.pill)
                    .accessibilityIdentifier("whatsnew.dismiss")
            }
            content()
        }
        .padding(20)
        .contentCard(cornerRadius: 22)
    }

    private func row(_ item: WhatsNew.Item) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.body.weight(.semibold))
                Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action = item.action, let label = Self.buttonTitle(action) {
                Button(label) { open(action) }.buttonStyle(.pill)
            }
        }
    }

    /// "settings:jobs" -> "Open Jobs"; "page:automations" -> "Open Automations".
    static func buttonTitle(_ action: String) -> String? {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "settings": return "Open \(SettingsPane.from(parts[1]).title)"
        case "page": return Page(rawValue: parts[1].capitalized).map { "Open \($0.rawValue)" }
        default: return nil
        }
    }

    private func open(_ action: String) {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if parts[0] == "settings" {
            UserDefaults.standard.set(SettingsPane.from(parts[1]).rawValue, forKey: "HMSettingsTab")
            openWindow(id: "settings")
        } else if parts[0] == "page", let p = Page(rawValue: parts[1].capitalized) {
            UserDefaults.standard.set(p.rawValue, forKey: "HMPage")
        }
    }

    private func dismiss() {
        withAnimation(.snappy) { state.dismiss() }
    }
}

/// Separate recallable viewer for all bundled release notes (accessible from Settings -> About and the app menu).
struct WhatsNewHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    private var versions: [WhatsNew.Version] {
        WhatsNewState.notes?.versions ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                IconBadge(symbol: "sparkles", tint: Brand.Category.web, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Release Notes")
                        .font(.title3.weight(.semibold))
                    Text("Version \(WhatsNewState.current)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.pill)
                    .keyboardShortcut(.cancelAction)
            }

            if versions.isEmpty {
                ContentUnavailableView(
                    "No release notes yet",
                    systemImage: "sparkles",
                    description: Text("Release notes will appear here when bundled with the app.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(versions, id: \.version) { v in
                            versionCard(v)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 420, idealHeight: 540)
    }

    private func versionCard(_ v: WhatsNew.Version) -> some View {
        let isCurrent = WhatsNew.compare(v.version, WhatsNewState.current) == .orderedSame
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("v\(v.version)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                if isCurrent {
                    Text("Current")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Brand.Category.web)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Brand.Category.web.opacity(0.14), in: Capsule())
                }
                Spacer()
            }

            ForEach(v.items, id: \.title) { item in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let action = item.action, let label = WhatsNewCard.buttonTitle(action) {
                        Button(label) { open(action) }
                            .buttonStyle(.pill)
                            .controlSize(.small)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
        )
    }

    private func open(_ action: String) {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if parts[0] == "settings" {
            UserDefaults.standard.set(SettingsPane.from(parts[1]).rawValue, forKey: "HMSettingsTab")
            openWindow(id: "settings")
        } else if parts[0] == "page", let p = Page(rawValue: parts[1].capitalized) {
            UserDefaults.standard.set(p.rawValue, forKey: "HMPage")
        }
        dismiss()
    }
}
