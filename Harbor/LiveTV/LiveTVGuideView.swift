import SwiftUI
import Observation

/// Horizontal scroll distance of the guide. Only the pinned channel cells read it, so scrolling
/// re-evaluates a dozen small views rather than every programme block.
@Observable
final class LiveTVGuideScroll {
    var x: CGFloat = 0
    /// Half hours scrolled, for the time at the top: it only needs a redraw when this changes.
    var slot = 0
}

private struct GuideSelection: Identifiable {
    let channel: LiveChannel
    let programme: EPGProgramme
    var id: String { "\(channel.id)-\(programme.start)" }
}

private struct GuideMetrics {
    var channelWidth: CGFloat
    var rowHeight: CGFloat
    var rulerHeight: CGFloat = 34
    /// Room for the channel's name beside its logo.
    var isWide = false
    /// Points per minute.
    var scale: CGFloat = 4
    var hours = 24
    var start: Date

    var startSeconds: Int { Int(start.timeIntervalSince1970) }
    var endSeconds: Int { startSeconds + hours * 3600 }
    var timelineWidth: CGFloat { CGFloat(hours * 60) * scale }
    func x(_ seconds: Int) -> CGFloat { CGFloat(seconds - startSeconds) / 60 * scale }
}

/// TV guide: channels down the left, time across the top, programme blocks sized by duration.
struct LiveTVGuideView: View {
    @Binding var filter: LiveFilter
    /// Set by the Studio page, which shows the guide as one of its panes.
    var search: Binding<String> = .constant("")
    var isCollapsed: Binding<Bool> = .constant(false)
    var details: ((LiveChannel, [LiveChannel]) -> Void)?
    var openSources: (() -> Void)?

