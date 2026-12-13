import SwiftUI

/// Library → AniList: the user's anime and manga lists by status, with one-tap progress.
struct AniListLibraryView: View {
    @AppStorage("anilist.library.manga") private var showsManga = false
    @AppStorage("anilist.library.status") private var storedStatus = AniListStatus.current.rawValue
    @State private var editing: AniListEntry?
    @State private var busy: Set<Int> = []
    private let lists = AniListLibrary.shared

    private var kind: AniListEntry.Kind { showsManga ? .manga : .anime }
    private var status: AniListStatus { AniListStatus(rawValue: storedStatus) ?? .current }

    var body: some View {
        let entries = lists.entries(kind, status)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Picker("Kind", selection: $showsManga) {
                    Text("Anime").tag(false)
                    Text("Manga").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing.page)
                chips.padding(.vertical, 6)
                if let failure = lists.failure {
                    Label(failure, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(Color.inkMuted)
                        .padding(.horizontal, Spacing.page).padding(.bottom, 8)
                }
                if entries.isEmpty {
                    if lists.isSyncing, lists.lastSync == nil {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        EmptyStateView(symbol: status.symbol, title: "Nothing here",
                                       message: "Titles you mark as \(status.title(kind).lowercased()) on AniList show up in this list.")
                            .padding(.top, 50)
                    }
                }
                ForEach(entries) { row($0) }
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .refreshable { await lists.refresh() }
        .task { await lists.refreshIfStale() }
        .sheet(item: $editing) { AniListEditor(entry: $0) }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AniListStatus.allCases.filter { $0 == .current || $0 == status || !lists.entries(kind, $0).isEmpty }) { s in
                    Chip(title: "\(s.title(kind)) \(lists.entries(kind, s).count)", isSelected: s == status) { storedStatus = s.rawValue }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    private func row(_ e: AniListEntry) -> some View {
        HStack(spacing: 12) {
            AniListLink(entry: e) {
                HStack(spacing: 12) {
                    MangaCover(url: e.cover, title: "", radius: Radius.sm).frame(width: 50, height: 75)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(e.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                        Text(detail(e)).font(.system(size: 13)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                        if let f = e.fraction, e.status != .completed { ProgressBar(fraction: f, track: Color.edge).frame(maxWidth: 180) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            if e.isReady, e.status == .current || e.status == .repeating {
                Button { advance(e) } label: {
                    Group {
                        if busy.contains(e.id) { ProgressView() } else { Text("+1").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.accent) }
                    }
                    .frame(width: 44, height: 44)
                    .background(Color.accentSoft, in: Circle())
                }
                .buttonStyle(.pressScale)
                .disabled(busy.contains(e.id))
                .accessibilityLabel("Mark \(e.unit) \(e.nextNumber) done")
            }
        }
        .padding(.horizontal, Spacing.page)
        .padding(.vertical, 9)
        .contextMenu { AniListMenu(entry: e) { editing = e } }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.edgeSoft).frame(height: 1).padding(.leading, Spacing.page) }
    }

    private func detail(_ e: AniListEntry) -> String {
        var parts = [e.progressText]
        if e.score > 0 { parts.append("★ " + String(format: "%.1f", e.score)) }
        if e.status == .current, let b = e.behind, b > 0 { parts.append("\(b) behind") }
        else if e.status == .current, let airs = e.airsText, let n = e.nextEpisode { parts.append("Ep \(n) \(airs)") }
        return parts.joined(separator: " · ")
    }

    private func advance(_ e: AniListEntry) {
        busy.insert(e.id)
        Task {
            let ok = await lists.advance(e) != nil
            busy.remove(e.id)
            if ok { Haptics.success() } else { Haptics.warn() }
        }
    }
}
