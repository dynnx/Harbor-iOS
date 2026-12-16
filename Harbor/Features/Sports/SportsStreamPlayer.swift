import SafariServices
import SwiftUI
import WebKit

// Twitch and YouTube inside Harbor: each site's own embedded player (the only player either allows) on a Harbor screen,
// with Twitch chat under the picture. Anything that isn't a video still opens as a page.

/// A stream, replay or page to show over the app.
struct SportsWebVideo: Identifiable, Hashable {
    enum Kind: Hashable {
        case twitch(login: String)
        case youtube(id: String, start: Int)
        case page
    }

    var url: URL
    var title: String
    var kind: Kind
    var id: String { url.absoluteString }

    init(url: URL, title: String = "") {
        self.url = url
        self.title = title
        kind = Self.kind(of: url)
    }

    static func twitch(_ channel: SportsTwitchChannel) -> SportsWebVideo { .init(url: channel.url, title: channel.name) }
    static func youtube(_ video: SportsEsportsGame.Video, title: String = "") -> SportsWebVideo? {
        URL(string: "https://www.youtube.com/watch?v=\(video.youtubeID)" + (video.start > 0 ? "&t=\(video.start)s" : "")).map { .init(url: $0, title: title) }
    }

    /// twitch.tv/<channel> and YouTube watch, short and embed links play here; everything else is a page.
    private static func kind(of url: URL) -> Kind {
        let host = (url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "").replacingOccurrences(of: "m.", with: "")
        let parts = url.pathComponents.filter { $0 != "/" }
        let safe = { (s: String) in !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } }
        if host == "twitch.tv", parts.count == 1, safe(parts[0]), !parts[0].contains("-") {
            return .twitch(login: parts[0].lowercased())
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let start = query.first { $0.name == "t" || $0.name == "start" }?.value.flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) } ?? 0
        var youtubeID: String?
        if host == "youtube.com" || host == "youtube-nocookie.com" {
            if parts.first == "watch" { youtubeID = query.first { $0.name == "v" }?.value }
            else if ["embed", "live", "shorts"].contains(parts.first ?? ""), parts.count > 1 { youtubeID = parts[1] }
        } else if host == "youtu.be", let first = parts.first { youtubeID = first }
        if let youtubeID, youtubeID.count == 11, safe(youtubeID) { return .youtube(id: youtubeID, start: start) }
        return .page
    }
}

extension View {
    func sportsWebPlayer(_ video: Binding<SportsWebVideo?>) -> some View {
        fullScreenCover(item: video) { item in
            switch item.kind {
            case .page: SportsWebPage(url: item.url).ignoresSafeArea()
            default: SportsStreamScreen(video: item)
            }
        }
    }
}

/// Opens the Twitch app on a channel, for anyone signed in there. Falls back to the page.
@MainActor
func openTwitchApp(_ channel: SportsTwitchChannel) { openTwitchApp(login: channel.login) }

@MainActor
func openTwitchApp(login: String) {
    guard let app = URL(string: "twitch://stream/\(login)"), let page = URL(string: "https://www.twitch.tv/\(login)") else { return }
    UIApplication.shared.open(app) { opened in
        if !opened { Task { @MainActor in await UIApplication.shared.open(page) } }
    }
}

// MARK: - Screen

/// The picture on top, then (for Twitch) the chat. Turned sideways, the picture fills the screen.
struct SportsStreamScreen: View {
    let video: SportsWebVideo
    @Environment(\.dismiss) private var dismiss
    @State private var store = SportsEsportsStore.shared
    @State private var showsChat = true
    /// A second Twitch channel beside the first, muted until its own player is unmuted.
    @State private var second: String?
    @State private var alerts = SportsLiveAlerts.shared