    @State private var store = LiveTVStore.shared
    @State private var channels: [LiveChannel] = []
    @State private var resolved = false
    @State private var now = Date()
    @State private var windowStart = LiveTVGuideView.anchor(Date())
    @State private var scroll = LiveTVGuideScroll()
    @State private var position = ScrollPosition(edge: .top)
    @State private var selection: GuideSelection?
    /// Off once another time was picked by hand, so the window stays there.
    @State private var followsNow = true
    @State private var isSearching = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .footnote) private var rowHeight: CGFloat = 64

    /// Rendering more rows than this makes the scroll bar meaningless; a group is the better tool.
    private static let rowLimit = 1000

    private struct QueryKey: Hashable {
        var filter: LiveFilter
        var catalog: Int
        var favourites: Int
        var search: String
    }

    private var queryKey: QueryKey {
        QueryKey(filter: filter, catalog: store.catalogRevision, favourites: filter == .favourites ? store.favouritesRevision : 0,
                 search: search.wrappedValue)
    }

    private var metrics: GuideMetrics {
        let isWide = sizeClass == .regular
        if Studio.on {
            return GuideMetrics(channelWidth: isWide ? 190 : 92, rowHeight: min(max(rowHeight, 66), 96), isWide: isWide, start: windowStart)
        }
        return GuideMetrics(channelWidth: isWide ? 168 : 76, rowHeight: min(max(rowHeight, 60), 96), isWide: isWide, start: windowStart)
    }

    /// The guide starts on the half hour before "30 minutes ago", so the now line sits near the left edge.
    private static func anchor(_ date: Date) -> Date {
        let t = Int(date.timeIntervalSince1970) - 1800
        return Date(timeIntervalSince1970: TimeInterval(t - t % 1800))
    }

    var body: some View {
        Group {
            if Studio.on { studio } else { classic }
        }
        .harborBackground()
        .task(id: queryKey) {
            let key = queryKey
            if resolved, !key.search.isEmpty {
                try? await Task.sleep(for: .milliseconds(180))
                if Task.isCancelled { return }
            }
            let result = await store.channels(for: key.filter, search: key.search)
            if Task.isCancelled { return }
            let capped = Array(result.prefix(Self.rowLimit))
            if capped != channels { channels = capped }
            resolved = true
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
                // Keep the window from drifting into the past when the guide stays open for hours.
                if followsNow, now.timeIntervalSince(windowStart) > 3 * 3600, scroll.x < 8 { windowStart = Self.anchor(now) }
            }
        }
        .sheet(item: $selection) { item in
            LiveTVProgrammeSheet(channel: item.channel, programme: item.programme) {
                selection = nil
                play(item.channel)
            }
        }
    }

    // MARK: Studio

    private var studio: some View {
        let metrics = metrics
        return Group {
            if !resolved || (channels.isEmpty && (!store.isReady || store.isLoading)) {
                GuideSkeleton(metrics: metrics)
            } else if channels.isEmpty {
                ScrollView { studioEmpty }
            } else {
                grid(metrics).liveHeaderCollapse(isCollapsed).studioFade()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                tools
                LiveTVChipsBar(filter: $filter, dimmed: !search.wrappedValue.isEmpty)
                studioStatus
            }
            .background(Color.canvas)
        }
        .onAppear { isSearching = !search.wrappedValue.isEmpty }
    }

    @ViewBuilder
    private var studioEmpty: some View {
        if search.wrappedValue.isEmpty {
            StudioEmpty(symbol: "calendar.day.timeline.left", title: "No channels in \(filter.title)", message: "Pick another group above.")
                .frame(minHeight: 320)
        } else {
            StudioEmpty(symbol: "magnifyingglass", title: "No channels match \u{201C}\(search.wrappedValue)\u{201D}",
                        message: "Check the spelling, or try part of the name.")
                .frame(minHeight: 320)
        }
    }

    private var tools: some View {
        HStack(spacing: 4) {
            if isSearching {
                LiveSearchField(text: search, prompt: "Search channels", startsFocused: search.wrappedValue.isEmpty) {
                    withAnimation(.studioBase) { isSearching = false }
                }
                .transition(.opacity)
            } else {
                GuideTimeStepper(scroll: scroll, start: windowStart, now: now, last: lastTime, jump: jumpToNow, go: { go(to: $0) })
                Spacer(minLength: 0)
                StudioIconButton(symbol: "magnifyingglass", label: "Search channels", size: 38) {
                    withAnimation(.studioBase) { isSearching = true }
                }
            }
            LiveSourceMenu()
        }
        .padding(.horizontal, Spacing.page)
        .padding(.top, 8)
    }

    private func jumpToNow() {
        windowStart = Self.anchor(Date())
        now = Date()
        followsNow = true
        withAnimation(.studioBase) { position.scrollTo(x: 0) }
    }

    /// As far ahead as the guide goes, with its last hour still on screen.
    private var lastTime: Date { max(store.guideEnd?.addingTimeInterval(-3600) ?? now.addingTimeInterval(34 * 3600), now) }

    /// Scrolls to a time, or moves the whole day along when it lies outside what is drawn.
    private func go(to date: Date) {
        let first = now.addingTimeInterval(-24 * 3600), last = lastTime
        let target = min(max(date, first), last)
        let x = CGFloat(target.timeIntervalSince(windowStart) / 60) * metrics.scale
        if x >= 0, x <= metrics.timelineWidth - 180 * metrics.scale {
            withAnimation(.studioBase) { position.scrollTo(x: x) }
            return
        }
        // Some hours before it stay within reach of a finger.
        let start = target.addingTimeInterval(-3 * 3600)
        windowStart = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
        followsNow = false
        position.scrollTo(x: CGFloat(target.timeIntervalSince(windowStart) / 60) * metrics.scale)
    }

    /// Sources that are on and loaded but came without any programme guide.
    private var withoutGuide: Int {
        store.playlists.count { $0.isOn && $0.hasChannels && $0.kind != .xtream && $0.epgProgrammeCount == 0 }
    }

    @ViewBuilder
    private var studioStatus: some View {
        if let failed = store.failedPlaylists.first {
            LiveTVErrorBanner(title: "Couldn't update \u{201C}\(failed.playlist.name)\u{201D}", error: failed.error,
                              isRetrying: store.loadingPlaylists.contains(failed.playlist.id)) {
                Task { await store.refresh(failed.playlist.id, forceGuide: true) }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 8)
        } else if store.isGuideLoading {
            LiveTVStatusLine(text: "Updating the guide\u{2026}").padding(.horizontal, Spacing.page).padding(.bottom, 8)
        } else if let failure = store.playlists.lazy.compactMap({ p in store.guideErrors[p.id].map { (p, $0) } }).first {
            LiveTVErrorBanner(title: "No guide for \u{201C}\(failure.0.name)\u{201D}", error: failure.1) {
                Task { await store.refreshGuide(failure.0.id, force: true) }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 8)
        } else if let openSources, withoutGuide > 0, !store.isLoading {
            HStack(spacing: 8) {
                Text(withoutGuide == 1 ? "1 source has no guide." : "\(withoutGuide) sources have no guide.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
                Spacer(minLength: 0)
                Button("Open sources", action: openSources).buttonStyle(.studio(.secondary, size: .small))
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .studioGroup(radius: 10)
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 8)
        }
    }

    // MARK: Classic

    private var classic: some View {
        let metrics = metrics
        return Group {
            if !resolved {
                LiveTVSkeletonList()
            } else if channels.isEmpty {
                ContentUnavailableView("No channels in \(filter.title)", systemImage: "calendar.day.timeline.left",
                                       description: Text("Pick another group above."))
            } else {
                grid(metrics)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                LiveTVChipsBar(filter: $filter)
                status
            }
        }
        .navigationTitle("TV Guide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.select()
                    windowStart = Self.anchor(Date())
                    now = Date()
                    withAnimation(.harbor(0.35)) { position.scrollTo(x: 0) }
                } label: {
                    Label("Jump to now", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityLabel("Jump to now")
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if store.isGuideLoading {
            LiveTVStatusLine(text: "Updating the guide\u{2026}")
                .padding(.horizontal, Spacing.page)
                .padding(.vertical, 8)
                .background(Color.canvas)
        } else if let failure = store.playlists.lazy.compactMap({ p in store.guideErrors[p.id].map { (p, $0) } }).first {
            LiveTVErrorBanner(title: "No guide for \u{201C}\(failure.0.name)\u{201D}", error: failure.1) {
                Task { await store.refreshGuide(failure.0.id, force: true) }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 8)
            .background(Color.canvas)
        }
    }

    private func grid(_ m: GuideMetrics) -> some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(channels) { channel in
                        GuideRow(channel: channel, metrics: m, now: now, scroll: scroll,
                                 play: { play(channel) },
                                 select: { selection = GuideSelection(channel: channel, programme: $0) },
                                 details: details.map { open in { open(channel, channels) } })
                    }
                    if channels.count >= Self.rowLimit {
                        GuidePinned(scroll: scroll) {
                            Text("Showing the first \(Self.rowLimit.formatted()) channels. Pick a group to narrow the guide.")
                                .font(.footnote)
                                .foregroundStyle(Color.inkSubtle)
                                .padding(Spacing.page)
                                .frame(width: 320, alignment: .leading)
                        }
                    }
                } header: {
                    GuideRuler(metrics: m, now: now, scroll: scroll)
                }
            }
            .frame(width: m.channelWidth + m.timelineWidth, alignment: .leading)
        }
        .scrollPosition($position)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentOffset.x + geometry.contentInsets.leading)
        } action: { _, new in
            scroll.x = new
            let slot = Int((new / 4 / 30).rounded())
            if slot != scroll.slot { scroll.slot = slot }
        }
        .refreshable { await store.refreshAllGuides() }
    }

    private func play(_ channel: LiveChannel) {
        Haptics.tap()
        store.play(channel, in: channels)
    }
}

