import AppKit
import SwiftUI

/// Labels for listing fields: a missing value is a short phrase, never a blank or a zero.
enum ListingFields {
    static let noPublicPage = "No public page yet"

    static func text(_ value: String?, empty: String) -> String {
        let t = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? empty : t
    }

    static func followUpSent(_ item: OItem) -> String {
        if let on = item.followedUpOn, !on.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Sent on \(Outreach.prettyDay(on))"
        }
        if item.followedUpOn != nil { return "Sent (date not recorded)" }
        if item.followUp != nil { return "Not sent" }
        return "No follow-up"
    }

    static func url(_ item: OItem) -> URL? {
        let raw = item.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty, let u = URL(string: raw), let scheme = u.scheme, scheme == "http" || scheme == "https" else {
            return nil
        }
        return u
    }

    @discardableResult
    static func copyLink(_ item: OItem) -> Bool {
        guard let u = url(item) else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.absoluteString, forType: .string)
        return true
    }
}

/// Detail for a directory, form, forum or social listing: open or copy the link, and every field labelled.
struct ListingDetail: View {
    let item: OItem
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.outlet).font(.title2.bold())
            Text("\(item.app.replacingOccurrences(of: "+", with: " & ")) · \(ListingFields.text(item.type, empty: "Type not recorded")) · \(ListingFields.text(item.status, empty: "Status not recorded"))")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if let u = ListingFields.url(item) {
                    Button("Open listing") { NSWorkspace.shared.open(u) }
                        .buttonStyle(.pillProminent)
                    Button(copied ? "Copied" : "Copy link") {
                        if ListingFields.copyLink(item) { copied = true }
                    }
                    .buttonStyle(.pill)
                } else {
                    Button("Open listing") {}
                        .buttonStyle(.pill)
                        .disabled(true)
                        .accessibilityLabel("Open listing, \(ListingFields.noPublicPage)")
                    Text(ListingFields.noPublicPage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Copy link") {}
                        .buttonStyle(.pill)
                        .disabled(true)
                        .help(ListingFields.noPublicPage)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                row("Status", ListingFields.text(item.status, empty: "Status not recorded"))
                row("App", ListingFields.text(item.app, empty: "App not recorded"))
                row("Type", ListingFields.text(item.type, empty: "Type not recorded"))
                row("Submitted", item.date.isEmpty ? "Not recorded" : Outreach.prettyDay(item.date))
                row("Updated", ListingFields.text(item.updated, empty: "Not recorded"))
                row("Notes", ListingFields.text(item.notes, empty: "None"))
                row("Follow-up", item.followUp.map { Outreach.prettyDay($0) } ?? "None")
                row("Follow-up sent", ListingFields.followUpSent(item))
                row("Source", ListingFields.text(item.source, empty: "Not recorded"))
                row("Contact", ListingFields.text(item.contact, empty: "None"))
                row("Subject", ListingFields.text(item.subject, empty: "None"))
                if let u = ListingFields.url(item) {
                    GridRow {
                        Text("Link").gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                        Link(u.absoluteString, destination: u)
                            .font(.callout)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    row("Link", ListingFields.noPublicPage)
                }
            }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.pillProminent) }
        }
        .padding(22)
        .frame(width: 560)
    }

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .gridColumnAlignment(.trailing)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

/// A Log / Outreach listing row: opens detail on click, Copy link on right-click.
struct ListingRow: View {
    let item: OItem
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.outlet).fixedSize(horizontal: false, vertical: true)
                    Text(item.app.replacingOccurrences(of: "+", with: " & "))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let u = ListingFields.url(item) {
                        Text(u.absoluteString)
                            .font(.callout)
                            .foregroundStyle(Brand.Category.web)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                Text(ListingFields.text(item.status, empty: "Status not recorded"))
                    .font(.callout).foregroundStyle(Brand.secondaryText).fixedSize()
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the listing detail")
        .contextMenu { copyLinkMenu(for: item) }
    }
}

@ViewBuilder func copyLinkMenu(for item: OItem) -> some View {
    if ListingFields.url(item) != nil {
        Button("Copy link") { ListingFields.copyLink(item) }
    } else {
        Button("Copy link") {}
            .disabled(true)
        Text(ListingFields.noPublicPage)
    }
}
