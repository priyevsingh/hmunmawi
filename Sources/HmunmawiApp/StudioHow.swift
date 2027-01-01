import SwiftUI

/// The Studio page's short picture of who does what, and which account is used where.
struct StudioHow: View {
    let studio: StudioModel
    @AppStorage("HMStudioHowOpen") private var open = true
    @AppStorage("HMStudioYouTube") private var youTube = false
    @AppStorage("HMStudioWay") private var way = "site"
    @AppStorage(StudioPrefs.flowWayKey) private var flowWay = "auto"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { open.toggle() } label: {
                HStack { Text("How it works").font(.headline); Image(systemName: open ? "chevron.up" : "chevron.down").imageScale(.small).foregroundStyle(.secondary) }
            }
            .buttonStyle(.plain).accessibilityIdentifier("studio.how").accessibilityValue(open ? "Shown" : "Hidden")
            if open {
                KitCard { StudioHowCard(site: studio.site?.name ?? "the video website", withKey: way == "key", itself: studio.site?.id == "flow" && flowWay != "hand", channel: youTube ? studio.channelName ?? "your channel" : nil) }
            }
        }
    }
}

/// Only words and symbols: nothing here is read or changed.
struct StudioHowCard: View {
    let site: String
    let withKey: Bool
    /// Studio works on the website itself.
    var itself = false
    /// Nil while YouTube isn't connected.
    let channel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            lane("1", "Make the clips", withKey ? "With your own key" : "On \(site), using the account you are signed in to there",
                 withKey ? [("hand.tap", "You see the price and say yes"), ("sparkles", "Studio orders the clips, paid by your key"), ("film.stack", "The clips arrive")]
                 : itself ? [("hand.tap", "You press start"), ("cursorarrow.click", "Studio works there in Safari"), ("eye", "You check the picture"), ("film.stack", "The clips arrive")]
                         : [("doc.on.doc", "Studio copies the text"), ("sparkles", "You press create"), ("arrow.down.circle", "You download"), ("film.stack", "Studio takes the files")])
            Divider()
            lane("2", channel == nil ? "Keep the video" : "Publish on YouTube", channel.map { "Always \($0), from inside Hmunmawi" } ?? "YouTube isn't connected",
                 channel == nil ? [("wand.and.stars", "Studio finishes it"), ("eye", "You watch it"), ("externaldrive", "Saved on this Mac")]
                                : [("wand.and.stars", "Studio finishes it"), ("eye", "You watch it"), ("checkmark.circle", "You say yes"), ("calendar", "Public on your days")])
            if !withKey {
                Label(itself ? "Studio reads your credits there before it starts anything and never buys any. Leave the mouse alone while it clicks. Prefer to do it yourself? Choose By hand in Studio settings."
                                     : channel == nil ? "Studio can't see your credits. Choose your account and enter what's left."
                                     : "Switching accounts on \(site) doesn't change your YouTube channel. Studio can't see your credits: choose your account and enter what's left.",
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lane(_ number: String, _ title: String, _ account: String, _ steps: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number). \(title)").font(.callout.weight(.semibold))
                Text(account).font(.callout).foregroundStyle(Color.accentColor)
            }
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    if i > 0 { Image(systemName: "arrow.right").foregroundStyle(.tertiary).padding(.top, 12).accessibilityHidden(true) }
                    VStack(spacing: 6) {
                        Image(systemName: step.0).font(.title3).foregroundStyle(Color.accentColor).frame(width: 40, height: 40)
                            .background(Circle().fill(Color.accentColor.opacity(0.12))).accessibilityHidden(true)
                        Text(step.1).font(.caption).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
