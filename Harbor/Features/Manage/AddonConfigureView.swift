import SwiftUI
import WebKit

/// An addon's own `/configure` page in a web view. When the page hands back a personalised
/// `stremio://…/manifest.json` link (Install button, new window, script redirect or clipboard copy),
/// Harbor intercepts it and shows the install confirmation instead of leaving the app.
struct AddonConfigureView: View {
    private let configureURL: URL
    private let name: String
    private let onInstalled: (() -> Void)?

    @State private var model = ConfigureWebModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(addon: Addon, onInstalled: (() -> Void)? = nil) {
        self.init(configureURL: addon.configureURL ?? URL(string: addon.transportUrl) ?? URL(string: "about:blank")!,
                  name: addon.manifest.name, onInstalled: onInstalled)
    }

    init(configureURL: URL, name: String, onInstalled: (() -> Void)? = nil) {
        self.configureURL = configureURL
        self.name = name
        self.onInstalled = onInstalled
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ConfigureWebView(url: configureURL, model: model)
                    .ignoresSafeArea(edges: .bottom)
                if let failure = model.failure {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "The setup page didn't load",
                                   message: failure + " You can also open it in Safari, then paste the install link with Add by URL.",
                                   actionTitle: "Try again") { model.reload() }
                        .background(Color.canvas)
                }
            }
            .overlay(alignment: .top) { progressBar }
            .safeAreaInset(edge: .bottom) { hint }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if model.canGoBack {
                        Button { model.goBack() } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel("Back")
                    }
                    Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Reload")
                    Button { openURL(model.currentURL ?? configureURL) } label: { Image(systemName: "safari") }
                        .accessibilityLabel("Open in Safari")
                }
            }
        }
        .tint(Color.accent)
        .sheet(item: $model.pendingInstall) { link in
            AddonInstallSheet(url: link.url) { _ in
                onInstalled?()
                dismiss()
            }
        }
    }

    @ViewBuilder
    private var progressBar: some View {
        if model.isLoading {
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.accent)
                    .frame(width: max(geo.size.width * model.progress, 12), height: 2.5)
                    .animation(.harbor(0.3), value: model.progress)
            }
            .frame(height: 2.5)
            .transition(.opacity)
            .accessibilityElement()
            .accessibilityLabel("Loading")
            .accessibilityValue("\(Int(model.progress * 100)) percent")
        }
    }

    private var hint: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.app").foregroundStyle(Studio.on ? Color.inkMuted : Color.accent).accessibilityHidden(true)
            Text("Set it up, then tap the page's Install button. Harbor takes it from there.")
                .font(.footnote).foregroundStyle(Color.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}

// MARK: - Model

@MainActor
@Observable
final class ConfigureWebModel {
    var progress: Double = 0
    var isLoading = false
    var canGoBack = false
    var currentURL: URL?
    var failure: String?
    var pendingInstall: InstallLink?

    @ObservationIgnored weak var webView: WKWebView?

    func reload() {
        failure = nil
        guard let webView else { return }
        if webView.url == nil, let currentURL { webView.load(URLRequest(url: currentURL)) } else { webView.reload() }
    }

    func goBack() { webView?.goBack() }

    /// True when a URL is an addon install link rather than a page to show.
    static func installLink(for url: URL) -> String? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "stremio" || scheme == "harbor" { return url.absoluteString }
        if scheme == "http" || scheme == "https", url.path.lowercased().hasSuffix("/manifest.json") { return url.absoluteString }
        return nil
    }

    func offerInstall(_ link: String) {
        // Pages often fire both a redirect and a clipboard copy; one sheet is enough.
        guard pendingInstall == nil else { return }
        Haptics.tap()
        pendingInstall = InstallLink(url: link)
    }
}

// MARK: - Web view

private struct ConfigureWebView: UIViewRepresentable {
    let url: URL
    let model: ConfigureWebModel

