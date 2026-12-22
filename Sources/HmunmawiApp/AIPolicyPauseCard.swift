import HmunmawiCore
import SwiftUI

/// Manual Claude / hub AI pause controls (policy file via ai_policy.py).
///
/// Layout: the saved, live status is plain read-only text at the top (never an input). Changing the pause is a
/// separate step: "Change pause…" opens a small form (length, resume time, optional note). Indefinite pauses and
/// clearing a pause both ask for confirmation, because either one changes whether hub AI jobs run.
struct AIPolicyPauseCard: View {
    enum Length: Hashable { case untilTime, indefinitely }

    @State private var policy = AIPolicyService.shared
    @State private var watch = UsageWatch.shared
    @State private var editing = false
    @State private var length: Length = .untilTime
    @State private var pauseUntil = Date.now.addingTimeInterval(3600)
    @State private var note = ""
    @State private var confirmIndefinite = false
    @State private var confirmClear = false
    @State private var message: String?

    private var snap: AIPolicyDisplay.Snapshot {
        AIPolicyDisplay.parse(policy.statusJSON, loadFailed: policy.lastError != nil && policy.statusJSON.isEmpty)
    }

    /// A 100% Claude plan limit (weekly or session) means jobs cannot run, even if the policy file is not blocked.
    private var providerLine: String? { UsageWatch.providerPauseLine(watch.readings) }
    private var shownHeadline: String { UsageWatch.pauseHeadline(blocked: snap.blocked, policyHeadline: AIPolicyDisplay.headline(snap), readings: watch.readings) }
    private var shownBlocked: Bool { snap.blocked || providerLine != nil }

    /// Earliest concrete reset time from either the policy file or a 100%-blocked Claude reading.
    private var effectiveResetDate: Date? {
        if snap.blocked, let u = snap.effectiveUntilEpoch, u > 0, u <= 4_000_000_000 {
            let d = Date(timeIntervalSince1970: TimeInterval(u))
            if d > .now { return d }
        }
        let blockingClaude = watch.readings.filter { r in
            r.service.hasPrefix("Claude")
                && (r.usedPercent ?? 0) >= 100
                && (r.resets.map { $0 > .now } ?? false)
                && (r.read.map { Date.now.timeIntervalSince($0) < 36 * 3600 } ?? true)
        }
        return blockingClaude.compactMap(\.resets).max()
    }

    private var isIndefinitePause: Bool {
        guard snap.blocked else { return false }
        guard let u = snap.effectiveUntilEpoch, u > 0 else { return true }
        return u > 4_000_000_000
    }

    private var activeCreditLeftUSD: Double {
        Credits.shared.current
            .filter { Credits.shared.known($0) != nil }   // an amount nobody measured is not "left"
            .map { max(0, $0.amountUSD - Credits.shared.used($0)) }
            .filter { $0 > 0.01 }
            .reduce(0, +)
    }

    private var blockedProviderReadings: [UsageWatch.Reading] {
        watch.readings.filter { r in
            (r.usedPercent ?? 0) >= 100
                && (r.resets.map { $0 > .now } ?? true)
                && (r.read.map { Date.now.timeIntervalSince($0) < 36 * 3600 } ?? true)
        }
    }

    private static func compactCountdown(to date: Date, now: Date = .now) -> String {
        let secs = max(60, Int(date.timeIntervalSince(now)))
        let days = secs / 86_400
        let hours = (secs % 86_400) / 3600
        let mins = (secs % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(1, mins))m"
    }

