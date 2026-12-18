import SwiftUI

// MARK: - Geometry

/// Where each tile goes for a given tile count, layout and container size.
enum MultiviewGeometry {
    struct Result {
        /// One frame per tile, in tile order.
        var tiles: [CGRect]
        /// The "Add a channel" placeholder, when there is a free slot worth showing.
        var add: CGRect?
    }

    static func frames(count: Int, focusIndex: Int?, layout: MultiviewLayout, canAdd: Bool,
                       size: CGSize, gap: CGFloat = 4) -> Result {
        guard size.width > 1, size.height > 1 else { return Result(tiles: Array(repeating: .zero, count: count)) }
        let landscape = size.width >= size.height
        let full = CGRect(origin: .zero, size: size)

        let useFocus: Bool = {
            switch layout {
            case .auto: count == 3
            case .grid: false
            case .focus: count >= 3
            }
        }()

        if useFocus {
            // One big tile (the one with the sound) and the rest in a strip.
            let big = min(max(focusIndex ?? 0, 0), count - 1)
            let others = count - 1
            let share: CGFloat = others == 2 ? 2.0 / 3.0 : 0.72
            var frames = Array(repeating: CGRect.zero, count: count)
            var slot = 0
            if landscape {
                let bigWidth = ((size.width - gap) * share).rounded()
                let stripWidth = size.width - gap - bigWidth
                let cell = (size.height - gap * CGFloat(others - 1)) / CGFloat(others)
                for index in 0..<count {
                    if index == big {
                        frames[index] = CGRect(x: 0, y: 0, width: bigWidth, height: size.height)
                    } else {
                        frames[index] = CGRect(x: bigWidth + gap, y: CGFloat(slot) * (cell + gap), width: stripWidth, height: cell)
                        slot += 1
                    }
                }
            } else {
                let bigHeight = ((size.height - gap) * (others == 2 ? 0.6 : 0.66)).rounded()
                let stripHeight = size.height - gap - bigHeight
                let cell = (size.width - gap * CGFloat(others - 1)) / CGFloat(others)
                for index in 0..<count {
                    if index == big {
                        frames[index] = CGRect(x: 0, y: 0, width: size.width, height: bigHeight)
                    } else {
                        frames[index] = CGRect(x: CGFloat(slot) * (cell + gap), y: bigHeight + gap, width: cell, height: stripHeight)
                        slot += 1
                    }
                }
            }
            return Result(tiles: frames)
        }

        // Even grid. An empty Multiview and a single tile leave room for the "add" placeholder; three
        // tiles in a 2×2 grid show it in the fourth cell.
        let showsAdd = canAdd && (count <= 1 || count == 3)
        let slots = count + (showsAdd ? 1 : 0)
        var cells: [CGRect] = []
        switch slots {
        case 0:
            break
        case 1:
            cells = [full]
        case 2:
            if landscape {
                let w = (size.width - gap) / 2
                cells = [CGRect(x: 0, y: 0, width: w, height: size.height),
                         CGRect(x: w + gap, y: 0, width: w, height: size.height)]
            } else {
                let h = (size.height - gap) / 2
                cells = [CGRect(x: 0, y: 0, width: size.width, height: h),
                         CGRect(x: 0, y: h + gap, width: size.width, height: h)]
            }
        default:
            let w = (size.width - gap) / 2, h = (size.height - gap) / 2
            for index in 0..<4 {
                cells.append(CGRect(x: CGFloat(index % 2) * (w + gap), y: CGFloat(index / 2) * (h + gap), width: w, height: h))
            }
        }
        return Result(tiles: Array(cells.prefix(count)), add: showsAdd && cells.count > count ? cells[count] : nil)
    }
}

// MARK: - Screen

