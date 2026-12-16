import SwiftUI

/// Settings. Sections mirror Harbor's desktop settings, trimmed to what the phone app does.
struct SettingsView: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Form {
            SettingsAccountSection()
            SettingsDebridSection()
            SettingsTrackersSection()
            MediaServersSettingsSection()

            Section {
                SettingsPageLink(title: "Playback", detail: "Auto-play, next episode, skip intro, speed, gestures",
                                 symbol: "play.circle.fill") {
                    SettingsPlayerSection(settings: settings)
                    PlayerPictureSettingsSection()
                }
                SettingsPageLink(title: "Sources & streams", detail: "Quality, size, languages, filtering, addon order",
                                 symbol: "line.3.horizontal.decrease.circle.fill") {
                    SettingsStreamsSection(settings: settings)
                }
                SettingsPageLink(title: "Subtitles & audio", detail: "Languages, size, colour, position",
                                 symbol: "captions.bubble.fill") {
                    SettingsSubtitlesSection(settings: settings)
                }
                SettingsScreenLink(title: "Subling", detail: settings.sublingEnabled ? "On · language-learning subtitles" : "Language-learning subtitles, words and cards",
                                   symbol: "character.bubble.fill") {
                    SublingSettingsView()
                }
                SettingsPageLink(title: "Live TV", detail: "Playlists, guide, multiview, recordings", symbol: "tv.fill") {
                    LiveTVSettingsSection()
                    MultiviewSettingsSection()
                    RecordingSettingsSection()
                }
                SettingsScreenLink(title: "TV remote", detail: TVRemoteStore.shared.target.map { "Paired with \($0.name)" } ?? "Control Harbor on your Apple TV or Google TV",
                                   symbol: "av.remote.fill") {
                    TVRemoteSettingsView()
                }
                SettingsPageLink(title: "Casting", detail: "Chromecast, DLNA and Roku", symbol: "tv.badge.wifi") {
                    CastSettingsSection()
                }
                SettingsPageLink(title: "Watch Together", detail: "Relay, nickname, chat", symbol: "person.2.fill") {
                    TogetherSettingsSection()
                }
            } header: {
                Text("Watching")
            }
            .listRowBackground(Color.surface)

            Section {
                SettingsScreenLink(title: "Profiles", detail: ProfileStore.shared.hasSeveral ? "\(ProfileStore.shared.active.name) is watching" : "Separate libraries, kids and PINs",
                                   symbol: "person.crop.circle.fill") {
                    ProfilesSettingsView()
                }
                SettingsPageLink(title: "Appearance", detail: "Accent colour, pure black, home, haptics",
                                 symbol: "paintpalette.fill") {
                    FestiveSettingsSection()
                    ThemePickerSection()
                    CustomThemesSection()
                    SettingsAppearanceSection(settings: settings)
                    SettingsInterfaceSection(settings: settings)
                    HomeRailsSettingsSection()
                }
                SettingsScreenLink(title: "Notifications", detail: "New episode alerts", symbol: "bell.badge.fill") {
                    NotificationsSettingsView()
                }
                SettingsScreenLink(title: "Parental controls & lock", detail: "PIN, Face ID, hidden sections",
                                   symbol: "lock.fill") {
                    ParentalSettingsView()
                }
                SettingsPageLink(title: "Metadata", detail: settings.hasTMDB ? "TMDB connected" : "TMDB key, adult content",
                                 symbol: "film.stack.fill") {
                    SettingsMetadataSection(settings: settings)
                    MetadataKeysSection()
                }
                SettingsPageLink(title: "Data & downloads", detail: "Downloads, cache, history, backup",
                                 symbol: "externaldrive.fill") {
                    DownloadsSettingsSection()
                    SettingsDataSection()
                }
            } header: {
                Text("App")
            }
            .listRowBackground(Color.surface)

            SettingsAboutSection()
        }
        .formStyle(.grouped)
        .harborList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Settings")
    }
}

// MARK: - Pages

/// A category row on the Settings landing page that pushes its own page of sections.
struct SettingsPageLink<Content: View>: View {
    var title: String
    var detail: String
    var symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationLink {
            Form { content() }
                .formStyle(.grouped)
                .harborList()
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(Color.accent)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.ink)
                    Text(detail).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// A category row that pushes a screen which brings its own form.
struct SettingsScreenLink<Destination: View>: View {
    var title: String
    var detail: String
    var symbol: String
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(Color.accent)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.ink)
                    Text(detail).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// Home, episode and feedback options shown on the Appearance page.
struct SettingsInterfaceSection: View {
    @Bindable var settings: AppSettings
    @AppStorage("reduceMotion") private var reduceMotion = false
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion

