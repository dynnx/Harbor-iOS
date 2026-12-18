import SwiftUI

/// Status, progress and score of one AniList entry. Nothing is sent until Save.
struct AniListEditor: View {
    let entry: AniListEntry
    /// Manga pages pass this so a wrong match can be fixed from here.
    var onRematch: (() -> Void)? = nil

    @State private var status: AniListStatus
    @State private var progress: Int
    @State private var score: Double
    @State private var isSaving = false
    @State private var failure: String?
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss

    init(entry: AniListEntry, onRematch: (() -> Void)? = nil) {
        self.entry = entry
        self.onRematch = onRematch
        _status = State(initialValue: entry.status ?? .planning)
        _progress = State(initialValue: entry.progress)
        _score = State(initialValue: entry.score)
    }

    private var limit: Int { max(entry.total ?? entry.released ?? 9999, entry.progress) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        MangaCover(url: entry.cover, title: "", radius: Radius.sm).frame(width: 50, height: 75)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                            Text([entry.year.map(String.init), entry.total.map { "\($0) \(entry.unit)s" }].compactMap { $0 }.joined(separator: Studio.on ? ", " : " · "))
                                .font(.system(size: 13)).foregroundStyle(Color.inkSubtle)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Section {
                    Picker("Status", selection: $status) {
                        ForEach(AniListStatus.allCases) { s in Label(s.title(entry.kind), systemImage: s.symbol).tag(s) }
                    }
                    Stepper(value: $progress, in: 0...limit) {
                        LabeledContent(entry.kind == .anime ? "Episodes watched" : "Chapters read") {
                            Text(entry.total.map { "\(progress) of \($0)" } ?? "\(progress)").monospacedDigit()
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Score") { Text(score > 0 ? String(format: "%.1f", score) : "Not scored").monospacedDigit() }
                        Slider(value: $score, in: 0...10, step: 0.5).accessibilityLabel("Score")
                    }
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Color.danger) }
                }
                Section {
                    Link(destination: entry.siteURL) { Label("Open on AniList", systemImage: "arrow.up.right.square") }
                    if let onRematch {
                        Button { dismiss(); onRematch() } label: { Label("This is a different title", systemImage: "arrow.left.arrow.right") }
                    }
                    if entry.entryId != nil {
                        Button(role: .destructive) { confirmRemove = true } label: { Label("Remove from my list", systemImage: "trash") }
                            .confirmationDialog("Remove \(entry.title) from your AniList?", isPresented: $confirmRemove, titleVisibility: .visible) {
                                Button("Remove", role: .destructive) { remove() }
                            } message: { Text("Its progress and score on AniList are deleted.") }
                    }
                }
            }
            .formStyle(.grouped)
            .harborList()
            .navigationTitle("AniList")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: status) { if status == .completed, let total = entry.total { progress = total } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if isSaving { ProgressView() } else { Button("Save") { save() }.fontWeight(.semibold) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.canvas)
    }

    private func save() {
        isSaving = true
        Task {
            let saved = await AniListLibrary.shared.update(entry, status: status, progress: progress, score: score == entry.score ? nil : score)
            finish(saved != nil)
        }
    }

    private func remove() {
        isSaving = true
        Task { finish(await AniListLibrary.shared.remove(entry)) }
    }

    private func finish(_ ok: Bool) {
        isSaving = false
        if ok { Haptics.success(); dismiss() } else { Haptics.warn(); failure = AniListLibrary.shared.failure ?? "AniList didn't save that." }
    }
}

/// Fetches an entry that isn't on the user's lists yet, then edits it.
struct AniListLookupSheet: View {
    let lookup: () async -> AniListEntry?
    @State private var entry: AniListEntry?
    @State private var missing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let entry {
            AniListEditor(entry: entry)
        } else {
            Group {
                if missing {
                    EmptyStateView(symbol: "questionmark.circle", title: "Not found on AniList",
                                   message: "AniList has no entry for this title, or couldn't be reached.", actionTitle: "Close") { dismiss() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(Color.canvas)
            .task { entry = await lookup(); missing = entry == nil }
        }
    }
}

/// Picks the AniList entry for a manga by hand.
struct AniListMatchSheet: View {
    let manga: MangaSummary
    @State private var query: String
    @State private var hits: [AniListEntry] = []
    @State private var isSearching = false
    @Environment(\.dismiss) private var dismiss

    init(manga: MangaSummary) {
        self.manga = manga
        _query = State(initialValue: manga.title)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(hits) { hit in
                    Button {
                        MangaTracking.shared.choose(hit, for: manga.id)
                        Haptics.success()
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            MangaCover(url: hit.cover, title: "", radius: Radius.sm).frame(width: 44, height: 66)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink).lineLimit(2)
                                Text([hit.year.map(String.init), hit.total.map { "\($0) chapters" }].compactMap { $0 }.joined(separator: Studio.on ? ", " : " · "))
                                    .font(.system(size: 13)).foregroundStyle(Color.inkSubtle)
                            }
                        }
                    }
                }
                Button { MangaTracking.shared.choose(nil, for: manga.id); dismiss() } label: {
                    Label("Don't track this title", systemImage: "nosign")
                }
            }
            .harborList()
            .overlay { if isSearching, hits.isEmpty { ProgressView() } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search AniList")
            .navigationTitle("Match on AniList")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, query.count > 1 else { return }
                isSearching = true
                if let found = try? await AniListStore.shared.search(query, .manga), !Task.isCancelled { hits = found }
                isSearching = false
            }
        }
        .presentationBackground(Color.canvas)
    }
}
