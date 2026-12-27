import Foundation

/// X numbers can come from X's official API (the "x-api" connection) or from your X file (a Safari read, a bot or a
/// script). Only one is shown at a time: the newest reading wins on every page, so two sources would make the
/// numbers jump back and forth. Once the official connection is on and has read once, it is the one.
public enum XSourceChoice {
    public static let official = "x-api", file = "x"
    /// The official read runs once a day; after a day and a half without one the numbers are marked old.
    public static let oldAfter: Millis = 36 * 3_600_000

    public static func isOld(_ e: StoredEvent, now: Millis) -> Bool { e.source == official && now - e.occurredAt > oldAfter }

    /// The events the screens may use. `connected`: the official connection is approved, has its key and isn't switched off.
    public static func apply(_ events: [StoredEvent], connected: Bool, now: Millis) -> [StoredEvent] {
        let hasReading = events.contains { $0.source == official && $0.kind == "growth.x" }
        guard hasReading else { return events }
        // Switched off: its last reading must not hide a newer or only reading from your X file.
        guard connected else { return events.filter { $0.source != official } }
        return events.compactMap { e in
            if e.source == official { return isOld(e, now: now) ? aged(e) : e }
            if e.kind == "growth.x" || e.kind == "growth.x_pulse" { return e.source.hasPrefix("demo") || e.source.hasPrefix("sample") ? e : nil }
            return e.kind == "growth.x_glance" && e.source == file ? nil : e
        }
    }

    private static func aged(_ e: StoredEvent) -> StoredEvent {
        guard case .object(var p) = e.payload else { return e }
        let from = p["data_from"]?.string ?? p["as_of"]?.string ?? "an earlier day"
        if e.kind == "growth.x_pulse" { p["fresh"] = .bool(false) }
        if e.kind == "growth.x" { p["stale"] = .string("Last read \(from); see Settings → Connections → X (official API).") }
        var out = e
        out.payload = .object(p)
        return out
    }
}

/// What Hmunmawi says wherever a feature opens x.com in your Safari.
public enum XSafariNotice {
    public static let link = "https://help.x.com/en/rules-and-policies/x-automation"
    public static let warning = "X's rules don't allow apps to read or control its website, and X may suspend your account permanently. Use this at your own risk."
}
