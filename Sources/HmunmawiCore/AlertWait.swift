import Foundation

/// Alerts one channel is holding because the service refuses them for now (ntfy.sh's free daily limit, or too busy).
/// Read from the queue, so it is true whatever the activity log still remembers, and gone once they are sent.
public struct AlertWait: Equatable, Sendable {
    public var resource: String
    public var count: Int
    /// The next try: just after the limit resets, or a few minutes for a busy server.
    public var until: Date
    /// True for a used-up daily limit, false for a server that is only busy.
    public var limit: Bool

    public init(resource: String, count: Int, until: Date, limit: Bool) {
        self.resource = resource; self.count = count; self.until = until; self.limit = limit
    }

    /// Error codes that mean "nothing was sent, ask again later".
    static let limitCode = "ntfy_limit", busyCode = "ntfy_busy"

    /// "07:40" today, "Mon 07:40" on another day.
    func time(now: Date, calendar: Calendar) -> String {
        let t = until.formatted(date: .omitted, time: .shortened)
        return calendar.isDate(until, inSameDayAs: now) ? t : "\(until.formatted(.dateTime.weekday(.abbreviated))) \(t)"
    }

    /// Short, for the health line: "daily limit used up, 2 alerts wait until 07:40".
    public func short(now: Date = .now, calendar: Calendar = .current) -> String {
        (limit ? "daily limit used up, " : "busy, ") + (count == 1 ? "1 alert waits" : "\(count) alerts wait")
            + " until \(time(now: now, calendar: calendar))"
    }

    /// The whole story, for the connection's row in Settings.
    public func long(now: Date = .now, calendar: Calendar = .current) -> String {
        let next = "\(count == 1 ? "1 alert waits and goes" : "\(count) alerts wait and go") out after \(time(now: now, calendar: calendar))."
        return limit
            ? "ntfy.sh allows a set number of free messages a day per internet address, and yours are used up (others can share your address). \(next)"
            : "ntfy.sh is busy and refused the last alert. \(next)"
    }
}
