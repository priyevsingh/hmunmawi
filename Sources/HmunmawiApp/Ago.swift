import Foundation
import Observation
import SwiftUI

/// A clock that ticks once a minute. Leaf `AgoText` views read it so only the timestamp label redraws every minute
/// instead of an entire dashboard page.
final class MinuteClock: Observable, @unchecked Sendable {
    static let shared = MinuteClock()

    private let registrar = ObservationRegistrar()
    private let lock = NSLock()
    private var ticks = 0
    private let timer: DispatchSourceTimer

    /// How many minutes have passed since launch; reading it is what ties a view to the clock.
    var minute: Int {
        registrar.access(self, keyPath: \.minute)
        return lock.withLock { ticks }
    }

    private init() {
        timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
    }

    func tick() {
        registrar.withMutation(of: self, keyPath: \.minute) { lock.withLock { ticks += 1 } }
    }
}

/// "21 hours ago", "yesterday", "in 3 hours": one way to say how far a moment is from now, everywhere in the app.
enum Ago {
    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var formatters: [String: RelativeDateTimeFormatter] = [:]

    private static func formatter(locale: Locale) -> RelativeDateTimeFormatter {
        cacheLock.withLock {
            if let cached = formatters[locale.identifier] { return cached }
            let f = RelativeDateTimeFormatter()
            f.locale = locale
            f.dateTimeStyle = .named
            f.unitsStyle = .full
            formatters[locale.identifier] = f
            return f
        }
    }

    /// Measured from `now`. `clampFuture` turns a moment a little in the future (a sender's clock ahead of the Mac's)
    /// into "now" instead of "in 3 seconds"; leave it off for dates that really are ahead (a reset, an expiry).
    static func text(_ date: Date, now: Date, clampFuture: Bool = false, locale: Locale = .current) -> String {
        formatter(locale: locale).localizedString(for: clampFuture ? min(date, now) : date, relativeTo: now)
    }

    /// Measured from this moment, and redrawn every minute when called from a view's body.
    static func text(_ date: Date, clampFuture: Bool = false) -> String {
        _ = MinuteClock.shared.minute
        return text(date, now: .now, clampFuture: clampFuture)
    }

    /// The same for an event's time in milliseconds.
    static func text(millis: Int64, clampFuture: Bool = true) -> String {
        text(Date(timeIntervalSince1970: Double(millis) / 1000), clampFuture: clampFuture)
    }
}

/// Leaf view for a greeting/header line that updates once a minute without redrawing its parent page.
struct MinuteHeaderText: View {
    let prefix: String
    let since: Date
    let firstLook: Bool
    let latestMillis: Int64?

    var body: some View {
        let _ = MinuteClock.shared.minute
        let now = Date.now
        let when = Ago.text(since, now: now)
        let latestText = latestMillis.map {
            " · updated \(Ago.text(Date(timeIntervalSince1970: Double($0) / 1000), now: now, clampFuture: true))"
        } ?? ""
        Text("\(prefix)\(firstLook ? "" : " · last looked \(when)")\(latestText)")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

/// Leaf view for a single relative timestamp so 60s `MinuteClock` ticks never redraw its parent row.
struct AgoLabel: View {
    let millis: Int64

    var body: some View {
        Text(Ago.text(millis: millis))
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