/// The Multiview full-screen cover. Present with
/// `.fullScreenCover(isPresented: $multiview.isPresented) { MultiviewScreen() }`.
struct MultiviewScreen: View {
    @State private var store = MultiviewStore.shared
    @State private var chromeVisible = true
    @State private var picker: PickerTarget?
    @State private var hideTask: Task<Void, Never>?
    @State private var noticeTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private enum PickerTarget: Identifiable {
        case add
        case swap(UUID)
        var id: String {
            switch self {
            case .add: "add"
            case .swap(let id): id.uuidString
            }
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                grid(in: geo.size)
            }
            .padding(2)

            if chromeVisible || store.tiles.isEmpty || voiceOver {
                Group { if Studio.on { studioBar } else { topBar } }
                    .transition(.opacity)
            }

            if let notice = store.notice {
                Text(notice)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .modifier(MultiviewNoticeBackground())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 14)
                    .transition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: chromeVisible)
        .animation(.easeInOut(duration: 0.2), value: store.notice)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            PlayerOrientation.enter()
            store.activate()
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            noticeTask?.cancel()
            store.deactivate()
            PlayerOrientation.leave()
        }
        .onChange(of: store.notice) { _, notice in
            guard notice != nil else { return }
            noticeTask?.cancel()
            noticeTask = Task {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { store.notice = nil }
            }
        }
        .sheet(item: $picker) { target in
            MultiviewChannelPicker(title: target.id == "add" ? "Add a channel" : "Change channel") { channel in
                pick(channel, for: target)
            }
        }
    }

    // MARK: Grid

    private func grid(in size: CGSize) -> some View {
        let tiles = store.tiles
        let focusIndex = tiles.firstIndex { $0.id == store.focusedID }
        let layout = MultiviewGeometry.frames(count: tiles.count, focusIndex: focusIndex, layout: store.layout,
                                              canAdd: !store.isFull, size: size)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                let frame = index < layout.tiles.count ? layout.tiles[index] : .zero
                MultiviewTileView(
                    tile: tile,
                    isFocused: tile.id == store.focusedID,
                    showsFocusRing: tiles.count > 1,
                    chromeVisible: chromeVisible,
                    compact: frame.width < 260,
                    tap: { tapped(tile) },
                    toggleSound: { toggleSound(tile) },
                    change: { picker = .swap(tile.id) },
                    fullScreen: { watchFullScreen(tile) },
                    remove: { remove(tile) },
                    holdChrome: { hideTask?.cancel() }
                )
                .frame(width: max(frame.width, 0), height: max(frame.height, 0))
                .offset(x: frame.minX, y: frame.minY)
            }
            if let add = layout.add {
                MultiviewAddSlot(isFirst: tiles.isEmpty) { picker = .add }
                    .frame(width: add.width, height: add.height)
                    .offset(x: add.minX, y: add.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : .harbor(0.3), value: store.focusedID)
        .animation(reduceMotion ? nil : .harbor(0.3), value: tiles.count)
        .animation(reduceMotion ? nil : .harbor(0.3), value: store.layout)
    }

    // MARK: Top bar

    private var studioBar: some View {
        HStack(spacing: 4) {
            StudioIconButton(symbol: "xmark", label: "Close Multiview", onArt: true) { close() }
            Text("Multiview").font(.studio(16, .semibold)).foregroundStyle(.white).padding(.leading, 6).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Menu {
                Picker("Layout", selection: Binding(get: { store.layout }, set: { store.layout = $0 })) {
                    ForEach(MultiviewLayout.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                StudioIcon(symbol: store.layout.symbol, onArt: true)
            }
            .accessibilityLabel("Layout")
            .accessibilityValue(store.layout.title)
            .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })
            StudioIconButton(symbol: store.allMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             label: store.allMuted ? "Unmute" : "Mute all", isOn: store.allMuted, onArt: true) {
                store.toggleMute()
                scheduleHide()
            }
            .disabled(store.tiles.isEmpty)
            StudioIconButton(symbol: "plus", label: "Add a channel", onArt: true) { picker = .add }
                .disabled(store.isFull)
                .opacity(store.isFull ? 0.4 : 1)
                .accessibilityHint(store.isFull ? "Multiview is full" : "")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            PlayerIconButton(symbol: "xmark", label: "Close Multiview") { close() }

            Text("Multiview")
                .font(.headline)
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .playerGlass(in: Capsule())
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Menu {
                Picker("Layout", selection: Binding(get: { store.layout }, set: { store.layout = $0 })) {
                    ForEach(MultiviewLayout.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: store.layout.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .playerGlass(in: Circle(), interactive: true)
            .accessibilityLabel("Layout")
            .accessibilityValue(store.layout.title)
            .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })

            PlayerIconButton(symbol: store.allMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             label: store.allMuted ? "Unmute" : "Mute all", isOn: store.allMuted) {
                Haptics.select()
                store.toggleMute()
                scheduleHide()
            }
            .disabled(store.tiles.isEmpty)

            PlayerIconButton(symbol: "plus", label: "Add a channel") { picker = .add }
                .disabled(store.isFull)
                .opacity(store.isFull ? 0.4 : 1)
                .accessibilityHint(store.isFull ? "Multiview is full" : "")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: Actions

    private func tapped(_ tile: MultiviewTile) {
        if tile.id != store.focusedID || store.allMuted {
            Haptics.select()
            store.focus(tile)
            chromeVisible = true
        } else {
            chromeVisible.toggle()
        }
        scheduleHide()
    }

    private func toggleSound(_ tile: MultiviewTile) {
        Haptics.select()
        if tile.id == store.focusedID { store.toggleMute() } else { store.focus(tile) }
        scheduleHide()
    }

    private func remove(_ tile: MultiviewTile) {
        Haptics.tap()
        store.remove(tile)
        chromeVisible = true
        scheduleHide()
    }

    private func pick(_ channel: LiveChannel, for target: PickerTarget) {
        switch target {
        case .add:
            store.add(channel)
        case .swap(let id):
            if let tile = store.tiles.first(where: { $0.id == id }) { store.swap(tile, to: channel) }
        }
        chromeVisible = true
        scheduleHide()
    }

    /// Leaves Multiview and opens the channel in the normal player.
    private func watchFullScreen(_ tile: MultiviewTile) {
        let channel = tile.channel
        let list = store.tiles.map(\.channel)
        close()
        Task { @MainActor in
            // The cover has to be gone before the player's own cover can go up.
            try? await Task.sleep(for: .milliseconds(700))
            LiveTVStore.shared.play(channel, in: list)
        }
    }

    private func close() {
        store.isPresented = false
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, picker == nil, !store.tiles.isEmpty else { return }
            chromeVisible = false
        }
    }
}

/// The note at the bottom: glass in the classic look, a flat dark pill in Studio.
private struct MultiviewNoticeBackground: ViewModifier {
    func body(content: Content) -> some View {
        if Studio.on { content.background(Color.elevated, in: Capsule()) } else { content.playerGlass(in: Capsule()) }
    }
}

// MARK: - Tile

private struct MultiviewTileView: View {
    let tile: MultiviewTile
    let isFocused: Bool
    let showsFocusRing: Bool
    let chromeVisible: Bool
    let compact: Bool
    let tap: () -> Void
    let toggleSound: () -> Void
    let change: () -> Void
    let fullScreen: () -> Void
    let remove: () -> Void
    /// A menu is opening: keep the controls on screen.
    let holdChrome: () -> Void

    /// Square corners on purpose: masking a Metal layer to a rounded shape forces an offscreen
    /// pass per tile, which four video surfaces can't spare.
    private var shape: Rectangle { Rectangle() }

    var body: some View {
        ZStack {
            Color.black

            if let layer = tile.layer {
                PlayerSurface(layer: layer) { [tile] in tile.surfaceResized() }
                    .accessibilityHidden(true)
            }

            status

            if chromeVisible {
                chrome
                    .transition(.opacity)
            }
        }
        .overlay {
            shape.strokeBorder(isFocused && showsFocusRing ? Color.accent : Studio.on ? Color.clear : Color.white.opacity(0.08),
                               lineWidth: isFocused && showsFocusRing ? 2 : 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tile.channel.name)
        .accessibilityValue(accessibilityStatus)
        .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isFocused ? "" : "Switches the sound to this channel")
    }

    private var accessibilityStatus: String {
        var parts: [String] = []
        switch tile.phase {
        case .idle, .loading: parts.append("Loading")
        case .playing: break
        case .reconnecting: parts.append("Reconnecting")
        case .failed(let message): parts.append(message)
        }
        if tile.hasAudio { parts.append("Sound on") }
        return parts.joined(separator: ", ")
    }

    // MARK: Status

    @ViewBuilder
    private var status: some View {
        switch tile.phase {
        case .playing:
            EmptyView()
        case .idle, .loading:
            placeholder { ProgressView().tint(.white) }
        case .reconnecting(let attempt):
            placeholder {
                VStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text(attempt > 1 ? "Reconnecting (\(attempt))\u{2026}" : "Reconnecting\u{2026}")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.inkMuted)
                }
            }
        case .failed(let message):
            placeholder {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title3)
                        .foregroundStyle(Color.inkMuted)
                        .accessibilityHidden(true)
                    if !compact {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(Color.inkMuted)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 12)
                    }
                    Button {
                        Haptics.tap()
                        tile.retry()
                    } label: {
                        Label("Try again", systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func placeholder<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.78)
            ChannelLogo(url: tile.channel.logo, name: tile.channel.name, size: compact ? 40 : 64)
                .opacity(0.18)
            content()
        }
    }

    // MARK: Chrome

    private var chrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.channel.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !compact, let programme = LiveTVStore.shared.now(for: tile.channel)?.title {
                        Text(programme)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .modifier(MultiviewNameBackground())
                .accessibilityHidden(true)

                Spacer(minLength: 0)

                Button(action: toggleSound) {
                    Image(systemName: tile.hasAudio ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tile.hasAudio ? Color.onAccent : .white)
                        .frame(width: 30, height: 30)
                        .background(tile.hasAudio ? Color.accent : Color.black.opacity(0.45), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tile.hasAudio ? "Mute" : "Play this channel's sound")

                Menu {
                    menuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Channel options")
                .simultaneousGesture(TapGesture().onEnded { holdChrome() })
            }
            .padding(.leading, 10)
            .background(alignment: .top) {
                if !Studio.on {
                    LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 64)
                        .allowsHitTesting(false)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Change channel", systemImage: "arrow.triangle.2.circlepath", action: change)
        Button("Watch full screen", systemImage: "arrow.up.left.and.arrow.down.right", action: fullScreen)
        if case .failed = tile.phase {
            Button("Try again", systemImage: "arrow.clockwise") { tile.retry() }
        }
        Button("Remove", systemImage: "xmark", role: .destructive, action: remove)
    }
}

/// Keeps a tile's name readable on any picture: a shadow in the classic look, a dark pill in Studio.
private struct MultiviewNameBackground: ViewModifier {
    func body(content: Content) -> some View {
        if Studio.on {
            content.padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.leading, -2)
        } else {
            content.shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        }
    }
}

