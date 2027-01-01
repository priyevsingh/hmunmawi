import CryptoKit
import HmunmawiCore
import SwiftUI

/// Something you approved once that this copy of the app can't confirm any more.
struct HeldApproval: Identifiable, Equatable {
    enum Kind: String { case addOn = "Connections", routine = "Routines", agents = "What agents may do", scripts = "Fix scripts and sandbox", upload = "Portal upload" }
    let kind: Kind
    let key: String
    let title: String
    let detail: String
    var id: String { kind.rawValue + "/" + key }
}

extension AppModel {
    static let approveAgainKey = "HMApproveAgain"
    static let exposedTrustKey = "HMTrustKeyB64"   // where 1.9.13 and earlier kept a copy of the key

    /// First thing after the database opens: which key signs and checks approvals. A key that also sat in preferences is
    /// replaced once, and everything it really signed is signed again with the new one.
    func startTrust(_ live: Store, restored: Bool) async -> TrustKeeper.Start {
        let d = UserDefaults.standard
        let start = TrustKeeper.start(secrets, exposed: d.string(forKey: Self.exposedTrustKey) != nil)
        await live.setEarlierTrustKey(start.earlier)
        await live.setTrustKey(start.key)
        if let mark = TrustFlags.text("audit-unreadable-through"), let sep = mark.firstIndex(of: ":"), let id = Int64(mark[..<sep]) {
            await live.setUnreadableAudit(through: id, hash: String(mark[mark.index(after: sep)...]))
        }
        var done = !start.replacing
        if start.replacing, let key = start.key, let earlier = start.earlier {
            let n = (try? await live.resignApprovals(from: earlier)) ?? 0
            AgentPolicy.shared.resign(from: earlier, to: key)
            MyRoutines.write(Routines.resigned(MyRoutines.read(), from: earlier, to: key))
            PortalPublisher.resign(from: earlier, to: key)
            if let c = try? AppConfig.load(from: configURL), d.string(forKey: "HMConfigTrustSig") == Self.configSignature(c, earlier) {
                d.set(Self.configSignature(c, key), forKey: "HMConfigTrustSig")
            }
            done = TrustKeeper.finish(key, secrets)
            Routines.shared.forgetKey()
            if done {
                try? await live.appendAudit(actor: "app", action: "trust.key_replaced", subject: "\(n) connection\(n == 1 ? "" : "s")",
                                            detail: .object(["note": .string("The approval key now lives only in the Keychain. What you had approved was signed again with a new key.")]))
            }
        }
        if done, start.replacing || start.clearExposed { d.removeObject(forKey: Self.exposedTrustKey) }
        if restored || start.needsApproval {
            await noteUnreadableLog(live, keys: [start.key, start.earlier].compactMap { $0 })
            d.set(true, forKey: Self.approveAgainKey)
        }
        return start
    }

    /// A log signed by a key this copy doesn't have can't be checked entry by entry: from here back only its chain is.
    private func noteUnreadableLog(_ live: Store, keys: [SymmetricKey]) async {
        guard !keys.isEmpty, let head = (try? await live.unreadableAuditHead(trying: keys)) ?? nil else { return }
        TrustFlags.setText("audit-unreadable-through", "\(head.id):\(head.hash)")
        await live.setUnreadableAudit(through: head.id, hash: head.hash)
    }

