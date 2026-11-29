import Foundation

/// Which snapshot events belong on screen: hide rows from add-ons that are disconnected or not connected,
/// and keep core, built-in and sample sources.
public enum SnapshotVisibility: Sendable {
    /// Sources that are not add-ons and stay visible even when no add-on list is loaded.
    public static let builtInSources: Set<String> = ["live", "demo", "sample"]

    public static func keeps(_ source: String, disconnected: Set<String>, connectedAddOns: Set<String>,
                             knownAddOns: Set<String>) -> Bool {
        if builtInSources.contains(source) || source.hasPrefix("demo") || source.hasPrefix("sample") { return true }
        if disconnected.contains(source) { return false }
        if knownAddOns.contains(source) { return connectedAddOns.contains(source) }
        return true
    }

    public static func filter(_ events: [StoredEvent], disconnected: Set<String>, connectedAddOns: Set<String>,
                              knownAddOns: Set<String>) -> [StoredEvent] {
        events.filter { keeps($0.source, disconnected: disconnected, connectedAddOns: connectedAddOns, knownAddOns: knownAddOns) }
    }

    public static func filterCache(_ cache: [String: [StoredEvent]], disconnected: Set<String>,
                                   connectedAddOns: Set<String>, knownAddOns: Set<String>) -> [String: [StoredEvent]] {
        cache.mapValues { filter($0, disconnected: disconnected, connectedAddOns: connectedAddOns, knownAddOns: knownAddOns) }
    }
}
