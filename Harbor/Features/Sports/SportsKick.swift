import SwiftUI

// Kick in Harbor: a channel plays in Kick's own embedded player (player.kick.com), with Kick's pop-out chat under the
// picture, the same way Twitch is shown. Kick's data API needs a registered app, so there is no "on air now" list here:
// a channel is picked by name or link and Kick's player shows whether it is live.

enum SportsKick {
    /// "name", "@name" or a kick.com link to a channel; nil for anything else (video, clip and category links included).
    static func channel(from text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("@") { t.removeFirst() }
        if let url = URL(string: t.contains("://") ? t : "https://\(t)"), let host = url.host?.lowercased(), host == "kick.com" || host == "www.kick.com" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 1 else { return nil }
            t = parts[0]
        }
        return isChannel(t) ? t.lowercased() : nil
    }

    static func isChannel(_ s: String) -> Bool {
        (1...25).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    static func url(_ channel: String) -> URL { URL(string: "https://kick.com/\(channel)")! }
}

/// "Watch a Kick channel": type a name or paste a link.
struct SportsKickRow: View {
    let watch: (SportsWebVideo) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private var channel: String? { SportsKick.channel(from: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SportsEsportsHeading(title: "Watch on Kick", note: "Type a channel name or paste a kick.com link")
            HStack(spacing: 10) {
                TextField("Channel", text: $text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focused)
                    .submitLabel(.go).onSubmit(go)
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                Button("Watch", action: go).buttonStyle(GlassPillStyle()).disabled(channel == nil)
            }
            .padding(.horizontal, Spacing.page)
            Text("Plays in Kick's own player, so their ads and quality menu stay.")
                .font(.system(size: 12)).foregroundStyle(Color.inkSubtle).padding(.horizontal, Spacing.page)
        }
    }

    private func go() {
        guard let channel else { return }
        focused = false
        watch(SportsWebVideo(url: SportsKick.url(channel), title: channel))
    }
}
