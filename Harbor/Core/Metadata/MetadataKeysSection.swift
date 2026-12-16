import SwiftUI

/// Settings sections for the optional metadata keys (OMDb ratings, RPDB rating posters) and the watch region.
/// Drop it into a Form/List next to the TMDB section.
struct MetadataKeysSection: View {
    var body: some View {
        MetadataKeyEditor(service: .omdb)
        MetadataKeyEditor(service: .mdblist)
        MetadataKeyEditor(service: .fanart)
        MetadataKeyEditor(service: .rpdb)
        MetadataLanguageSection()
        MetadataRegionSection()
    }
}

private struct MetadataLanguageSection: View {
    private static let codes = ["ar", "bg", "bn", "cs", "da", "de", "el", "es", "es-MX", "fa", "fi", "fr", "he", "hi", "hr", "hu", "id", "it", "ja", "ko",
                                "ms", "nl", "no", "pl", "pt", "pt-BR", "ro", "ru", "sr", "sv", "ta", "te", "th", "tr", "uk", "vi", "zh-CN", "zh-TW"]

    var body: some View {
        @Bindable var store = MetadataStore.shared
        Section {
            Picker(selection: $store.language) {
                Text("English").tag("")
                ForEach(Self.codes, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0)?.capitalizedFirst ?? $0).tag($0) }
            } label: {
                SettingLabel(title: "Descriptions in", detail: "Uses English where nobody has translated a title yet.")
            }
            if !store.language.isEmpty {
                SettingToggle(title: "Translate names too", detail: "Off keeps English names on posters.", isOn: $store.translatesTitles)
            }
        } header: {
            Text("Language")
        } footer: {
            Text("Translations come from TMDB and need your TMDB key. Addon catalogs stay in their own language.")
        }
        .listRowBackground(Color.surface)
    }
}

private struct MetadataRegionSection: View {
    var body: some View {
        let store = MetadataStore.shared
        Section {
            Picker(selection: Binding(get: { store.region }, set: { store.region = $0 })) {
                ForEach(store.regionOptions, id: \.self) { code in
                    Text(MetadataStore.regionName(code)).tag(code)
                }
            } label: {
                SettingLabel(title: "Region", detail: "Decides which services \"Watch on\" and the streaming rows show.")
            }
            if store.region != MetadataStore.localeRegion {
                Button("Use this device's region (\(MetadataStore.regionName(MetadataStore.localeRegion)))") {
                    Haptics.tap()
                    store.region = MetadataStore.localeRegion
                }
                .font(.callout)
            }
        } header: {
            Text("Watch region")
        } footer: {
            Text("Streaming availability comes from TMDB (data by JustWatch) and needs your TMDB key.")
        }
        .listRowBackground(Color.surface)
    }
}

private struct MetadataKeyEditor: View {
    enum Service {
        case omdb, mdblist, fanart, rpdb

        var name: String {
            switch self { case .omdb: "OMDb"; case .mdblist: "MDBList"; case .fanart: "Fanart.tv"; case .rpdb: "RPDB" }
        }
        var header: String {
            switch self { case .omdb: "Ratings (OMDb)"; case .mdblist: "More ratings (MDBList)"; case .fanart: "Artwork (Fanart.tv)"; case .rpdb: "Rating posters (RPDB)" }
        }
        var keyPage: URL {
            switch self {
            case .omdb: URL(string: "https://www.omdbapi.com/apikey.aspx")!
            case .mdblist: URL(string: "https://mdblist.com/preferences/")!
            case .fanart: URL(string: "https://fanart.tv/get-an-api-key/")!
            case .rpdb: URL(string: "https://ratingposterdb.com/api-key/")!
            }
        }
        var footer: String {
            switch self {
            case .omdb:
                "A free OMDb key adds IMDb, Rotten Tomatoes and Metascore ratings to detail pages (1,000 lookups a day). The key is kept in this device's Keychain and sent only to OMDb."
            case .mdblist:
                "A free MDBList key adds the Letterboxd, Trakt and audience scores to detail pages. The key is kept in this device's Keychain and sent only to MDBList."
            case .fanart:
                "A free Fanart.tv key adds clearer title logos and more artwork to detail pages. The key is kept in this device's Keychain and sent only to Fanart.tv."
            case .rpdb:
                "A Rating Poster Database key swaps posters for versions with the scores drawn on. If a rating poster can't be loaded the normal one is shown. The key is kept in this device's Keychain and sent only to RPDB."
            }
        }
    }