    private var login: String? { if case .twitch(let login) = video.kind { login } else { nil } }
    private var channel: SportsTwitchChannel? { login.flatMap { l in SportsTwitch.channels.first { $0.login == l } } }
    private var name: String { video.title.isEmpty ? channel?.name ?? login ?? "Video" : video.title }
    private var onAir: Bool { login.map { store.liveChannels?.contains($0) == true } ?? false }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            VStack(spacing: 0) {
                if !wide { bar }
                if let second, wide {
                    HStack(spacing: 2) {
                        SportsEmbedView(page: .player(video.kind)).background(.black)
                        SportsEmbedView(page: .player(.twitch(login: second), muted: true)).id(second).background(.black)
                    }
                } else {
                    SportsEmbedView(page: .player(video.kind))
                        .aspectRatio(wide ? nil : 16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
                        .background(.black)
                }
                if !wide, let second {
                    secondBar(second)
                    SportsEmbedView(page: .player(.twitch(login: second), muted: true)).id(second)
                        .aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity).background(.black)
                    Text("The second stream starts muted. Tap its speaker to hear it.")
                        .font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle).padding(Spacing.page)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if !wide {
                    if let login, showsChat {
                        SportsEmbedView(page: .chat(login: login))
                            .overlay(alignment: .top) { Rectangle().fill(Color.edgeSoft).frame(height: 1) }
                    } else {
                        details.frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if wide { closeButton.padding(.leading, 12).padding(.top, 8) }
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .onAppear { PlayerOrientation.readerOpened(rotates: true) }
        .onDisappear { PlayerOrientation.readerClosed() }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 38, height: 38).background(.black.opacity(0.55), in: Circle())
        }
        .accessibilityLabel("Close")
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink)
                    .frame(width: 40, height: 40).background(Color.surface, in: Circle())
            }
            .accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                HStack(spacing: 6) {
                    if onAir {
                        Text("LIVE").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.danger, in: Capsule())
                    }
                    Text(login != nil ? "Twitch" : "YouTube").font(.system(size: 12.5)).foregroundStyle(Color.inkMuted)
                }
            }
            Spacer(minLength: 8)
            addSecond
            if let login {
                let on = alerts.follows(login)
                Button { Task { await alerts.toggle(login) } } label: {
                    Image(systemName: on ? "bell.fill" : "bell").font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? Color.accent : Color.ink)
                        .frame(width: 40, height: 40).background(Color.surface, in: Circle())
                }
                .accessibilityLabel(on ? "Stop live alerts for \(name)" : "Tell me when \(name) goes live")
            }
            if login != nil, second == nil {
                Button { withAnimation(.harbor()) { showsChat.toggle() } } label: {
                    Image(systemName: showsChat ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(showsChat ? Color.accent : Color.ink)
                        .frame(width: 40, height: 40).background(Color.surface, in: Circle())
                }
                .accessibilityLabel(showsChat ? "Hide chat" : "Show chat")
            }
            Menu {
                if let login {
                    Button("Open in the Twitch app", systemImage: "arrow.up.forward.app") { openTwitchApp(login: login) }
                } else {
                    Button("Open in YouTube", systemImage: "arrow.up.forward.app") { UIApplication.shared.open(video.url) }
                }
                ShareLink(item: video.url) { Label("Share", systemImage: "square.and.arrow.up") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink)
                    .frame(width: 40, height: 40).background(Color.surface, in: Circle())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, Spacing.page).padding(.vertical, 8)
    }

    /// Picks an official channel that is on air now to watch alongside.
    private var addSecond: some View {
        let others = SportsTwitch.channels.filter { store.liveChannels?.contains($0.login) == true && $0.login != login && $0.login != second }
        return Menu {
            if others.isEmpty {
                Text("No other official channel is live right now")
            } else {
                Section("Watch two at once") {
                    ForEach(others) { channel in
                        Button(channel.name) { withAnimation(.harbor()) { second = channel.login } }
                    }
                }
            }
        } label: {
            Image(systemName: "rectangle.split.1x2").font(.system(size: 15, weight: .semibold)).foregroundStyle(second == nil ? Color.ink : Color.accent)
                .frame(width: 40, height: 40).background(Color.surface, in: Circle())
        }
        .accessibilityLabel("Add a second stream")
    }

    private func secondBar(_ login: String) -> some View {
        HStack(spacing: 10) {
            Text(SportsTwitch.channels.first { $0.login == login }?.name ?? login).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
            Text("Second stream").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
            Spacer()
            Button { withAnimation(.harbor()) { second = nil } } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.ink).frame(width: 32, height: 32).background(Color.surface, in: Circle())
            }
            .accessibilityLabel("Close the second stream")
        }
        .padding(.horizontal, Spacing.page).padding(.vertical, 6)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(login != nil ? "Chat is hidden. Turn the phone sideways for a bigger picture." : "Turn the phone sideways for a bigger picture.")
                .font(.system(size: 13.5)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            Text("Plays in \(login != nil ? "Twitch" : "YouTube")'s own player, so their ads and quality menu stay.")
                .font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle).fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.page)
    }
}

