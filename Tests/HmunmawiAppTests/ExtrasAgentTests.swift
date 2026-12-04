import Foundation
import Testing
@testable import HmunmawiApp
@testable import HmunmawiCore

/// Agents read Your extras with `hm extras` and set the generic ones with `hm set extras.*`; folders and the Zoho
/// reader need the Connections permission; owner-only ones are never settable.
@Suite struct ExtrasAgentTests {
    @Test func settableKeysAndChecks() {
        #expect(AgentSetting(rawValue: "extras.workspace")?.validate("~/work") == "~/work")
        #expect(AgentSetting(rawValue: "extras.workspace")?.validate("relative/path") == nil)
        #expect(AgentSetting(rawValue: "extras.key_folder")?.validate("none") == "none")
        #expect(AgentSetting(rawValue: "extras.ai_pause_card")?.validate("TRUE") == "true")
        #expect(AgentSetting(rawValue: "extras.ai_pause_card")?.validate("yes") == nil)
        #expect(AgentSetting(rawValue: "extras.time_zone")?.validate("europe/berlin") == "Europe/Berlin")
        #expect(AgentSetting(rawValue: "extras.time_zone")?.validate("Mars/Olympus") == nil)
        #expect(AgentSetting(rawValue: "extras.keychain_watcher") == nil)   // owner-only: no settable key
        #expect(AgentSetting(rawValue: "owner.safari_driver") == nil)
    }

    @Test func permissions() {
        for k in ["extras.workspace", "extras.key_folder", "extras.repos_folder", "extras.zoho_mail"] {
            #expect(AgentSetting(rawValue: k)?.action == .connections, "\(k)")
        }
        #expect(AgentSetting(rawValue: "extras.ai_pause_card")?.action == nil)
        #expect(AgentSetting(rawValue: "extras.time_zone")?.action == .routines)   // moves every routine's time
    }

    @Test func everyExtraKeyHasItsOwnDefault() {
        let extras = AgentSetting.allCases.filter(\.isExtra)
        #expect(extras.count == 6)
        #expect(Set(extras.map(\.defaultsKey)).count == 6)
        #expect(extras.allSatisfy { $0.defaultsKey.hasPrefix("HMExtras") })
        // Every settable extra is a row in the section, and the guide lists the read command.
        let ids = Set(Extras(owner: OwnerConfig(), settings: UserExtras()).items().map(\.id))
        #expect(extras.allSatisfy { ids.contains($0.rawValue) })
        #expect(AgentGuide.commands.contains { $0["name"] == "extras" && $0["needs"] == "nothing" })
        #expect(AgentGuide.text.contains("extras.time_zone"))
    }

    @Test func zohoOfferedWhenYourExtrasSayso() {
        #expect(!MailSourceKind.offered(current: .off, owner: OwnerConfig(), extras: false).contains(.zohoSafari))
        #expect(MailSourceKind.offered(current: .off, owner: OwnerConfig(), extras: true).contains(.zohoSafari))
    }

    @Test func zohoMCPOfferedOnlyWithClaudeCodeConnection() {
        #expect(!MailSourceKind.offered(current: .off, owner: OwnerConfig(), extras: false, mcp: false).contains(.zohoMCP))
        #expect(MailSourceKind.offered(current: .off, owner: OwnerConfig(), extras: false, mcp: true).contains(.zohoMCP))
        // Already picked stays offered, so Settings never shows a blank choice.
        #expect(MailSourceKind.offered(current: .zohoMCP, owner: OwnerConfig(), extras: false, mcp: false).contains(.zohoMCP))
        #expect(MailSourceKind.zohoMCP.isZoho && MailSourceKind.zohoSafari.isZoho && !MailSourceKind.imap.isZoho)
    }

    @MainActor @Test func zohoSendRoute() {
        #expect(MailSender.zohoRoute(.zohoMCP, smtpReady: true) == .zohoMCP)
        #expect(MailSender.zohoRoute(.zohoSafari, smtpReady: false) == .zohoSafari)
        #expect(MailSender.zohoRoute(.smtp, smtpReady: false) == nil)
        #expect(MailSender.zohoRoute(.mailto, smtpReady: false) == nil)
        #expect(MailSender.zohoRoute(.auto, smtpReady: true) == nil)   // Automatic prefers a working SMTP server
    }

    @Test func zohoMCPSwitchIsKnown() {
        let known = SwitchFile.catalog.first { $0.path == ["zoho_mail_mcp"] }
        #expect(known?.defaultValue == true)
    }

    @MainActor @Test func zohoMCPScriptShipsWithTheApp() {
        #expect(ZohoMCP.scriptURL != nil)
    }
}
