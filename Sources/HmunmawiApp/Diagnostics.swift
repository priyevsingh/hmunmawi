import AppKit
import Foundation
import HmunmawiCore
import MetricKit
import os

/// Knowing when the app crashes or freezes, instead of guessing. Two sources:
/// - Apple's own crash and hang reports (MetricKit), delivered at a later launch;
/// - a freeze watchdog: if the main thread doesn't answer for more than 0.25 s, the freeze is logged.
/// Both go to the activity log (shown in the status pill) and ~/Library/Logs/Hmunmawi/app.log.
final class Diagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Diagnostics()
    private var store: Store?
    private var lastHangLog = Date.distantPast
    private let queue = DispatchQueue(label: "hmunmawi.watchdog", qos: .utility)
    private var mainThread: thread_t?

    @MainActor func start(store: Store) {
        self.store = store
        mainThread = pthread_mach_thread_np(pthread_self())
        MXMetricManager.shared.add(self)
        watch()
    }

    // MARK: Apple's reports

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads {
            for c in p.crashDiagnostics ?? [] {
                record("app.crash_report", "Hmunmawi crashed (\(c.exceptionType.map { "exception \($0)" } ?? c.signal.map { "signal \($0)" } ?? "unknown cause"))")
            }
            for h in p.hangDiagnostics ?? [] {
                record("app.hang_report", "Hmunmawi stopped responding for \(h.hangDuration.formatted())")
            }
        }
    }

    // MARK: Freeze watchdog

    private func watch() {
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            // Uptime clock: stops while the Mac sleeps, so a sleep never counts as a freeze.
            let sent = DispatchTime.now().uptimeNanoseconds, workedBefore = mainThread.map(Self.cpuSeconds) ?? nil
            let answered = DispatchSemaphore(value: 0)
            let active = Flag()
            DispatchQueue.main.async { active.value = NSApplication.shared.isActive; answered.signal() }
            if answered.wait(timeout: .now() + 0.25) == .timedOut {
                let doing = Doing.now   // the main thread is stuck, so this is still what it was on when it stopped answering
                answered.wait()   // how long the freeze really lasted
                let seconds = Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e9
                var worked: Double?
                if let before = workedBefore, let after = mainThread.map(Self.cpuSeconds) ?? nil { worked = after - before }
                // Only while you're using the app: in the background macOS slows idle apps (App Nap) on purpose.
                // At most one entry a minute, but a short freeze never hides a long one.
                if active.value, seconds >= 1 || Date().timeIntervalSince(lastHangLog) > 60 {
                    lastHangLog = Date()
                    record("app.freeze", Self.freezeText(seconds: seconds, worked: worked, doing: doing))
                }
            }
            watch()
        }
    }

    private final class Flag: @unchecked Sendable { var value = false }

    /// "The window froze for 2.62 s", and for a second or more also why it may have: what the app was on, and whether
    /// it was working itself or waiting for the Mac. Only names of steps and pages, never your data.
    static func freezeText(seconds: Double, worked: Double?, doing: String) -> String {
        let text = String(format: "The window froze for %.2f s", seconds)
        guard seconds >= 1 else { return text }
        let cause = worked.map { $0 >= seconds / 2 ? ", busy with its own work" : ", mostly waiting for the Mac" } ?? ""
        return text + cause + "; last step: \(doing)"
    }

    /// Processor time the thread has used so far.
    static func cpuSeconds(_ thread: thread_t) -> Double? {
        var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }

    private func record(_ action: String, _ text: String) {
        AppModel.logStartup(text)
        let store = store
        Task { try? await store?.appendAudit(actor: "app", action: action, subject: text) }
    }
}

/// What the main thread is on right now, in a few plain words, for the note about a long freeze.
@MainActor enum Doing {
    private nonisolated static let words = OSAllocatedUnfairLock(initialState: (page: "", step: "drawing"))
    nonisolated static var now: String { words.withLock { $0.page.isEmpty ? $0.step : "\($0.step), on \($0.page)" } }
    static func page(_ name: String) { words.withLock { $0.page = name } }
    static func step(_ name: String) { words.withLock { $0.step = name } }
}