    var body: some View {
        Section {
            Picker(selection: $settings.startTab) {
                Text("Home").tag("home")
                Text("Discover").tag("discover")
                Text("Manga").tag("manga")
                Text("Live TV").tag("live")
                Text("Library").tag("library")
            } label: {
                SettingLabel(title: "Open Harbor on", detail: "The tab shown when the app starts.")
            }
            SettingToggle(title: "Continue Watching on Home",
                          detail: "Shows the row of things you haven't finished.", isOn: $settings.showContinueWatching)
            SettingToggle(title: "Blur unwatched episodes",
                          detail: "Hides episode thumbnails until you've started them, to avoid spoilers.",
                          isOn: $settings.blurUnwatchedEpisodes)
            SettingToggle(title: "Reduce motion",
                          detail: systemReducesMotion ? "Already on, because your device asks for it in Settings, Accessibility." : "Screens change without gliding or zooming.",
                          isOn: systemReducesMotion ? .constant(true) : $reduceMotion)
                .disabled(systemReducesMotion)
            SettingToggle(title: "Haptic feedback",
                          detail: "Small taps when you press buttons and change options.", isOn: $settings.haptics)
        } header: {
            Text("Interface")
        }
        .listRowBackground(Color.surface)
    }
}

// MARK: - Row building blocks

/// Title with an optional one-line explanation underneath.
struct SettingLabel: View {
    var title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Color.ink)
            if let detail {
                Text(detail).font(.footnote).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, detail == nil ? 0 : 2)
    }
}

struct SettingToggle: View {
    var title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { SettingLabel(title: title, detail: detail) }
    }
}

/// Languages offered in pickers, as ISO 639-1 codes.
enum LanguageCatalog {
    static let codes = ["en", "es", "fr", "de", "it", "pt", "nl", "sv", "no", "da", "fi", "pl", "cs", "hu", "ro", "el",
                        "tr", "ru", "uk", "bg", "hr", "sr", "he", "ar", "fa", "hi", "bn", "ta", "te", "th", "vi", "id",
                        "ms", "zh", "ja", "ko"]

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.capitalizedFirst ?? code.uppercased()
    }

    /// The catalog sorted by name, with any stored codes outside it kept so pickers never show a blank selection.
    static func options(including extra: [String] = []) -> [String] {
        let all = codes + extra.filter { !$0.isEmpty && !codes.contains($0) }
        return all.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }
}

// MARK: - Account

struct SettingsAccountSection: View {
    private var account: StremioAccount { StremioAccount.shared }

    var body: some View {
        Section {
            NavigationLink {
                AccountView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: account.isSignedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                        .font(.system(size: 30))
                        .foregroundStyle(account.isSignedIn ? Color.accent : Color.inkSubtle)
                        .frame(width: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stremio account").foregroundStyle(Color.ink)
                        Text(account.isSignedIn ? (account.email ?? "Signed in") : "Not signed in")
                            .font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if account.isSyncing { ProgressView() }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Account")
        } footer: {
            Text("Optional. Signing in imports your Stremio addons and keeps your library in step across devices.")
        }
        .listRowBackground(Color.surface)
    }
}

// MARK: - Appearance

struct SettingsAppearanceSection: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Accent colour").foregroundStyle(Color.ink)
                    Spacer()
                    Text(settings.accent.title).foregroundStyle(Color.inkMuted)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], alignment: .leading, spacing: 4) {
                    ForEach(AccentPreset.allCases) { preset in
                        let selected = settings.accent == preset
                        Button {
                            Haptics.select()
                            withAnimation(.harbor()) { settings.accent = preset }
                        } label: {
                            Circle()
                                .fill(preset.color)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(Color.onAccent)
                                    }
                                }
                                .padding(4)
                                .overlay(Circle().strokeBorder(selected ? preset.color : Color.clear, lineWidth: 2))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .padding(.vertical, 4)

            SettingToggle(title: "Pure black background",
                          detail: "Uses true black behind everything. Saves power on OLED screens.",
                          isOn: $settings.amoledBlack)
            SettingToggle(title: "Ratings on posters",
                          detail: "Shows the score in the corner of each poster.",
                          isOn: $settings.showRatingsOnPosters)
        } header: {
            Text("Appearance")
        }
        .listRowBackground(Color.surface)
    }
}

// MARK: - Metadata