    let service: Service
    @State private var entry = ""
    @State private var working = false
    @State private var failure: String?
    @State private var confirmRemove = false
    @Environment(\.openURL) private var openURL

    private var store: MetadataStore { MetadataStore.shared }
    private var key: String {
        switch service { case .omdb: store.omdbKey; case .mdblist: store.mdblistKey; case .fanart: store.fanartKey; case .rpdb: store.rpdbKey }
    }
    private var saved: Bool { !key.isEmpty }

    var body: some View {
        Section {
            if saved { savedRows } else { entryRows }
        } header: {
            Text(service.header)
        } footer: {
            Text(service.footer)
        }
        .listRowBackground(Color.surface)
    }

    @ViewBuilder private var savedRows: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.title2).foregroundStyle(problem == nil ? Color.success : Color.inkSubtle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(service.name) key saved").foregroundStyle(Color.ink)
                Text(maskedKey).font(.footnote.monospaced()).foregroundStyle(Color.inkMuted)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)

        if let problem { StatusLine(kind: .failure, text: problem) }

        Button("Remove \(service.name) key", role: .destructive) { confirmRemove = true }
            .confirmationDialog("Remove the \(service.name) key?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    Haptics.tap()
                    withAnimation(.harbor()) { save("") }
                }
            } message: {
                Text("The key is deleted from this device. Your \(service.name) account isn't changed.")
            }
    }

    private var maskedKey: String {
        return "••••" + key.suffix(min(3, max(0, key.count - 4)))
    }

    /// What is currently wrong with the saved key, if anything.
    private var problem: String? {
        switch service {
        case .omdb:
            if store.omdbKeyInvalid { return "OMDb rejected this key. New keys must be activated from the email OMDb sends." }
            if let until = store.omdbExhaustedUntil, until > Date() {
                return "Today's OMDb limit is used up. Ratings come back \(until.formatted(date: .omitted, time: .shortened))."
            }
        case .mdblist, .fanart: break
        case .rpdb:
            if store.rpdbSuspended { return "RPDB posters kept failing, so normal posters are showing for now. Check the key." }
        }
        return nil
    }

    @ViewBuilder private var entryRows: some View {
        HStack(spacing: 10) {
            SecureField("\(service.name) API key", text: $entry)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.password)
                .submitLabel(.done)
                .onSubmit(submit)
                .onChange(of: entry) { _, _ in failure = nil }
                .frame(minHeight: 44)
                .accessibilityLabel("\(service.name) API key")
            if working {
                ProgressView().frame(minWidth: 44, minHeight: 44)
            } else {
                Button("Save", action: submit)
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
                    .disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        if let failure { StatusLine(kind: .failure, text: failure) }
        Button {
            openURL(service.keyPage)
        } label: {
            Label("Get \(service == .rpdb ? "an RPDB" : "a free \(service.name)") key", systemImage: "arrow.up.right.square")
        }
        .font(.callout)
    }

    private func save(_ key: String) {
        switch service {
        case .omdb: store.setOMDBKey(key)
        case .mdblist: store.setMDBListKey(key)
        case .fanart: store.setFanartKey(key)
        case .rpdb: store.setRPDBKey(key)
        }
    }

    private func submit() {
        let candidate = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working, !candidate.isEmpty else { return }
        working = true
        failure = nil
        Task {
            defer { working = false }
            var problem: String?
            switch service {
            case .omdb:
                switch await OMDB.validate(candidate) {
                case .valid, .limitReached: break
                case .invalid: problem = "OMDb didn't accept that key. New keys must be activated from the email OMDb sends."
                case .unreachable: problem = "Couldn't reach OMDb to check the key. Try again in a moment."
                }
            case .mdblist, .fanart:
                switch service == .mdblist ? await MDBList.validate(candidate) : await Fanart.validate(candidate) {
                case .some(true): break
                case .some(false): problem = "\(service.name) didn't accept that key."
                case .none: problem = "Couldn't reach \(service.name) to check the key. Try again in a moment."
                }
            case .rpdb:
                switch await RPDB.validate(candidate) {
                case .some(true): break
                case .some(false): problem = "RPDB didn't accept that key."
                case .none: problem = "Couldn't reach RPDB to check the key. Try again in a moment."
                }
            }
            if let problem {
                Haptics.warn()
                withAnimation(.harbor()) { failure = problem }
            } else {
                Haptics.success()
                withAnimation(.harbor()) { save(candidate) }
                entry = ""
            }
        }
    }
}
