import SwiftUI
import Observation

/// Horizontal scroll distance of the guide. Only the pinned channel cells read it, so scrolling
/// re-evaluates a dozen small views rather than every programme block.
@Observable
final class LiveTVGuideScroll {
    var x: CGFloat = 0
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

    @State private var store = LiveTVStore.shared
    @State private var channels: [LiveChannel] = []
    @State private var resolved = false
    @State private var now = Date()
    @State private var windowStart = LiveTVGuideView.anchor(Date())
    @State private var scroll = LiveTVGuideScroll()
    @State private var position = ScrollPosition(edge: .top)
    @State private var selection: GuideSelection?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .footnote) private var rowHeight: CGFloat = 64

    /// Rendering more rows than this makes the scroll bar meaningless; a group is the better tool.
    private static let rowLimit = 1000

    private struct QueryKey: Hashable {
        var filter: LiveFilter
        var catalog: Int
        var favourites: Int
    }

    private var queryKey: QueryKey {
        QueryKey(filter: filter, catalog: store.catalogRevision, favourites: filter == .favourites ? store.favouritesRevision : 0)
    }

    private var metrics: GuideMetrics {
        GuideMetrics(channelWidth: sizeClass == .regular ? 168 : 76, rowHeight: min(max(rowHeight, 60), 96), start: windowStart)
    }

    /// The guide starts on the half hour before "30 minutes ago", so the now line sits near the left edge.
    private static func anchor(_ date: Date) -> Date {
        let t = Int(date.timeIntervalSince1970) - 1800
        return Date(timeIntervalSince1970: TimeInterval(t - t % 1800))
    }

    var body: some View {
        let metrics = metrics
        Group {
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
        .harborBackground()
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
        .task(id: queryKey) {
            let result = await store.channels(for: filter, search: "")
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
                if now.timeIntervalSince(windowStart) > 3 * 3600, scroll.x < 8 { windowStart = Self.anchor(now) }
            }
        }
        .sheet(item: $selection) { item in
            LiveTVProgrammeSheet(channel: item.channel, programme: item.programme) {
                selection = nil
                play(item.channel)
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
                                 select: { selection = GuideSelection(channel: channel, programme: $0) })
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
        let slots = metrics.hours * 2
        let slotWidth = 30 * metrics.scale
        HStack(spacing: 0) {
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

    @State private var store = LiveTVStore.shared

    var body: some View {
        let nowSeconds = Int(now.timeIntervalSince1970)
        let programmes = visibleProgrammes()
        HStack(spacing: 0) {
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
        .task(id: channel.id) { await store.loadShortGuideIfNeeded(for: channel) }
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

// MARK: - Programme details

/// Details for one guide entry, with a Watch button while it is on air.
struct LiveTVProgrammeSheet: View {
    let channel: LiveChannel
    let programme: EPGProgramme
    let watch: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 26

    var body: some View {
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