/// TMDB key field with a Validate button and inline result. Used in Settings and onboarding.
struct TMDBKeyEditor: View {
    enum Status: Equatable { case idle, checking, valid, invalid }
    @Bindable var settings: AppSettings
    @State private var status: Status = .idle

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("TMDB API key", text: $settings.tmdbKey)
                    .font(.callout.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.none)
                    .submitLabel(.done)
                    .onSubmit { validate() }
                    .onChange(of: settings.tmdbKey) { _, _ in status = .idle }
                    .frame(minHeight: 44)
                    .accessibilityLabel("TMDB API key")
                if status == .checking {
                    ProgressView().frame(minWidth: 64, minHeight: 44)
                } else {
                    Button("Validate") { validate() }
                        .buttonStyle(.borderless)
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                        .disabled(!settings.hasTMDB)
                }
            }
            switch status {
            case .valid: StatusLine(kind: .success, text: "Key works. TMDB rows and richer details are on.")
            case .invalid: StatusLine(kind: .failure, text: "TMDB rejected this key, or couldn't be reached. Check that you copied the whole API key and that you're online.")
            case .idle, .checking: EmptyView()
            }
        }
    }

    private func validate() {
        let key = settings.tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, status != .checking else { return }
        if key != settings.tmdbKey { settings.tmdbKey = key }
        status = .checking
        Task {
            let ok = await TMDB.validate(key)
            guard key == settings.tmdbKey else { return }
            withAnimation(.harbor()) { status = ok ? .valid : .invalid }
            if ok { Haptics.success() } else { Haptics.warn() }
        }
    }
}

struct SettingsMetadataSection: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Section {
            TMDBKeyEditor(settings: settings)
            SettingToggle(title: "Hide adult content",
                          detail: "Filters adult titles from results and adult addons from the store.",
                          isOn: $settings.hideAdult)
        } header: {
            Text("Metadata")
        } footer: {
            Text("A free TMDB key adds trending rows, cast, trailers and recommendations. Get one at [themoviedb.org](https://www.themoviedb.org/settings/api): sign in, then Settings → API. The key stays on this device and is sent only to TMDB.")
        }
        .listRowBackground(Color.surface)
    }
}

// MARK: - About

struct SettingsAboutSection: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = info?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        Section {
            LabeledContent("Version", value: version)
            Button("Show the welcome steps again") { withAnimation(.harbor(0.45)) { AppSettings.shared.hasOnboarded = false } }
            Link(destination: URL(string: "https://github.com/HarborCommunity/Harbor")!) {
                HStack {
                    Label("Harbor on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(Color.inkSubtle)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint("Opens github.com in your browser")
            NavigationLink {
                AcknowledgementsView()
            } label: {
                Label("Acknowledgements", systemImage: "heart.text.square")
            }
        } header: {
            Text("About")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Harbor is a media player and a client for the open Stremio addon protocol. It hosts, indexes and ships no media, and it bundles no content addons. Use it with your own media and with sources you are authorised to access.")
                Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
            }
        }
        .listRowBackground(Color.surface)
    }
}

struct AcknowledgementsView: View {
    private struct Item: Identifiable {
        let id = UUID()
        let name: String, licence: String, note: String
    }
    private let items = [
        Item(name: "Harbor", licence: "MIT",
             note: "The open-source desktop app this port follows, by the Harbor community."),
        Item(name: "mpv and MPVKit", licence: "LGPL",
             note: "Playback is powered by libmpv, packaged for Apple platforms by MPVKit, and used under the GNU Lesser General Public License."),
        Item(name: "Stremio addon protocol", licence: "Open protocol",
             note: "Catalogs, metadata, streams and subtitles come from addons that speak Stremio's open addon protocol. Harbor is not affiliated with Stremio."),
        Item(name: "Seanime", licence: "Open format",
             note: "Manga extensions use the format of Seanime, the open-source media server. Harbor reads the format with its own code and is not affiliated with Seanime or the authors of any extension."),
        Item(name: "cheerio, sucrase, core-js, crypto-js", licence: "MIT",
             note: "With their dependencies, these run manga extensions. Full licence texts are included in the app."),
        Item(name: "TMDB", licence: "Attribution",
             note: "This product uses the TMDB API but is not endorsed or certified by TMDB."),
    ]

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.name).font(.headline).foregroundStyle(Color.ink)
                            Spacer()
                            Badge(text: item.licence.uppercased())
                        }
                        Text(item.note).font(.footnote).foregroundStyle(Color.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Harbor hosts and ships no media and bundles no content addons. What you can browse and play is determined entirely by the addons and services you add.")
            }
            .listRowBackground(Color.surface)
        }
        .listStyle(.insetGrouped)
        .harborList()
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