// MARK: - Web views

/// One embedded player or chat. Links that lead out of it open in Safari instead of replacing the picture.
private struct SportsEmbedView: UIViewRepresentable {
    enum Page: Equatable {
        case player(SportsWebVideo.Kind, muted: Bool = false)
        case chat(login: String)
    }
    let page: Page

    /// Twitch only plays inside a page whose address it is told about ("parent"); a local page counts.
    private static let twitchBase = URL(string: "https://localhost/")!
    /// YouTube wants to know which app embeds it.
    private static var youtubeBase: URL { URL(string: "https://\(Bundle.main.bundleIdentifier ?? "harbor.app")/")! }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true
        config.preferences.isElementFullscreenEnabled = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.backgroundColor = .black
        if case .chat = page { view.scrollView.isScrollEnabled = true } else { view.scrollView.isScrollEnabled = false }
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        load(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        // Stops the sound at once instead of when the view is freed.
        view.pauseAllMediaPlayback()
        view.loadHTMLString("", baseURL: nil)
    }

    private func load(_ view: WKWebView) {
        let frame: String, base: URL
        switch page {
        case .player(.twitch(let login), let muted):
            frame = "https://player.twitch.tv/?channel=\(login)&parent=localhost&autoplay=true&muted=\(muted)"
            base = Self.twitchBase
        case .player(.youtube(let id, let start), let muted):
            frame = "https://www.youtube.com/embed/\(id)?playsinline=1&autoplay=1&rel=0&modestbranding=1\(start > 0 ? "&start=\(start)" : "")\(muted ? "&mute=1" : "")"
            base = Self.youtubeBase
        case .chat(let login):
            frame = "https://www.twitch.tv/embed/\(login)/chat?parent=localhost&darkpopout"
            base = Self.twitchBase
        case .player(.page, _):
            return
        }
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style>
        </head><body><iframe src="\(frame)" allow="autoplay; fullscreen; picture-in-picture; encrypted-media" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe></body></html>
        """
        view.loadHTMLString(html, baseURL: base)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// The embed's own frames may load anything; a tap that would take the whole page elsewhere opens in Safari.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let isMain = action.targetFrame?.isMainFrame ?? true
            if isMain, action.navigationType == .linkActivated || action.targetFrame == nil, let url = action.request.url, url.scheme?.hasPrefix("http") == true {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        /// "Watch on Twitch" and similar open a new window; send those to Safari too.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, url.scheme?.hasPrefix("http") == true { UIApplication.shared.open(url) }
            return nil
        }
    }
}

/// A page that isn't a video, such as the publisher's own match page.
private struct SportsWebPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.barCollapsingEnabled = true
        let page = SFSafariViewController(url: url, configuration: config)
        page.dismissButtonStyle = .close
        page.preferredControlTintColor = UIColor(Color.accent)
        return page
    }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}