private struct MultiviewAddSlot: View {
    let isFirst: Bool
    let action: () -> Void

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                StudioIcon(symbol: "plus", size: 44)
                Text("Add a channel").font(.studio(Studio.bodySize, .medium)).foregroundStyle(Color.ink)
                if isFirst {
                    Text("Watch up to \(MultiviewStore.shared.maxTiles) channels at once. Tap a channel to hear it.")
                        .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvasBase)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioDimStyle())
    }

    private var classic: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.inkMuted)
                    .frame(width: 48, height: 48)
                    .background(Color.white.opacity(0.1), in: Circle())
                Text("Add a channel")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.inkMuted)
                if isFirst {
                    Text("Watch up to \(MultiviewStore.shared.maxTiles) channels at once. Tap a channel to hear it.")
                        .font(.footnote)
                        .foregroundStyle(Color.inkSubtle)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Channel picker

/// Picks a channel from favourites, recents or the whole list (search looks across everything).
struct MultiviewChannelPicker: View {
    let title: String
    let onPick: (LiveChannel) -> Void

    @State private var store = LiveTVStore.shared
    @State private var multiview = MultiviewStore.shared
    @State private var scope: Scope
    @State private var search = ""
    @State private var results: [LiveChannel] = []
    @State private var loaded = false
    @State private var now = Date()
    @Environment(\.dismiss) private var dismiss

    enum Scope: String, CaseIterable, Identifiable {
        case favourites = "Favorites", recents = "Recent", all = "All"
        var id: String { rawValue }
        var filter: LiveFilter {
            switch self {
            case .favourites: .favourites
            case .recents: .recents
            case .all: .all
            }
        }
    }

    private struct Key: Hashable {
        var scope: Scope
        var search: String
        var catalog: Int
        var favourites: Int
    }

    init(title: String, onPick: @escaping (LiveChannel) -> Void) {
        self.title = title
        self.onPick = onPick
        let store = LiveTVStore.shared
        _scope = State(initialValue: !store.favouriteIDs.isEmpty ? .favourites : !store.recentIDs.isEmpty ? .recents : .all)
    }

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            List {
                if !isSearching {
                    HarborSegments("Show", selection: $scope, options: Scope.allCases.map { ($0, $0.rawValue) })
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: Spacing.page, bottom: 8, trailing: Spacing.page))
                }
                ForEach(results) { channel in
                    let used = multiview.contains(channel)
                    Button {
                        Haptics.tap()
                        onPick(channel)
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            LiveChannelRow(channel: channel, now: now)
                            if used {
                                Text("In Multiview")
                                    .font(Studio.on ? .studio(Studio.metaSize) : .caption.weight(.semibold))
                                    .foregroundStyle(Color.inkSubtle)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(used)
                    .opacity(used ? 0.5 : 1)
                    .listRowInsets(EdgeInsets(top: 0, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.edgeSoft)
                    .listRowSeparator(Studio.on ? .hidden : .automatic)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .harborBackground()
            .overlay {
                if loaded, results.isEmpty { emptyState }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search all channels")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task(id: Key(scope: scope, search: search, catalog: store.catalogRevision, favourites: store.favouritesRevision)) {
                if isSearching {
                    try? await Task.sleep(for: .milliseconds(180))
                    if Task.isCancelled { return }
                }
                let found = await store.channels(for: scope.filter, search: search)
                if Task.isCancelled { return }
                results = found
                loaded = true
            }
            .task { await store.bootstrap() }
        }
        .preferredColorScheme(.dark)
    }

    private var emptyState: some View {
        let content: (symbol: String, title: String, message: String) = {
            if isSearching { return ("magnifyingglass", "No channels match", "Check the spelling, or try part of the name.") }
            switch scope {
            case .favourites: return ("star", "No favorites yet", "Choose All, or search, to pick any channel.")
            case .recents: return ("clock", "Nothing watched yet", "Choose All, or search, to pick any channel.")
            case .all: return ("tv", "No channels", "Add a playlist in Live TV first.")
            }
        }()
        return LiveEmpty(title: content.title, symbol: content.symbol, message: content.message)
            .padding(.top, 60)
    }
}

// MARK: - Entry points

/// Bar shown above the Live TV list while channels are queued for Multiview.
struct MultiviewQueueBar: View {
    @State private var store = MultiviewStore.shared

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Multiview").font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.ink)
                Text(summary).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button("Watch") {
                Haptics.tap()
                store.present()
            }
            .buttonStyle(.studio(.primary, size: .small))
            .accessibilityLabel("Watch in Multiview")
            Button {
                Haptics.select()
                store.removeAll()
            } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.inkMuted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(StudioDimStyle())
            .accessibilityLabel("Clear Multiview")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .background(Color.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, Spacing.page)
        .padding(.bottom, 8)
    }

    private var classic: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.split.2x2")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Multiview")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                store.present()
            } label: {
                Text("Watch")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.onAccent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 36)
                    .background(Color.accent, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Watch in Multiview")
            Button {
                Haptics.select()
                store.removeAll()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear Multiview")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.edgeSoft, lineWidth: 1))
        .padding(.horizontal, Spacing.page)
        .padding(.bottom, 8)
    }

    private var summary: String {
        let names = store.tiles.map(\.channel.name)
        return "\(names.count) of \(store.maxTiles) · " + names.joined(separator: ", ")
    }
}