    /// Reports install links that never become navigations: clipboard copies and scripted `window.open`.
    private static let bridgeScript = """
    (function () {
      if (window.__harborBridge) { return; }
      window.__harborBridge = true;
      var looksLikeInstall = function (t) {
        return typeof t === 'string' && (/^(stremio|harbor):\\/\\//i.test(t.trim()) || /^https?:\\/\\/\\S+\\/manifest\\.json(\\?\\S*)?$/i.test(t.trim()));
      };
      var report = function (t) {
        try { window.webkit.messageHandlers.harborInstall.postMessage(String(t).trim()); } catch (e) {}
      };
      try {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          var original = navigator.clipboard.writeText.bind(navigator.clipboard);
          navigator.clipboard.writeText = function (t) {
            if (looksLikeInstall(t)) { report(t); }
            return original(t);
          };
        }
      } catch (e) {}
      try {
        var originalExec = document.execCommand.bind(document);
        document.execCommand = function (cmd) {
          if (String(cmd).toLowerCase() === 'copy') {
            var el = document.activeElement;
            var t = (el && typeof el.value === 'string') ? el.value : String(window.getSelection ? window.getSelection() : '');
            if (looksLikeInstall(t)) { report(t); }
          }
          return originalExec.apply(document, arguments);
        };
      } catch (e) {}
      try {
        var originalOpen = window.open;
        window.open = function (u) {
          if (looksLikeInstall(u)) { report(u); return null; }
          return originalOpen.apply(window, arguments);
        };
      } catch (e) {}
    })();
    """

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // keeps service logins between visits
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.userContentController.addUserScript(
            WKUserScript(source: Self.bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "harborInstall")

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.canvasBase)
        web.scrollView.backgroundColor = UIColor(Color.canvasBase)
        web.scrollView.keyboardDismissMode = .interactive
        context.coordinator.observe(web)
        model.webView = web
        model.currentURL = url
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "harborInstall")
        coordinator.invalidate()
    }

    /// Breaks the retain cycle WKUserContentController creates with its message handlers.
    private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
        weak var target: Coordinator?
        init(_ target: Coordinator) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let model: ConfigureWebModel
        private var observations: [NSKeyValueObservation] = []

        init(model: ConfigureWebModel) { self.model = model }

        func observe(_ web: WKWebView) {
            observations = [
                web.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                    let value = web.estimatedProgress
                    Task { @MainActor in self?.model.progress = value }
                },
                web.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
                    let value = web.isLoading
                    Task { @MainActor in withAnimation(.harbor()) { self?.model.isLoading = value } }
                },
                web.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
                    let value = web.canGoBack
                    Task { @MainActor in self?.model.canGoBack = value }
                },
                web.observe(\.url, options: [.new]) { [weak self] web, _ in
                    let value = web.url
                    Task { @MainActor in if let value { self?.model.currentURL = value } }
                },
            ]
        }

        func invalidate() {
            observations.forEach { $0.invalidate() }
            observations = []
        }

        // MARK: Script bridge

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let text = message.body as? String, let url = URL(string: text),
                  let link = ConfigureWebModel.installLink(for: url) else { return }
            model.offerInstall(link)
        }

        // MARK: Navigation

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .allow }
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true

            let scheme = url.scheme?.lowercased() ?? ""
            // App-scheme install links count from any frame; a plain manifest.json only as a page navigation.
            if let link = ConfigureWebModel.installLink(for: url), isMainFrame || !scheme.hasPrefix("http") {
                model.offerInstall(link)
                return .cancel
            }

            guard ["http", "https", "about", "blob", "data", "file"].contains(scheme) else {
                // mailto:, tel:, app links: hand to the system, but only when the user tapped.
                if navigationAction.navigationType == .linkActivated { _ = await UIApplication.shared.open(url) }
                return .cancel
            }

            // target="_blank" links have no frame to land in; keep them in this view.
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            model.failure = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        private func report(_ error: Error) {
            let ns = error as NSError
            // Cancelled loads and our own intercepted navigations aren't failures.
            if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
            if ns.domain == "WebKitErrorDomain", ns.code == 102 || ns.code == 101 { return }
            if let failed = ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL, ConfigureWebModel.installLink(for: failed) != nil,
               failed.scheme?.hasPrefix("http") != true {
                model.offerInstall(failed.absoluteString)
                return
            }
            model.failure = ManageError.describe(error)
        }

        // MARK: UI delegate (window.open, alert, confirm)

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let url = navigationAction.request.url else { return nil }
            if let link = ConfigureWebModel.installLink(for: url) {
                model.offerInstall(link)
            } else if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume() })
                present(alert, from: webView) { done.resume() }
            }
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async -> Bool {
            await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: false) })
                alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume(returning: true) })
                present(alert, from: webView) { done.resume(returning: false) }
            }
        }

        /// Presents from the top-most controller; calls `fallback` if there is nowhere to present.
        private func present(_ alert: UIAlertController, from webView: WKWebView, fallback: () -> Void) {
            var top = webView.window?.rootViewController
            while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
            guard let top else { fallback(); return }
            top.present(alert, animated: true)
        }
    }
}
