import HmunmawiCore
import SwiftUI

extension SafariAuto {
    /// Closes the tabs the app could not tell from yours, after checking each one again. Holds the Safari lock so no job
    /// moves tabs meanwhile. Returns how many are gone, and whether Safari was busy with a job.
    static func closeAllUnmatched() async -> (closed: Int, busy: Bool) {
        let lock = Lock()
        do { try await lock.acquire(timeout: 20) } catch { return (0, true) }
        defer { lock.release() }
        var closed = 0
        for e in unmatchedTabs where await closeUnmatched(e) { closed += 1 }
        return (closed, false)
    }
}

/// Automations: shown only when a job left a Safari tab behind that the app can't safely tell from one of yours. Tabs it
/// can recognise are closed by themselves; this one waits for your OK.
struct LeftoverTabsCard: View {
    var isActiveTab: Bool = true
    @State private var tabs = SafariAuto.unmatchedTabs
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        Group {
            if !tabs.isEmpty || note != nil {
                KitCard {
                    CardHeader(symbol: "safari", title: "Leftover Safari tabs", tint: Brand.caution,
                               caption: tabs.isEmpty ? nil : "\(tabs.count) to look at")
                    ForEach(tabs, id: \.tag) { t in
                        HStack(spacing: 8) {
                            Text(t.origin.replacingOccurrences(of: "https://", with: "")).fontWeight(.medium)
                            Text("opened by \(t.job.replacingOccurrences(of: "_", with: " "))").foregroundStyle(.secondary)
                            Spacer()
                            Text(Date(timeIntervalSince1970: t.at).formatted(date: .omitted, time: .shortened))
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if !tabs.isEmpty {
                        Text("A job opened these tabs and could not close them. They look like tabs of your own, so Hmunmawi waits for your OK instead of guessing.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button(busy ? "Closing…" : "Close them") { close() }.buttonStyle(.pill).disabled(busy)
                            if busy { ProgressView().controlSize(.small) }
                        }
                    }
                    if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
                }
            }
        }
        .task(id: isActiveTab) {
            guard isActiveTab else { return }
            while !Task.isCancelled {
                tabs = SafariAuto.unmatchedTabs
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func close() {
        busy = true
        Task {
            let r = await SafariAuto.closeAllUnmatched()
            busy = false
            tabs = SafariAuto.unmatchedTabs
            note = r.busy ? "Safari is busy with a job right now. Try again in a minute."
                : r.closed > 0 ? "Closed \(r.closed) tab\(r.closed == 1 ? "" : "s")." : (tabs.isEmpty ? nil : "These tabs changed, so they were left alone.")
        }
    }
}