    /// After launch: what waits for your approval, when the key changed under it. Nothing waiting: nothing is shown.
    func findHeldApprovals() async {
        guard UserDefaults.standard.bool(forKey: Self.approveAgainKey), let live = liveStore else { heldApprovals = []; return }
        let key = Self.trustKey(secrets)
        var out: [HeldApproval] = []
        for a in (try? await live.approvalSignatures()) ?? [] where !a.ours && !Self.keptOff.contains(a.id) {
            guard let m = addOns.first(where: { $0.id == a.id })?.manifest else { continue }   // not installed any more
            let hosts = ApprovedPermissions(m).hosts
            out.append(HeldApproval(kind: .addOn, key: a.id, title: m.name,
                                    detail: hosts.isEmpty ? "No web access" : "May contact " + hosts.prefix(4).joined(separator: ", ") + (hosts.count > 4 ? " and \(hosts.count - 4) more" : "")))
        }
        for r in MyRoutines.read() where Routines.shared.state(r) == .changedOutside {
            let what = (r.params?["script"] ?? r.params?["command"] ?? r.params?["url"] ?? r.detail)
            out.append(HeldApproval(kind: .routine, key: r.id, title: r.title, detail: [MyRoutines.when(r), what].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        let policy = AgentPolicy.shared
        if policy.isHeld {
            var may = AgentAction.allCases.filter { policy.allowed.contains($0.rawValue) }.map(\.title)
            if policy.smartAutopilot { may.append("Smart Autopilot") }
            if !policy.perAgent.isEmpty { may.append("own rules for " + policy.perAgent.keys.sorted().joined(separator: ", ")) }
            out.append(HeldApproval(kind: .agents, key: "policy", title: "Allowed without asking", detail: may.isEmpty ? "Full trust for a limited time" : may.joined(separator: ", ")))
        }
        let scripts = config.healScripts ?? [:]
        if !configTrusted, config.sandboxAddOns == false || !scripts.isEmpty {
            out.append(HeldApproval(kind: .scripts, key: "config", title: scripts.isEmpty ? "Sandbox off" : "Fix scripts",
                                    detail: (scripts.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" } + (config.sandboxAddOns == false ? ["add-ons run without the sandbox"] : [])).joined(separator: ", ")))
        }
        if !PortalPublisher.command.isEmpty, PortalPublisher.wasApproved, !PortalPublisher.commandApproved {
            out.append(HeldApproval(kind: .upload, key: "command", title: "Upload command", detail: PortalPublisher.command))
        }
        heldApprovals = out
        if out.isEmpty, key != nil { UserDefaults.standard.removeObject(forKey: Self.approveAgainKey) }
    }

    /// You ticked these on the "Approve again" screen: signed with a key this copy can read. Returns what went wrong, or nil.
    func approveAgain(_ ids: Set<String>) async -> String? {
        guard let live = liveStore else { return "The database isn't open yet." }
        var key = Self.trustKey(secrets)
        if key == nil {
            key = TrustKeeper.replaceUnreadable(secrets)
            guard let key else { return "The Keychain didn't take a new key. Unlock the Mac's login keychain and try again." }
            // The marks an earlier signature left can't be read either: what is signed from here on is what you just approved.
            for f in ["trust-signed", "approvals-bound", "config-signed", "audit-signed", "listed-jobs-signed"] { TrustFlags.set(f) }
            await noteUnreadableLog(live, keys: [key])
            await live.setTrustKey(key)
        }
        guard let key else { return "The Keychain didn't answer." }
        let picked = heldApprovals.filter { ids.contains($0.id) }
        Routines.shared.forgetKey()
        _ = try? await live.resignApprovals(ids: Set(picked.filter { $0.kind == .addOn }.map(\.key)))
        let routines = Set(picked.filter { $0.kind == .routine }.map(\.key))
        MyRoutines.write(MyRoutines.read().map { r in
            guard routines.contains(r.id), Routines.cleanID(r.id) else { return r }
            var r = r; r.sig = Routines.signature(r, key: key); return r
        })
        if picked.contains(where: { $0.kind == .agents }) { AgentPolicy.shared.signCurrent(key) }
        if picked.contains(where: { $0.kind == .scripts }) {
            UserDefaults.standard.set(Self.configSignature(config, key), forKey: "HMConfigTrustSig")
            for (k, v) in config.healScripts ?? [:] { Self.pinHealScript(k, v) }
        }
        if picked.contains(where: { $0.kind == .upload }) { PortalPublisher.approve(PortalPublisher.command) }
        try? await live.appendAudit(actor: "owner", action: "trust.approved_again", subject: "\(picked.count) of \(heldApprovals.count)",
                                    detail: .object(["approved": .array(picked.map { .string("\($0.kind.rawValue): \($0.title)") })]))
        await saveAuditHead()
        UserDefaults.standard.removeObject(forKey: Self.approveAgainKey)
        heldApprovals = []
        Backups.relaunch()
        return nil
    }
}

/// One screen after the app's signature (or the Mac) changed: what you had approved, to approve once more.
struct ApproveAgainSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var off: Set<String> = []
    @State private var problem: String?
    @State private var working = false

    private var groups: [(HeldApproval.Kind, [HeldApproval])] {
        let order: [HeldApproval.Kind] = [.addOn, .routine, .agents, .scripts, .upload]
        return order.compactMap { k in
            let mine = model.heldApprovals.filter { $0.kind == k }
            return mine.isEmpty ? nil : (k, mine)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Approve again, once").font(.title2.weight(.semibold))
                Text("Hmunmawi can't read the key that signed your approvals. That happens after its signature changes or on another Mac. Nothing below runs until you approve it. Untick anything you don't recognise.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(groups, id: \.0) { kind, items in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(kind.rawValue).font(.headline)
                            ForEach(items) { item in
                                Toggle(isOn: Binding(get: { !off.contains(item.id) }, set: { if $0 { off.remove(item.id) } else { off.insert(item.id) } })) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                        Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(Brand.bad).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Not now") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(working ? "Approving…" : "Approve and restart Hmunmawi") {
                    working = true
                    Task { problem = await model.approveAgain(Set(model.heldApprovals.map(\.id)).subtracting(off)); working = false }
                }
                .keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .padding(20)
        .frame(width: 560, height: 520)
    }
}