// MARK: - Pinned leading column

/// Keeps its content at the leading edge of the viewport while the guide scrolls sideways.
private struct GuidePinned<Content: View>: View {
    let scroll: LiveTVGuideScroll
    @ViewBuilder var content: Content

    var body: some View {
        content.offset(x: scroll.x)
    }
}

// MARK: - Ruler

private struct GuideRuler: View {
    let metrics: GuideMetrics
    let now: Date
    let scroll: LiveTVGuideScroll

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        HStack(spacing: 0) {
            GuidePinned(scroll: scroll) {
                Color.canvas.frame(width: metrics.channelWidth, height: metrics.rulerHeight)
            }
            .zIndex(2)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<metrics.hours * 2, id: \.self) { slot in
                        let seconds = metrics.startSeconds + slot * 1800
                        let isHour = Calendar.current.component(.minute, from: Date(timeIntervalSince1970: TimeInterval(seconds))) == 0
                        Text(Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .omitted, time: .shortened))
                            .font(.studio(Studio.metaSize, isHour ? .medium : .regular).monospacedDigit())
                            .foregroundStyle(isHour ? Color.ink : Color.inkSubtle)
                            .lineLimit(1)
                            .padding(.leading, 4)
                            .frame(width: 30 * metrics.scale, height: metrics.rulerHeight, alignment: .leading)
                    }
                }
                let nowX = metrics.x(Int(now.timeIntervalSince1970))
                if nowX >= 0, nowX <= metrics.timelineWidth {
                    Text(now.formatted(date: .omitted, time: .shortened))
                        .font(.studio(Studio.microSize, .medium).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Color.danger, in: Capsule())
                        .fixedSize()
                        .alignmentGuide(.leading) { $0.width / 2 }
                        .offset(x: nowX, y: (metrics.rulerHeight - 20) / 2)
                }
            }
            .frame(width: metrics.timelineWidth, height: metrics.rulerHeight, alignment: .topLeading)
        }
        .background(Color.canvas)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }

    private var classic: some View {
        let slots = metrics.hours * 2
        let slotWidth = 30 * metrics.scale
        return HStack(spacing: 0) {
            GuidePinned(scroll: scroll) {
                Text(metrics.start.formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 8)
                    .frame(width: metrics.channelWidth, height: metrics.rulerHeight, alignment: .leading)
                    .background(Color.canvas)
                    .overlay(alignment: .trailing) { Rectangle().fill(Color.edgeSoft).frame(width: 1) }
            }
            .zIndex(2)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<slots, id: \.self) { slot in
                        let date = metrics.start.addingTimeInterval(TimeInterval(slot * 1800))
                        Text(date.formatted(date: .omitted, time: .shortened))
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(Color.inkSubtle)
                            .lineLimit(1)
                            .padding(.leading, 6)
                            .frame(width: slotWidth, height: metrics.rulerHeight, alignment: .leading)
                            .overlay(alignment: .leading) { Rectangle().fill(Color.edgeSoft).frame(width: 1, height: 10) }
                    }
                }
                // "Now" marker on the ruler.
                let nowX = metrics.x(Int(now.timeIntervalSince1970))
                if nowX >= 0, nowX <= metrics.timelineWidth {
                    Text(now.formatted(date: .omitted, time: .shortened))
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.onAccent)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(Color.accent, in: Capsule())
                        .fixedSize()
                        .alignmentGuide(.leading) { $0.width / 2 }
                        .offset(x: nowX, y: (metrics.rulerHeight - 20) / 2)
                        .accessibilityLabel("Now")
                }
            }
            .frame(width: metrics.timelineWidth, height: metrics.rulerHeight, alignment: .topLeading)
        }
        .background(Color.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.edgeSoft).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }
}

