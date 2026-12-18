import SwiftUI

// Shared pieces for the Addons, Settings, Account and Onboarding screens.

// MARK: - Addon classification

/// What an addon provides, derived from its manifest resources.
enum AddonCapability: String, CaseIterable, Identifiable {
    case catalogs, metadata, streams, subtitles
    var id: String { rawValue }

    var title: String {
        switch self {
        case .catalogs: "Catalogs"
        case .metadata: "Metadata"
        case .streams: "Streams"
        case .subtitles: "Subtitles"
        }
    }
    var symbol: String {
        switch self {
        case .catalogs: "square.grid.2x2"
        case .metadata: "text.below.photo"
        case .streams: "play.circle"
        case .subtitles: "captions.bubble"
        }
    }
    var detail: String {
        switch self {
        case .catalogs: "Adds rows and lists you can browse and search."
        case .metadata: "Supplies titles, artwork, episodes and descriptions."
        case .streams: "Finds playable sources for a title."
        case .subtitles: "Finds subtitle tracks for what you play."
        }
    }
}

/// Store filter categories.
enum AddonCategory: String, CaseIterable, Identifiable {
    case all, catalogs, streams, subtitles, metadata, anime, liveTV
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .catalogs: "Catalogs"
        case .streams: "Streams"
        case .subtitles: "Subtitles"
        case .metadata: "Metadata"
        case .anime: "Anime"
        case .liveTV: "Live TV"
        }
    }

    func matches(_ m: AddonManifest) -> Bool {
        switch self {
        case .all: true
        case .catalogs: m.capabilities.contains(.catalogs)
        case .streams: m.capabilities.contains(.streams)
        case .subtitles: m.capabilities.contains(.subtitles)
        case .metadata: m.capabilities.contains(.metadata)
        case .anime: m.types.contains("anime") || m.mentions(["anime", "kitsu", "anilist", "myanimelist", "crunchyroll"])
        case .liveTV: m.types.contains("tv") || m.types.contains("channel") || m.types.contains("events")
            || m.mentions(["iptv", "live tv", "livetv", "live sport", "tv channels"])
        }
    }
}

extension AddonManifest {
    var capabilities: [AddonCapability] {
        let names = Set(resources.map(\.name))
        var out: [AddonCapability] = []
        if names.contains("catalog") || !catalogs.isEmpty { out.append(.catalogs) }
        if names.contains("meta") { out.append(.metadata) }
        if names.contains("stream") { out.append(.streams) }
        if names.contains("subtitles") { out.append(.subtitles) }
        return out
    }

    fileprivate func mentions(_ words: [String]) -> Bool {
        let hay = (name + " " + (description ?? "") + " " + id).lowercased()
        return words.contains { hay.contains($0) }
    }

    /// Adult content: the manifest flag, plus a conservative keyword check for addons that forget to set it.
    var isAdult: Bool {
        if behaviorHints?.adult == true { return true }
        return mentions(["porn", "xxx", "hentai", "nsfw", "18+", "adult content", "adult videos"])
    }
    var isConfigurable: Bool { behaviorHints?.configurable == true || behaviorHints?.configurationRequired == true }
    var needsConfiguration: Bool { behaviorHints?.configurationRequired == true }
    var usesP2P: Bool { behaviorHints?.p2p == true }

    /// Human summary such as "Streams and subtitles for movies and series".
    var providesSummary: String {
        let caps = capabilities.map { $0.title.lowercased() }
        let kinds = types.prefix(4).map { MediaTypes.plural($0).lowercased() }
        let what = caps.isEmpty ? "No standard resources" : ListFormatter.localizedString(byJoining: caps).capitalizedFirst
        return kinds.isEmpty ? what : "\(what) for \(ListFormatter.localizedString(byJoining: kinds))"
    }
}

extension Addon {
    var configureURL: URL? { URL(string: baseURL + "/configure") }
    /// The manifest address, for sharing.
    var shareURL: URL? { URL(string: transportUrl) }
}

extension String {
    var capitalizedFirst: String { isEmpty ? self : prefix(1).uppercased() + dropFirst() }
}

/// A configure page to open in `AddonConfigureView`.
struct ConfigureTarget: Identifiable, Hashable {
    var url: URL
    var name: String
    var id: URL { url }

    init(url: URL, name: String) { self.url = url; self.name = name }
    init?(transportUrl: String, name: String) {
        var base = transportUrl
        if let r = base.range(of: "/manifest.json") { base = String(base[..<r.lowerBound]) }
        guard let url = URL(string: base + "/configure") else { return nil }
        self.init(url: url, name: name)
    }
}

/// An install link handed to `AddonInstallSheet`.
struct InstallLink: Identifiable, Hashable {
    var url: String
    var id: String { url }
}

// MARK: - Errors

enum ManageError {
    /// Turns transport and decoding failures into copy that says what happened and what to do.
    static func describe(_ error: Error, addon: Bool = false) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "You appear to be offline. Check your connection and try again."
            case .timedOut:
                return "The server took too long to answer. Try again in a moment."
            case .cannotFindHost, .dnsLookupFailed:
                return "That server couldn't be found. Check the address for typos."
            case .cannotConnectToHost:
                return "The server refused the connection. It may be down, or the address may be wrong."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
                return "A secure connection to that server couldn't be made."
            default: break
            }
        }
        if error is DecodingError {
            return addon
                ? "That address didn't return a Stremio addon manifest. Paste the addon's install link; it usually ends in /manifest.json."
                : "The server sent a response Harbor couldn't read."
        }
        if case HTTPError.status(let code) = error, addon {
            return code == 404
                ? "No addon was found at that address (404). Check the link, or open the addon's configure page and copy its install link."
                : "The addon server answered with an error (\(code)). Try again later."
        }
        return error.localizedDescription
    }
}

