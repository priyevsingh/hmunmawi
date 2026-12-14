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

    static func statusTint(_ status: String?) -> Color {
        let s = status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if s.contains("listed") || s.contains("merged") || s.contains("published") || s.contains("live") {
            return Brand.good
        }
        if s.contains("reject") || s.contains("declin") || s.contains("closed") {
            return Brand.bad
        }
        if s.contains("submit") || s.contains("open") || s.contains("pr") {
            return Brand.Category.web
        }
        if s.contains("pend") || s.contains("wait") || s.contains("draft") || s.contains("follow") {
            return Brand.caution
        }
        return Brand.secondaryText
    }
}

/// Detail for a directory, form, forum or social listing: open or copy the link, and every field labelled.
struct ListingDetail: View {
    let item: OItem
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        let statusText = ListingFields.text(item.status, empty: "Status not recorded")
        let statusTint = ListingFields.statusTint(item.status)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.outlet).font(.title2.bold())
                Text(statusText)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(statusTint.opacity(0.16), in: Capsule())
                    .foregroundStyle(statusTint)
                Spacer()
            }
            Text("\(item.app.replacingOccurrences(of: "+", with: " & ")) · \(ListingFields.text(item.type, empty: "Type not recorded"))")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if let u = ListingFields.url(item) {
                    Button("Open listing") { NSWorkspace.shared.open(u) }
                        .buttonStyle(.pillProminent)
                    Button(copied ? "Copied" : "Copy link") {
                        if ListingFields.copyLink(item) {
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                copied = false
                            }
                        }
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
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                row("App", ListingFields.text(item.app, empty: "App not recorded"))
                row("Type", ListingFields.text(item.type, empty: "Type not recorded"))
                if !item.date.isEmpty { row("Submitted", Outreach.prettyDay(item.date)) }
                if let updated = item.updated?.trimmingCharacters(in: .whitespacesAndNewlines), !updated.isEmpty {
                    row("Updated", updated)
                }
                if let notes = item.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    row("Notes", notes)
                }
                if let followUp = item.followUp {
                    row("Follow-up", Outreach.prettyDay(followUp))
                    row("Follow-up sent", ListingFields.followUpSent(item))
                }
                if let source = item.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
                    row("Source", source)
                }
                if let contact = item.contact?.trimmingCharacters(in: .whitespacesAndNewlines), !contact.isEmpty {
                    row("Contact", contact)
                }
                if let subject = item.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty {
                    row("Subject", subject)
                }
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
    @State private var copied = false

    var body: some View {
        let statusText = ListingFields.text(item.status, empty: "Status not recorded")
        let statusTint = ListingFields.statusTint(item.status)
        HStack(alignment: .center, spacing: 10) {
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
                    Text(statusText)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(statusTint.opacity(0.15), in: Capsule())
                        .foregroundStyle(statusTint)
                        .fixedSize()
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())

            if ListingFields.url(item) != nil {
                Button {
                    if ListingFields.copyLink(item) {
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied ? Brand.good : .secondary)
                }
                .buttonStyle(.borderless)
                .help("Copy listing link")
            }
        }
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
