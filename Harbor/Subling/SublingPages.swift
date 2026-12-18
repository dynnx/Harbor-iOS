import SwiftUI
import UIKit
import WebKit

/// Subling's own pages (Home, Words, Cards, Reader, Settings with its languages and Sync), run by
/// the vendored runtime exactly as in Subling's apps.
enum SublingPage: String, CaseIterable, Identifiable {
    case home = "home/home.html"
    case words = "library/library.html"
    case cards = "cards/cards.html"
    case reader = "reader/reader.html"
    case settings = "options/options.html"

    var id: String { rawValue }
    var url: URL { WebScheme.url(rawValue) }

    var title: String {
        switch self {
        case .home: "Home"
        case .words: "Words"
        case .cards: "Cards"
        case .reader: "Reader"
        case .settings: "Subling settings"
        }
    }

    var detail: String {
        switch self {
        case .home: "Today's words, streak and what to watch next"
        case .words: "Every word you've met, by how well you know it"
        case .cards: "Review the cards you've made"
        case .reader: "Paste a text and tap its words"
        case .settings: "Languages, subtitles, play modes, Anki, Sync"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .words: "character.book.closed.fill"
        case .cards: "rectangle.on.rectangle.angled.fill"
        case .reader: "text.book.closed.fill"
        case .settings: "slider.horizontal.3"
        }
    }

    static func title(for url: URL) -> String {
        allCases.first { url.path.hasSuffix($0.rawValue) }?.title ?? "Subling"
    }
}

enum SublingPages {
    /// Where the runtime sends links: the web goes to Safari, Subling's own pages open as a sheet
    /// over whatever is on screen (the player or Settings).
    @MainActor
    static func wire() {
        let runtime = SublingRuntime.shared
        runtime.openInWatch = { url in UIApplication.shared.open(url) }
        runtime.openPage = { url in present(url) }
    }

    @MainActor
    static func present(_ url: URL) {
        guard AppSettings.shared.sublingEnabled, let top = topController() else { return }
        let host = UIHostingController(rootView: SublingPageSheet(url: url))
        host.overrideUserInterfaceStyle = .dark
        top.present(host, animated: true)
    }

    @MainActor
    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// One of Subling's pages in a web view. The web view (and, with the first one, Subling's engine)
/// is only made when the page is actually shown, and let go when it leaves.
struct SublingPageView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        SublingPages.wire()
        let runtime = SublingRuntime.shared
        runtime.livePages += 1
        return runtime.makePage(url)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: ()) {
        webView.stopLoading()
        if let runtime = SublingRuntime.current {
            runtime.livePages = max(0, runtime.livePages - 1)
            runtime.store.save()
        }
        SublingRuntime.shutdownIfIdle()
    }
}

/// A page Subling opened itself (a link from the overlay or from another page).
struct SublingPageSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SublingPageView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .background(Color.canvasBase)
                .navigationTitle(SublingPage.title(for: url))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .preferredColorScheme(.dark)
    }
}

/// Settings → Subling: the switch, what it does, and Subling's own pages.
struct SublingSettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section {
                SettingToggle(title: "Subling in the player",
                              detail: "Language-learning subtitles over films and shows.",
                              isOn: $settings.sublingEnabled)
            } footer: {
                Text("Subling draws the subtitles itself: the line in the language you're learning with a translation under it, words coloured by how well you know them, and a tap on a word looks it up and can make a card. Pick a subtitle in the player's Audio & Subtitles panel as usual; subtitles from addons in your languages are read automatically. It doesn't run on live TV or in picture in picture. You can also switch it from the player's More panel while watching.")
            }
            .harborRows()

            Section {
                if settings.sublingEnabled {
                    ForEach(SublingPage.allCases) { page in
                        NavigationLink {
                            SublingPageView(url: page.url)
                                .ignoresSafeArea(edges: .bottom)
                                .background(Color.canvasBase)
                                .navigationTitle(page.title)
                                .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: page.symbol)
                                    .font(.system(size: Studio.on ? 16 : 18))
                                    .foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                                    .frame(width: Studio.on ? 24 : 32)
                                    .accessibilityHidden(true)
                                SettingLabel(title: page.title, detail: page.detail)
                            }
                        }
                    }
                } else {
                    Text("Turn Subling on to open its pages.")
                        .font(.footnote)
                        .foregroundStyle(Color.inkMuted)
                }
            } header: {
                SettingsHeader("Your words and settings")
            } footer: {
                Text("The language you learn and your own language are under Subling settings, and so is Sync, which shares your words with Subling in your browser and on your other devices. Subling keeps its data apart from Harbor's.")
            }
            .harborRows()
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle("Subling")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.sublingEnabled) { _, on in
            if !on { SublingRuntime.shutdownIfIdle() }
        }
    }
}