// MARK: - Small views

/// Addon logo with a serif monogram fallback.
struct AddonLogo: View {
    let manifest: AddonManifest
    var size: CGFloat = 48

    var body: some View {
        RemoteImage(manifest.logo, contentMode: .fit, maxPoints: size) { monogram }
            .frame(width: size, height: size)
            .background(Color.elevated)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
            .accessibilityHidden(true)
    }

    private var monogram: some View {
        ZStack {
            Color.elevated
            Text(String(manifest.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                .font(.display(size * 0.46, weight: .medium))
                .foregroundStyle(Color.accent)
        }
    }
}

/// Wrapping row of capability badges.
struct CapabilityBadges: View {
    let manifest: AddonManifest
    var body: some View {
        let caps = manifest.capabilities
        if !caps.isEmpty || manifest.isAdult {
            FlowLayout(spacing: 5) {
                ForEach(caps) { Badge(text: $0.title.uppercased()) }
                if manifest.usesP2P { Badge(text: "P2P", tint: .harborGold) }
                if manifest.isAdult { Badge(text: "18+", tint: .danger) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Provides " + ListFormatter.localizedString(byJoining: caps.map(\.title)))
        }
    }
}

/// Minimal wrapping layout for badges.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = arrange(width: bounds.width, subviews: subviews).points
        for (i, p) in points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        var points: [CGPoint] = []
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), points)
    }
}

/// Text field chrome used outside of Forms (sheets, account, onboarding).
struct HarborFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(Color.elevated, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
    }
}

/// Inline status line: icon plus message, tinted by outcome.
struct StatusLine: View {
    enum Kind { case success, failure, info }
    var kind: Kind
    var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: kind == .success ? "checkmark.circle.fill" : kind == .failure ? "exclamationmark.triangle.fill" : "info.circle")
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(kind == .success ? Color.success : kind == .failure ? Color.danger : Color.inkMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Full-width accent button for sheets and onboarding.
struct AccentButtonStyle: ButtonStyle {
    var quiet = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(quiet ? Color.ink : Color.onAccent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 18)
            .background(quiet ? AnyShapeStyle(Color.elevated) : AnyShapeStyle(Color.accent),
                        in: RoundedRectangle(cornerRadius: Studio.on ? 26 : Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Studio.on ? 26 : Radius.lg, style: .continuous)
                .strokeBorder(quiet && !Studio.on ? Color.edgeSoft : Color.clear, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.harbor(0.2), value: configuration.isPressed)
    }
}

extension View {
    func harborField() -> some View { modifier(HarborFieldModifier()) }

    /// Grouped list / form on Harbor's canvas with the live accent as tint.
    func harborList() -> some View {
        scrollContentBackground(.hidden)
            .listSectionSpacing(Studio.on ? 26 : 18)
            .environment(\.defaultMinListRowHeight, 48)
            .harborBackground()
            .tint(Color.accent)
            .modifier(StudioToggles())
    }

    /// Harbor's settings rows, as on the desktop and server: straight on the page, a faint line between them,
    /// no iOS box behind the group.
    func harborRows() -> some View {
        // Studio groups its rows on a flat card, the classic look puts them straight on the page.
        listRowBackground(Studio.on ? Color.surface : Color.clear)
            .listRowSeparatorTint(Studio.on ? Color.edgeSoft : Color.ink.opacity(0.08))
            .modifier(StudioToggles())
    }

    /// For the groups that keep the system's grey box in the classic look.
    @ViewBuilder func studioRows() -> some View { if Studio.on { harborRows() } else { self } }
}

/// Harbor's small-caps group label ("ACCOUNT", "WATCHING"), like `.harbor-settings-label` on desktop.
struct SettingsHeader: View {
    private let key: LocalizedStringKey
    init(_ key: LocalizedStringKey) { self.key = key }

    var body: some View {
        Text(key)
            .textCase(Studio.on ? nil : .uppercase)
            .font(.system(size: Studio.on ? 17 : 12, weight: Studio.on ? .semibold : .heavy))
            .tracking(Studio.on ? 0 : 0.9)
            .foregroundStyle(Studio.on ? Color.ink : Color.inkSubtle)
            .padding(.top, 6).padding(.bottom, Studio.on ? 4 : 0)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The small rounded tile in front of a settings row: one size and one colour for every row.
struct SettingsIcon: View {
    var symbol: String
    var tint: Color = .ink
    var round = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? 15 : 8, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(Color.elevated, in: shape)
            .overlay(shape.strokeBorder(Studio.on ? .clear : Color.edgeSoft, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Title and one-line explanation of a settings row that opens another page.
struct SettingsRowText: View {
    var title: String
    var detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink)
            Text(detail).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
        }
    }
}

/// The third-party notice shown wherever an addon is about to be installed.
struct ThirdPartyNotice: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.harborGold)
                .accessibilityHidden(true)
            Text("Addons are made and run by third parties. Harbor doesn't vet, host or control what they provide. Only install addons you trust and sources you're authorised to use.")
                .font(.footnote)
                .foregroundStyle(Color.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .harborCard(radius: Radius.md, fill: .surface)
    }
}

/// A one-line settings row label with the shared icon tile in front.
struct SettingsTileLabel: View {
    var title: String
    var symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol)
            Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink)
        }
    }
}
