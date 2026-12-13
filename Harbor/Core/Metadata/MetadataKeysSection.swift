import SwiftUI

/// Settings sections for the optional metadata keys (OMDb ratings, RPDB rating posters) and the watch region.
/// Drop it into a Form/List next to the TMDB section.
struct MetadataKeysSection: View {
    var body: some View {
        MetadataKeyEditor(service: .omdb)
        MetadataKeyEditor(service: .rpdb)
        MetadataRegionSection()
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
        case omdb, rpdb

        var name: String { self == .omdb ? "OMDb" : "RPDB" }
        var header: String { self == .omdb ? "Ratings (OMDb)" : "Rating posters (RPDB)" }
        var keyPage: URL {
            URL(string: self == .omdb ? "https://www.omdbapi.com/apikey.aspx" : "https://ratingposterdb.com/api-key/")!
        }
        var footer: String {
            switch self {
            case .omdb:
                "A free OMDb key adds IMDb, Rotten Tomatoes and Metascore ratings to detail pages (1,000 lookups a day). The key is kept in this device's Keychain and sent only to OMDb."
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
    private var saved: Bool { service == .omdb ? store.hasOMDB : store.hasRPDB }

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
        let key = service == .omdb ? store.omdbKey : store.rpdbKey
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
            Label("Get \(service == .omdb ? "a free OMDb" : "an RPDB") key", systemImage: "arrow.up.right.square")
        }
        .font(.callout)
    }

    private func save(_ key: String) {
        if service == .omdb { store.setOMDBKey(key) } else { store.setRPDBKey(key) }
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