// MARK: - Row

private struct GuideRow: View {
    let channel: LiveChannel
    let metrics: GuideMetrics
    let now: Date
    let scroll: LiveTVGuideScroll
    let play: () -> Void
    let select: (EPGProgramme) -> Void
    let details: (() -> Void)?

    @State private var store = LiveTVStore.shared

    var body: some View {
        Group {
            if Studio.on { studio } else { classic }
        }
        .task(id: channel.id) { await store.loadShortGuideIfNeeded(for: channel) }
    }

    private var studio: some View {
        let nowSeconds = Int(now.timeIntervalSince1970)
        let programmes = visibleProgrammes()
        return HStack(spacing: 0) {
            GuidePinned(scroll: scroll) { studioChannelCell }
                .zIndex(2)
            ZStack(alignment: .topLeading) {
                if programmes.isEmpty {
                    Button(action: play) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.surface)
                            .overlay(alignment: .leading) {
                                // Stays in sight, as the cell is a whole day wide.
                                GuidePinned(scroll: scroll) {
                                    Text("No guide information").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).padding(.leading, 12)
                                }
                            }
                            .frame(width: metrics.timelineWidth, height: metrics.rowHeight - 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .accessibilityLabel("\(channel.name), no guide information. Plays the channel.")
                } else {
                    ForEach(programmes) { programme in
                        studioBlock(programme, live: nowSeconds >= programme.start && nowSeconds < programme.end)
                    }
                }
                let nowX = metrics.x(nowSeconds)
                if nowX >= 0, nowX <= metrics.timelineWidth {
                    Rectangle().fill(Color.danger)
                        .frame(width: 1.5, height: metrics.rowHeight)
                        .offset(x: nowX - 0.75)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: metrics.timelineWidth, height: metrics.rowHeight, alignment: .topLeading)
            .clipped()
        }
        .frame(height: metrics.rowHeight)
    }

    private var studioChannelCell: some View {
        Button(action: play) {
            Group {
                if metrics.isWide {
                    HStack(spacing: 12) {
                        ChannelLogo(url: channel.logo, name: channel.name, size: 44, width: 62)
                        studioName.lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ChannelLogo(url: channel.logo, name: channel.name, size: metrics.rowHeight - 26, width: 68)
                        studioName.lineLimit(1)
                    }
                }
            }
            .padding(.leading, Spacing.page)
            .padding(.trailing, 6)
            .frame(width: metrics.channelWidth, height: metrics.rowHeight, alignment: .leading)
            .background(Color.canvas)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioDimStyle())
        .contextMenu {
            Button("Play", systemImage: "play", action: play)
            if let details { Button("Channel details", systemImage: "info.circle", action: details) }
            Button(store.isFavourite(channel) ? "Remove from favorites" : "Add to favorites",
                   systemImage: store.isFavourite(channel) ? "star.slash" : "star") {
                Haptics.tap()
                store.toggleFavourite(channel)
            }
            MultiviewMenuButton(channel: channel)
        }
        .accessibilityLabel("\(channel.name). Plays the channel.")
    }

    private var studioName: some View {
        // Sized for its narrow column; the row itself grows with the text size.
        Text(channel.name)
            .font(.system(size: metrics.isWide ? 13 : 10.5, weight: .medium))
            .foregroundStyle(metrics.isWide ? Color.ink : Color.inkMuted)
    }