/// Context-menu item for a channel: "Add to Multiview".
struct MultiviewMenuButton: View {
    let channel: LiveChannel
    @State private var store = MultiviewStore.shared

    var body: some View {
        if store.contains(channel) {
            Button("Open Multiview", systemImage: "rectangle.split.2x2") { store.present() }
        } else {
            Button("Add to Multiview", systemImage: "rectangle.split.2x2") {
                if store.add(channel) { Haptics.success() } else { Haptics.warn() }
            }
            .disabled(store.isFull)
        }
    }
}

// MARK: - Settings

/// Multiview options, for a settings `Form`.
struct MultiviewSettingsSection: View {
    @State private var store = MultiviewStore.shared

    var body: some View {
        Section {
            Picker(selection: Binding(get: { store.layout }, set: { store.layout = $0 })) {
                ForEach(MultiviewLayout.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("Layout", systemImage: "rectangle.3.group")
            }
            Picker(selection: Binding(get: { store.quality }, set: { store.quality = $0 })) {
                ForEach(MultiviewQuality.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("Quality", systemImage: "dial.medium")
            }
            Stepper(value: Binding(get: { store.maxTiles }, set: { store.maxTiles = $0 }), in: 2...MultiviewStore.hardLimit) {
                LabeledContent {
                    Text("\(store.maxTiles)")
                } label: {
                    Label("Channels at once", systemImage: "rectangle.split.2x2")
                }
            }
            Toggle(isOn: Binding(get: { store.rememberChannels }, set: {
                store.rememberChannels = $0
                if !$0 { store.forgetChannels() }
            })) {
                Label("Remember channels", systemImage: "clock.arrow.circlepath")
            }
            .tint(Color.accent)
        } header: {
            SettingsHeader("Multiview")
        } footer: {
            Text("Quality applies to channels that offer several bitrates. Fewer channels at once uses less battery and data.")
        }
    }
}
