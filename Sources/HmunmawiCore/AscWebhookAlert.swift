import Foundation
import HmunmawiProtocol

/// A failed App Store webhook sync or daily drift check also reaches your phone (iMessage and ntfy), not only a red
/// **App Store webhooks** check and a Mac banner (3 Dec 2026). The event goes through the normal rule engine, so the
/// rule's channels, cooldown and switches apply. No secret is ever in the event.
public enum AscWebhookAlert {
    public static let kind = "asc.webhooks.failed"
    public static let ruleID = "tpl-asc-webhooks-failed"
    public static let defaultsKey = "HMAscWebhookAlertRuleAdded"

    public static func event(for report: AscWebhookSync.Report, now: Date = .now) -> Event? {
        guard !report.ok else { return nil }
        let problem = report.problem ?? report.rows.compactMap(\.problem).first ?? "A webhook delivery failed"
        let what = report.mode == .sync ? "sync" : "daily check"
        let title = "App Store webhooks need a look (\(what)): \(problem.prefix(140))"
        let day = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        return Event(source: "live", kind: kind, payload: .object([
            "title": .string(title), "problem": .string(problem), "mode": .string(report.mode.rawValue),
            "webhooks": .number(Double(report.rows.count)),
        ]), occurredAt: Millis(now.timeIntervalSince1970 * 1000), dedupeKey: "asc-webhooks-failed-\(day)-\(report.mode.rawValue)")
    }

    /// iMessage and ntfy when set up (iMessage alone otherwise); at most one every 6 hours.
    public static func rule(imessage: Bool, ntfy: Bool) -> Rule {
        var actions: [RuleAction] = []
        if imessage { actions.append(RuleAction(action: "notify", resource: "imessage")) }
        if ntfy { actions.append(RuleAction(action: "notify", resource: "ntfy")) }
        if actions.isEmpty { actions = [RuleAction(action: "notify", resource: "imessage")] }
        return Rule(id: ruleID, name: "App Store webhooks stop working", when: kind, actions: actions, priority: 2,
                    cooldownSeconds: 6 * 3600, approval: .auto, dryRun: false, enabled: true)
    }
}
