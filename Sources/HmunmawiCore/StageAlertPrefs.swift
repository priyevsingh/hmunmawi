import Foundation
import HmunmawiProtocol

/// Which App Store stage changes should also go to iMessage and ntfy. Mac banners use the existing "Build" kind.
public struct StageAlertPrefs: Codable, Equatable, Sendable {
    public var phone: [String: Bool]

    public static let defaultsKey = "HMStageAlertPrefs"

    public init(phone: [String: Bool] = [:]) { self.phone = phone }

    public static var current: StageAlertPrefs {
        let d = UserDefaults.standard.data(forKey: defaultsKey)
        return d.flatMap { try? JSONDecoder().decode(StageAlertPrefs.self, from: $0) } ?? StageAlertPrefs()
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    public func phoneEnabled(_ group: ReleaseStage.PhoneGroup) -> Bool {
        phone[group.rawValue] ?? group.phoneOnByDefault
    }

    public mutating func setPhone(_ group: ReleaseStage.PhoneGroup, enabled: Bool) {
        phone[group.rawValue] = enabled
    }

    /// Rules that send a stage change to iMessage and ntfy. Waiting for review is added but left off until you switch it on.
    public static func rules(imessage: Bool, ntfy: Bool, prefs: StageAlertPrefs = .current) -> [Rule] {
        var actions: [RuleAction] = []
        if imessage { actions.append(RuleAction(action: "notify", resource: "imessage")) }
        if ntfy { actions.append(RuleAction(action: "notify", resource: "ntfy")) }
        if actions.isEmpty { actions = [RuleAction(action: "notify", resource: "imessage")] }
        return ReleaseStage.PhoneGroup.allCases.map { group in
            Rule(id: group.ruleID, name: "App Store: \(group.title)", when: ReleaseStage.stageKind,
                 conditions: [Condition(field: "state", op: .oneOf, value: .array(group.states.map { .string($0) }))],
                 actions: actions, priority: 2, cooldownSeconds: 30 * 60, approval: .auto, dryRun: false,
                 enabled: prefs.phoneEnabled(group))
        }
    }
}