    var body: some View {
        KitCard {
            CardHeader(symbol: "pause.circle.fill", title: "AI job pause", tint: Brand.Category.users,
                       caption: "Pause the hub's AI jobs on this Mac")

            statusBlock

            if let err = policy.lastError {
                Text(err).font(.caption).foregroundStyle(Brand.caution)
            }

            if editing { editForm } else { actionRow }

            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .task { await policy.refresh() }
        .confirmationDialog(AIPolicyDisplay.indefiniteConfirmTitle, isPresented: $confirmIndefinite, titleVisibility: .visible) {
            Button("Pause indefinitely", role: .destructive) { Task { await applyPause() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AIPolicyDisplay.indefiniteConfirmMessage)
        }
        .confirmationDialog("Clear your pause?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear my pause", role: .destructive) { Task { await clearPause() } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Hub AI jobs may start again right away. Provider limits (daily, weekly) still apply.")
        }
    }

    // MARK: Read-only status

    @ViewBuilder private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if policy.busy && policy.statusJSON.isEmpty {
                Label("Reading pause policy…", systemImage: "hourglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: shownBlocked ? "pause.circle.fill" : "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(shownBlocked ? Brand.caution : Brand.good)
                    Text(shownHeadline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(shownBlocked ? Brand.caution : Brand.Category.users)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let resetDate = effectiveResetDate {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Brand.caution)
                        Text("Resets in \(Self.compactCountdown(to: resetDate)) · \(AIPolicyDisplay.formatResetIST(resetDate))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Brand.caution.opacity(0.12), in: Capsule())
                } else if isIndefinitePause {
                    Label("Paused indefinitely · resumes only when you clear it", systemImage: "infinity")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Brand.caution)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Brand.caution.opacity(0.12), in: Capsule())
                } else if providerLine != nil {
                    Label("Reset time not in Claude usage file yet · auto-rechecks every minute", systemImage: "clock.badge.questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.quaternary.opacity(0.45), in: Capsule())
                }

                if !blockedProviderReadings.isEmpty || activeCreditLeftUSD > 0.01 {
                    HStack(spacing: 6) {
                        ForEach(blockedProviderReadings) { r in
                            let who = [r.service, r.detail].compactMap { $0 }.joined(separator: " · ")
                            let resetSuffix = r.resets.map { " · resets in \(Self.compactCountdown(to: $0))" } ?? ""
                            Label("\(who)\(resetSuffix)", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Brand.caution)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Brand.caution.opacity(0.10), in: Capsule())
                        }
                        if activeCreditLeftUSD > 0.01 {
                            Label("API Credits · $\(Int(activeCreditLeftUSD.rounded())) ready", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Brand.good)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Brand.good.opacity(0.10), in: Capsule())
                        }
                    }
                }

                ForEach(Array(AIPolicyDisplay.restrictionLines(snap).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let foot = AIPolicyDisplay.recheckFootnote(snap) {
                    Text(foot).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(shownHeadline)
    }

    // MARK: Actions (collapsed)

    @ViewBuilder private var actionRow: some View {
        HStack(spacing: 8) {
            Button { startEditing() } label: { Label("Change pause…", systemImage: "slider.horizontal.3") }
            Button { Task { await check() } } label: { Label("Check availability", systemImage: "arrow.clockwise") }
            Spacer(minLength: 0)
            if AIPolicyDisplay.hasManualPause(snap) {
                Button(role: .destructive) { confirmClear = true } label: { Label("Clear my pause", systemImage: "play.circle") }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(.top, 2)
    }

    // MARK: Edit form (expanded)

    @ViewBuilder private var editForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New pause").font(.subheadline.weight(.semibold))
            Text("A proposal only. The saved pause above stays as it is until you save.")
                .font(.caption).foregroundStyle(.secondary)

            Picker("Length", selection: $length.animation()) {
                Label("Until a date", systemImage: "calendar").tag(Length.untilTime)
                Label("Indefinitely", systemImage: "infinity").tag(Length.indefinitely)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)
            .accessibilityLabel("Pause length")

            if length == .untilTime {
                DatePicker("Resume at", selection: $pauseUntil, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                    .frame(maxWidth: 320, alignment: .leading)
            } else {
                Label(AIPolicyDisplay.indefiniteExplainer, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Brand.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextField("Note", text: $note, prompt: Text(AIPolicyDisplay.notePrompt(snap)))
                .textFieldStyle(.roundedBorder)
                .input(.text(300), $note)
                .frame(maxWidth: 420)
                .accessibilityLabel("Pause note (optional)")

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { editing = false; message = nil }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.bordered)
                if length == .indefinitely {
                    Button { confirmIndefinite = true } label: { Label("Pause indefinitely…", systemImage: "infinity") }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.caution)
                } else {
                    Button { Task { await applyPause() } } label: { Label("Save pause", systemImage: "pause.fill") }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(pauseUntil <= .now)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.quaternary))
    }

    // MARK: Behaviour

    private func startEditing() {
        let defaults = AIPolicyDisplay.manualFormDefaults(from: snap)
        length = defaults?.indefinite == true ? .indefinitely : .untilTime
        if let until = defaults?.until, until > .now { pauseUntil = until } else { pauseUntil = .now.addingTimeInterval(3600) }
        note = "" // the saved note is shown read-only above and kept unless you type a new one
        message = nil
        editing = true
    }

    private func applyPause() async {
        let why = AIPolicyDisplay.reasonToSave(typed: note, snap: snap)
        let ok: Bool
        if length == .indefinitely {
            ok = await policy.setIndefinitePause(reason: why)
        } else {
            ok = await policy.setPause(until: pauseUntil, reason: why)
        }
        message = ok ? "Pause saved." : "Couldn't save pause."
        if ok { editing = false }
        await policy.refresh()
    }

    private func clearPause() async {
        let ok = await policy.clearManualPause()
        message = ok ? "Hands-on pause cleared (provider limits still apply)." : "Couldn't clear pause."
        if ok { editing = false }
        await policy.refresh()
    }

    private func check() async {
        let ok = await policy.checkAvailability()
        message = ok ? "Policy allows a Claude job to start (provider may still refuse)." : "Still deferred by policy."
        await policy.refresh()
    }
}