    private func studioBlock(_ programme: EPGProgramme, live: Bool) -> some View {
        let x0 = max(0, metrics.x(programme.start))
        let width = max(2, min(metrics.timelineWidth, metrics.x(programme.end)) - x0 - 3)
        let roomy = width >= 44
        let time = programme.startDate.formatted(date: .omitted, time: .shortened)
        return Button {
            Haptics.tap()
            select(programme)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                if roomy {
                    Text(programme.title)
                        .font(.studio(Studio.metaSize, .medium))
                        .foregroundStyle(live ? Color.ink : Color.inkMuted)
                        .lineLimit(width >= 110 ? 2 : 1)
                        .multilineTextAlignment(.leading)
                    if width >= 96 {
                        Text(time).font(.studio(Studio.microSize).monospacedDigit()).foregroundStyle(Color.inkSubtle).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, roomy ? 10 : 0)
            .padding(.vertical, 7)
            .frame(width: width, height: metrics.rowHeight - 4, alignment: .topLeading)
            .background(live ? Color.raised : Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: x0, y: 2)
        .accessibilityLabel("\(programme.title), \(time) to \(programme.endDate.formatted(date: .omitted, time: .shortened))\(live ? ", on now" : "")")
    }

    private var classic: some View {
        let nowSeconds = Int(now.timeIntervalSince1970)
        let programmes = visibleProgrammes()
        return HStack(spacing: 0) {
            GuidePinned(scroll: scroll) { channelCell }
                .zIndex(2)
            ZStack(alignment: .topLeading) {
                if programmes.isEmpty {
                    Button(action: play) {
                        Text("No guide information")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                            .padding(.horizontal, 10)
                            .frame(width: metrics.timelineWidth - 2, height: metrics.rowHeight - 6, alignment: .leading)
                            .background(Color.surface.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 3)
                    .accessibilityLabel("\(channel.name), no guide information. Plays the channel.")
                } else {
                    ForEach(programmes) { programme in
                        block(programme, live: nowSeconds >= programme.start && nowSeconds < programme.end)
                    }
                }
                let nowX = metrics.x(nowSeconds)
                if nowX >= 0, nowX <= metrics.timelineWidth {
                    Rectangle()
                        .fill(Color.accent)
                        .frame(width: 2, height: metrics.rowHeight)
                        .offset(x: nowX - 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: metrics.timelineWidth, height: metrics.rowHeight, alignment: .topLeading)
            .clipped()
        }
        .frame(height: metrics.rowHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.edgeSoft).frame(height: 1) }
    }

    private var channelCell: some View {
        Button(action: play) {
            HStack(spacing: 10) {
                ChannelLogo(url: channel.logo, name: channel.name, size: min(44, metrics.rowHeight - 16))
                if metrics.channelWidth > 120 {
                    VStack(alignment: .leading, spacing: 1) {
                        if let number = channel.number {
                            Text(String(number)).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(Color.inkSubtle)
                        }
                        Text(channel.name)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, metrics.channelWidth > 120 ? 12 : 0)
            .frame(width: metrics.channelWidth, height: metrics.rowHeight)
            .background(Color.canvas)
            .overlay(alignment: .trailing) { Rectangle().fill(Color.edgeSoft).frame(width: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            Button("Play", systemImage: "play", action: play)
            MultiviewMenuButton(channel: channel)
        }
        .accessibilityLabel("\(channel.name). Plays the channel.")
    }

    private func visibleProgrammes() -> [EPGProgramme] {
        let all = store.programmes(for: channel)
        guard !all.isEmpty else { return [] }
        let start = metrics.startSeconds, end = metrics.endSeconds
        // Binary search for the first programme that ends after the window starts.
        var lo = 0, hi = all.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if all[mid].end <= start { lo = mid + 1 } else { hi = mid }
        }
        var out: [EPGProgramme] = []
        var i = lo
        while i < all.count, all[i].start < end {
            out.append(all[i])
            i += 1
        }
        return out
    }

    private func block(_ programme: EPGProgramme, live: Bool) -> some View {
        let x0 = max(0, metrics.x(programme.start))
        let x1 = min(metrics.timelineWidth, metrics.x(programme.end))
        let width = max(2, x1 - x0 - 2)
        let roomy = width >= 44
        return Button {
            Haptics.tap()
            select(programme)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                if roomy {
                    Text(programme.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(live ? Color.ink : Color.inkMuted)
                        .lineLimit(width >= 110 ? 2 : 1)
                        .multilineTextAlignment(.leading)
                    if width >= 96 {
                        Text(programme.startDate.formatted(date: .omitted, time: .shortened))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.inkSubtle)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, roomy ? 8 : 0)
            .padding(.vertical, 6)
            .frame(width: width, height: metrics.rowHeight - 6, alignment: .topLeading)
            .background(live ? Color.elevated : Color.surface, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(live ? Color.accent.opacity(0.55) : Color.edgeSoft, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: x0 + 1, y: 3)
        .accessibilityLabel("\(programme.title), \(programme.startDate.formatted(date: .omitted, time: .shortened)) to \(programme.endDate.formatted(date: .omitted, time: .shortened))\(live ? ", on now" : "")")
    }
}

// MARK: - Studio parts

/// "Today, 11:00" with arrows that move an hour. Its own view, as it follows the sideways scroll.
private struct GuideTimeStepper: View {
    let scroll: LiveTVGuideScroll
    let start: Date
    let now: Date
    let last: Date
    let jump: () -> Void
    let go: (Date) -> Void

    private var shown: Date { start.addingTimeInterval(Double(scroll.slot) * 1800) }

    var body: some View {
        let shown = shown
        HStack(spacing: 0) {
            arrow("chevron.left", "An hour earlier") { go(shown.addingTimeInterval(-3600)) }
            Menu {
                Button("Now", systemImage: "clock", action: jump)
                ForEach(stops, id: \.date) { stop in
                    Button(stop.title) { go(stop.date) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(title(shown)).font(.studio(Studio.labelSize, .medium).monospacedDigit()).foregroundStyle(Color.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.inkMuted)
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Guide time, \(title(shown))")
            arrow("chevron.right", "An hour later") { go(shown.addingTimeInterval(3600)) }
        }
        .background { Capsule().fill(Color.elevated).frame(height: 38) }
    }

    private func arrow(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkMuted)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(StudioDimStyle())
        .accessibilityLabel(label)
    }

    private func title(_ date: Date) -> String {
        let calendar = Calendar.current
        let day = calendar.isDateInToday(date) ? "Today" : calendar.isDateInTomorrow(date) ? "Tomorrow"
            : calendar.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.weekday(.wide))
        return "\(day), \(date.formatted(date: .omitted, time: .shortened))"
    }

    /// Every day the guide reaches: tomorrow in three parts, the evening of the days after.
    private var stops: [(title: String, date: Date)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let later = (2...7).compactMap { day in
            calendar.date(byAdding: .day, value: day, to: today).map { ("\($0.formatted(.dateTime.weekday(.wide))) evening", day, 20) }
        }
        return ([("Tonight", 0, 20), ("Tomorrow morning", 1, 8), ("Tomorrow afternoon", 1, 13), ("Tomorrow evening", 1, 20)] + later)
            .compactMap { name, day, hour in
                guard let date = calendar.date(byAdding: .day, value: day, to: today).flatMap({ calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }),
                      date > now, date < last else { return nil }
                return ("\(name), \(date.formatted(date: .omitted, time: .shortened))", date)
            }
    }
}

/// The shape of the guide while its channels are read.
private struct GuideSkeleton: View {
    let metrics: GuideMetrics

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<9, id: \.self) { row in
                    HStack(spacing: 3) {
                        Skeleton(radius: 8).frame(width: 68, height: 40)
                            .frame(width: metrics.channelWidth - Spacing.page, alignment: .leading)
                        Skeleton(radius: 8).frame(width: CGFloat(90 + (row * 47) % 110))
                        Skeleton(radius: 8)
                    }
                    .padding(.leading, Spacing.page)
                    .padding(.vertical, 2)
                    .frame(height: metrics.rowHeight)
                }
            }
            .padding(.top, metrics.rulerHeight)
        }
        .scrollDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading the guide")
    }
}

/// Small red mark for what is on air.
struct LivePill: View {
    var body: some View {
        Text("LIVE")
            .font(.studio(Studio.microSize, .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(minHeight: 20)
            .background(Color.danger, in: Capsule())
            .fixedSize()
            .accessibilityLabel("On now")
    }
}

/// One channel: what is on, what comes next, and every source that carries it.
struct LiveChannelSheet: View {
    let channel: LiveChannel
    let watch: (LiveChannel) -> Void
    let showGroup: () -> Void
    let hideGroup: () -> Void

    @State private var store = LiveTVStore.shared
    @State private var sources: [LiveChannel] = []
    @State private var selection: GuideSelection?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(store.now(for: channel, at: context.date))
                    ViewThatFits(in: .horizontal) {
                        actions(showsHide: true)
                        actions(showsHide: false)
                    }
                    .padding(.top, 18)
                    programmes(at: context.date).padding(.top, 26)
                    sourceList.padding(.top, 26)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 30)
                .padding(.bottom, 24)
            }
        }
        .background(Color.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await store.loadShortGuideIfNeeded(for: channel) }
        .task {
            let all = store.catalog.channels, key = channel.searchKey, id = channel.id
            sources = await Task.detached(priority: .userInitiated) {
                Array(all.filter { $0.searchKey == key && $0.id != id }.prefix(20))
            }.value
        }
        .sheet(item: $selection) { item in
            LiveTVProgrammeSheet(channel: item.channel, programme: item.programme) {
                selection = nil
                watch(item.channel)
            } willReplay: {
                selection = nil
                dismiss()
            }
        }
    }

    private func header(_ current: EPGProgramme?) -> some View {
        HStack(spacing: 16) {
            ChannelLogo(url: channel.logo, name: channel.name, size: 68, width: 96)
            VStack(alignment: .leading, spacing: 5) {
                Text(channel.name).font(.studio(22, .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    if current != nil { LivePill() }
                    Text([channel.number.map { "Channel \($0)" }, channel.group.isEmpty ? nil : channel.group].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func actions(showsHide: Bool) -> some View {
        let favourite = store.isFavourite(channel)
        let canHide = channel.group != LiveChannel.uncategorized || store.visibleGroups.count > 1
        return HStack(spacing: 8) {
            Button { watch(channel) } label: { Label("Watch", systemImage: "play.fill") }
                .buttonStyle(.studio(.primary))
            Button {
                Haptics.tap()
                store.toggleFavourite(channel)
            } label: {
                Label(favourite ? "Favorited" : "Favorite", systemImage: favourite ? "star.fill" : "star")
            }
            .buttonStyle(.studio(.secondary))
            .accessibilityLabel(favourite ? "Remove from favorites" : "Add to favorites")
            if showsHide, canHide {
                Button("Hide group", action: hideGroup).buttonStyle(.studio(.secondary))
            }
            Menu {
                MultiviewMenuButton(channel: channel)
                if canHide {
                    Button("Show this group", systemImage: "square.stack", action: showGroup)
                    if !showsHide { Button("Hide group", systemImage: "eye.slash", action: hideGroup) }
                }
            } label: {
                StudioIcon(symbol: "ellipsis")
            }
            .accessibilityLabel("More")
            if !showsHide { Spacer(minLength: 0) }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func programmes(at date: Date) -> some View {
        let seconds = Int(date.timeIntervalSince1970)
        let list = Array(store.programmes(for: channel).lazy.filter { $0.end > seconds }.prefix(8))
        sheetTitle("Guide")
        if list.isEmpty {
            Text("No programme information for this channel.").font(.studio(Studio.labelSize)).foregroundStyle(Color.inkSubtle)
        } else {
            VStack(spacing: 0) {
                ForEach(list) { programme in
                    Button {
                        Haptics.tap()
                        selection = GuideSelection(channel: channel, programme: programme)
                    } label: {
                        programmeRow(programme, at: date, live: programme.start <= seconds)
                    }
                    .buttonStyle(StudioDimStyle())
                }
            }
        }
    }

    private func programmeRow(_ programme: EPGProgramme, at date: Date, live: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(programme.startDate.formatted(date: .omitted, time: .shortened))
                .font(.studio(Studio.metaSize).monospacedDigit()).foregroundStyle(Color.inkSubtle)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(programme.title).font(.studio(Studio.bodySize, live ? .medium : .regular))
                    .foregroundStyle(live ? Color.ink : Color.inkMuted).lineLimit(2).multilineTextAlignment(.leading)
                if live { LiveProgressBar(value: programme.progress(at: date)).frame(maxWidth: 200) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var sourceList: some View {
        VStack(alignment: .leading, spacing: 0) {
            sheetTitle("Sources")
            ForEach([channel] + sources) { item in
                Button { watch(item) } label: {
                    StudioRow(title: store.playlist(item.playlistID)?.name ?? "Playlist", detail: item.group.isEmpty ? item.name : item.group) {
                        EmptyView()
                    } trailing: {
                        Image(systemName: "play.fill").font(.system(size: 13)).foregroundStyle(Color.inkMuted).frame(width: 28).accessibilityHidden(true)
                    }
                }
                .buttonStyle(StudioDimStyle())
                .accessibilityHint("Plays the channel from this source")
            }
        }
    }

    private func sheetTitle(_ text: String) -> some View {
        Text(text).font(.studio(17, .semibold)).foregroundStyle(Color.ink).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Programme details

/// Details for one guide entry, with a Watch button while it is on air.
struct LiveTVProgrammeSheet: View {
    let channel: LiveChannel
    let programme: EPGProgramme
    let watch: () -> Void
    /// Closes a sheet this one was opened from: the player can't come up while that is still there.
    var willReplay: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 26

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let live = programme.isLive(at: context.date)
            let upcoming = programme.start > Int(context.date.timeIntervalSince1970)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        ChannelLogo(url: channel.logo, name: channel.name, size: 44, width: 62)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name).font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                            Text(timeLine).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
                        }
                        Spacer(minLength: 8)
                        if live { LivePill() }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(programme.title).font(.studio(24, .semibold)).foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        if let category = programme.category {
                            Text(category).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
                        }
                    }
                    if live {
                        VStack(alignment: .leading, spacing: 7) {
                            LiveProgressBar(value: programme.progress(at: context.date))
                            Text(remaining(at: context.date)).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                        }
                    }
                    studioActions(live: live, upcoming: upcoming)
                    Text(programme.desc ?? "No description is available for this programme.")
                        .font(.studio(Studio.bodySize))
                        .foregroundStyle(programme.desc == nil ? Color.inkSubtle : Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 30)
                .padding(.bottom, 24)
            }
        }
        .background(Color.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// What suits the moment is the white pill: Watch on air, a reminder before, the replay after.
    private func studioActions(live: Bool, upcoming: Bool) -> some View {
        let canReplay = !upcoming && LiveTVStore.shared.canReplay(programme, on: channel)
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { studioButtons(live: live, upcoming: upcoming, canReplay: canReplay) }.fixedSize()
                VStack(alignment: .leading, spacing: 8) { studioButtons(live: live, upcoming: upcoming, canReplay: canReplay) }
            }
            if upcoming, LiveReminders.shared.denied {
                Text("Allow notifications for Harbor in the Settings app first.").font(.studio(Studio.metaSize)).foregroundStyle(Color.danger)
            }
            if !live {
                Text(upcoming ? "This programme starts \(programme.startDate.formatted(.relative(presentation: .named)))."
                              : "This programme has ended.")
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
            }
        }
    }

    @ViewBuilder
    private func studioButtons(live: Bool, upcoming: Bool, canReplay: Bool) -> some View {
        if live {
            Button(action: watch) { Label("Watch", systemImage: "play.fill") }.buttonStyle(.studio(.primary))
        }
        if canReplay {
            Button {
                dismiss()
                willReplay?()
                LiveTVStore.shared.replay(programme, on: channel)
            } label: {
                Label("Watch from the start", systemImage: "backward.end.fill")
            }
            .buttonStyle(.studio(live ? .secondary : .primary))
        }
        if upcoming {
            let on = LiveReminders.shared.has(programme, on: channel)
            Button { Task { await LiveReminders.shared.toggle(programme, on: channel) } } label: {
                Label(on ? "Reminder is set" : "Remind me", systemImage: on ? "bell.fill" : "bell")
            }
            .buttonStyle(.studio(on ? .secondary : .primary))
        }
        if !live {
            Button(action: watch) { Label("Watch \(channel.name) now", systemImage: "play.fill").lineLimit(1) }
                .buttonStyle(.studio(.secondary))
        }
    }

    private var classic: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let live = programme.isLive(at: context.date)
            let upcoming = programme.start > Int(context.date.timeIntervalSince1970)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        ChannelLogo(url: channel.logo, name: channel.name, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                            Text(timeLine).font(.footnote).foregroundStyle(Color.inkMuted)
                        }
                        Spacer(minLength: 8)
                        if live {
                            Text("LIVE")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.onAccent)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Color.accent, in: Capsule())
                                .accessibilityLabel("On now")
                        }
                    }

                    Text(programme.title)
                        .font(.display(min(titleSize, 36), weight: .medium))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if live {
                        VStack(alignment: .leading, spacing: 6) {
                            LiveProgressBar(value: programme.progress(at: context.date))
                            Text(remaining(at: context.date)).font(.footnote).foregroundStyle(Color.inkSubtle)
                        }
                    }

                    if let category = programme.category {
                        Text(category)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.inkMuted)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Color.elevated, in: Capsule())
                    }

                    Text(programme.desc ?? "No description is available for this programme.")
                        .font(.body)
                        .foregroundStyle(programme.desc == nil ? Color.inkSubtle : Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 16)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if !upcoming, LiveTVStore.shared.canReplay(programme, on: channel) {
                        Button {
                            dismiss()
                            LiveTVStore.shared.replay(programme, on: channel)
                        } label: {
                            Label("Watch from the start", systemImage: "backward.end.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GlassPillStyle())
                    }
                    if live {
                        Button(action: watch) {
                            Label("Watch", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryPillStyle(tint: .accent, foreground: .onAccent))
                    } else {
                        Button(action: watch) {
                            Label("Watch \(channel.name) now", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GlassPillStyle())
                        if upcoming {
                            let on = LiveReminders.shared.has(programme, on: channel)
                            Button { Task { await LiveReminders.shared.toggle(programme, on: channel) } } label: {
                                Label(on ? "Reminder is set" : "Remind me", systemImage: on ? "bell.fill" : "bell").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(GlassPillStyle())
                            if LiveReminders.shared.denied {
                                Text("Allow notifications for Harbor in the Settings app first.").font(.footnote).foregroundStyle(Color.danger)
                            }
                        }
                        Text(upcoming ? "This programme starts \(programme.startDate.formatted(.relative(presentation: .named)))."
                                      : "This programme has ended.")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .background(Color.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var timeLine: String {
        let day = Calendar.current.isDateInToday(programme.startDate) ? "Today"
            : programme.startDate.formatted(.dateTime.weekday(.wide))
        let range = "\(programme.startDate.formatted(date: .omitted, time: .shortened)) \u{2013} \(programme.endDate.formatted(date: .omitted, time: .shortened))"
        let minutes = (programme.end - programme.start) / 60
        return "\(day), \(range) \u{00B7} \(minutes) min"
    }

    private func remaining(at date: Date) -> String {
        let minutes = max(1, Int((Double(programme.end) - date.timeIntervalSince1970) / 60))
        return "\(minutes) min left"
    }
}
