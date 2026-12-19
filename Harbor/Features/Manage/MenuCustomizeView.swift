import SwiftUI

/// Which pages are in the tab bar, which open from Discover and which are hidden. Opens from Discover and from Settings.
struct MenuCustomizeView: View {
    /// The pages and the two headings between them are one list, so a page can be dragged from one part to another.
    private enum Line: Identifiable, Equatable {
        case page(AppTab), discover, hidden
        var id: String {
            switch self {
            case .page(let page): page.rawValue
            case .discover: "-discover"
            case .hidden: "-hidden"
            }
        }
    }
    @State private var lines: [Line] = []
    @State private var tiles: [DiscoverShortcut] = []
    @Environment(AppRouter.self) private var router
    private var store: MenuStore { .shared }

    var body: some View {
        List {
            Section {
                ForEach(lines) { line in
                    switch line {
                    case .page(let page): row(page)
                    case .discover: heading("On the Discover page").moveDisabled(true)
                    case .hidden: heading("Hidden").moveDisabled(true)
                    }
                }
                .onMove(perform: move)
            } header: {
                SettingsHeader("Tab bar")
            } footer: {
                Text("Drag a page to where you want it, or tap the eye to hide it. The tab bar holds five. Settings always stays at the top of Home.")
            }
            .harborRows()

            if store.bar.contains(.discover) {
                Section {
                    ForEach(tiles) { tile in
                        HStack(spacing: 4) {
                            let isOn = !store.layout.hiddenTiles.contains(tile.rawValue)
                            name(tile.title, isOn: isOn)
                            Spacer(minLength: 0)
                            EyeButton(title: tile.title, isOn: isOn) { store.toggle(tile) }
                        }
                        .padding(.vertical, -6)
                    }
                    .onMove { from, to in
                        tiles.move(fromOffsets: from, toOffset: to)
                        store.arrange(tiles: tiles)
                    }
                } header: {
                    SettingsHeader("Small tiles on Discover")
                }
                .harborRows()
            }

            Section {
                Button("Put everything back") {
                    Haptics.tap()
                    withAnimation(.harbor()) { store.layout = .init(); reload() }
                }
                .disabled(store.layout == .init())
            }
            .harborRows()
        }
        .harborList()
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Customize menu").navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    private func row(_ page: AppTab) -> some View {
        let isHidden = store.hidden.contains(page), inBar = store.bar.contains(page)
        return HStack(spacing: 4) {
            Image(systemName: page.symbol).font(.system(size: 16)).foregroundStyle(isHidden ? Color.inkSubtle : Color.inkMuted).frame(width: 26).padding(.trailing, 8).accessibilityHidden(true)
            name(page.title, isOn: !isHidden)
            Spacer(minLength: 0)
            // Nothing else leads to these any more.
            if isHidden || (!inBar && !store.bar.contains(.discover)) {
                Button("Open") { router.sheet = nil; router.show(page) }
                    .buttonStyle(.borderless).foregroundStyle(Color.ink).frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Open \(page.title)")
            }
            if page == .home {
                Text("Always here").font(.footnote).foregroundStyle(Color.inkSubtle).padding(.trailing, 8)
            } else {
                if page == .search, inBar { Text("Always last").font(.footnote).foregroundStyle(Color.inkSubtle) }
                EyeButton(title: page.title, isOn: !isHidden) { toggle(page) }
            }
        }
        .frame(minHeight: 44)
        .padding(.vertical, -6)
    }

    private func name(_ title: String, isOn: Bool) -> some View {
        Text(title).foregroundStyle(isOn ? Color.ink : Color.inkSubtle).lineLimit(2)
    }

    private func heading(_ text: LocalizedStringKey) -> some View {
        SettingsHeader(text).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func move(from: IndexSet, to: Int) {
        guard let index = from.first, case .page(let moved) = lines[index] else { return }
        lines.move(fromOffsets: from, toOffset: to)
        Haptics.select()
        save(keeping: moved)
    }

    private func toggle(_ page: AppTab) {
        lines.removeAll { $0 == .page(page) }
        if !store.hidden.contains(page) {
            lines.append(.page(page))
        } else if page == .discover, let end = lines.firstIndex(of: .discover) {
            lines.insert(.page(page), at: end)
        } else if let end = lines.firstIndex(of: .hidden) {
            lines.insert(.page(page), at: end)
        }
        save(keeping: page)
    }

    /// Takes the list as it stands. What the bar has no room for goes to Discover, the last page first, but never the one just put there.
    private func save(keeping moved: AppTab) {
        guard let first = lines.firstIndex(of: .discover), let second = lines.firstIndex(of: .hidden) else { return }
        func pages(_ part: ArraySlice<Line>) -> [AppTab] { part.compactMap { if case .page(let page) = $0 { page } else { nil } } }
        var bar = pages(lines[..<first]), onDiscover = pages(lines[min(first, second)..<second]), hidden = pages(lines[second...])
        if !bar.contains(.home) { bar.append(.home); onDiscover.removeAll { $0 == .home }; hidden.removeAll { $0 == .home } }
        // Discover can't open from itself.
        if onDiscover.contains(.discover) { onDiscover.removeAll { $0 == .discover }; hidden.insert(.discover, at: 0) }
        while bar.count > MenuStore.room, let last = bar.lastIndex(where: { ![.home, .search, .discover, moved].contains($0) }) {
            onDiscover.insert(bar.remove(at: last), at: 0)
        }
        store.arrange(bar: bar, onDiscover: onDiscover, hidden: hidden)
        withAnimation(.harbor()) { reload() }
    }

    private func reload() {
        lines = store.bar.map(Line.page) + [.discover] + store.onDiscover.map(Line.page) + [.hidden] + store.hidden.map(Line.page)
        tiles = store.allTiles
    }
}
