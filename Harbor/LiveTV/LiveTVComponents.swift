import SwiftUI
import UIKit
import ImageIO

// MARK: - Logo loading

/// Memory + disk cache for channel logos, downsampled so a grid of 4K PNGs stays cheap.
final class ChannelLogoCache: @unchecked Sendable {
    static let shared = ChannelLogoCache()

    private let memory = NSCache<NSString, UIImage>()
    private let urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 120 << 20)
    private let session: URLSession
    private let lock = NSLock()
    private var failed = Set<String>()

    private init() {
        memory.countLimit = 800
        let c = URLSessionConfiguration.default
        c.urlCache = urlCache
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 15
        c.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: c)
    }

    var diskUsage: Int64 { Int64(urlCache.currentDiskUsage) }

    func cached(_ url: String?) -> UIImage? {
        guard let url else { return nil }
        return memory.object(forKey: url as NSString)
    }

    func clear() {
        memory.removeAllObjects()
        urlCache.removeAllCachedResponses()
        lock.withLock { failed.removeAll() }
    }

    func load(_ urlString: String) async -> UIImage? {
        if let hit = memory.object(forKey: urlString as NSString) { return hit }
        if lock.withLock({ failed.contains(urlString) }) { return nil }
        guard urlString.hasPrefix("http"),
              let url = URL(string: urlString)
                ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)) else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
            guard let image = Self.downsample(data, maxPixel: 240) else { throw URLError(.cannotDecodeContentData) }
            memory.setObject(image, forKey: urlString as NSString)
            return image
        } catch is CancellationError {
            return nil
        } catch let error as URLError where error.code == .cancelled {
            return nil
        } catch {
            _ = lock.withLock { failed.insert(urlString) }
            return nil
        }
    }

    private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Channel logo on a subtle tile, with the channel's initials while loading or when there is no logo.
struct ChannelLogo: View {
    let url: String?
    let name: String
    var size: CGFloat = 52
    var cornerRadius: CGFloat = Radius.md
    /// Studio only: a tile wider than it is tall, which suits most channel logos.
    var width: CGFloat?

    @State private var image: UIImage?

    init(url: String?, name: String, size: CGFloat = 52, cornerRadius: CGFloat = Radius.md, width: CGFloat? = nil) {
        self.width = width
        self.url = url
        self.name = name
        self.size = size
        self.cornerRadius = cornerRadius
        _image = State(initialValue: ChannelLogoCache.shared.cached(url))
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Studio.on ? min(cornerRadius, 8) : cornerRadius, style: .continuous).fill(Color.elevated)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .scaledToFit()
                    .padding(Studio.on ? 6 : size * 0.12)
                    .transition(.opacity)
            } else {
                Text(LiveTVText.monogram(name))
                    .font(.system(size: size * 0.32, weight: Studio.on ? .medium : .semibold, design: Studio.on ? .default : .rounded))
                    .foregroundStyle(Color.inkSubtle)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(4)
            }
        }
        .frame(width: Studio.on ? width ?? size : size, height: size)
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Studio.on ? Color.clear : Color.edgeSoft, lineWidth: 1))
        .task(id: url) {
            guard let url, !url.isEmpty else { image = nil; return }
            if let hit = ChannelLogoCache.shared.cached(url) { image = hit; return }
            image = nil
            if let loaded = await ChannelLogoCache.shared.load(url), !Task.isCancelled {
                withAnimation(.harbor(0.2)) { image = loaded }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Chips

/// Horizontally scrolling filter chips: All, Favorites, Recent, then the playlist's groups in order.
struct LiveTVChipsBar: View {
    @Binding var filter: LiveFilter
    var dimmed = false

    @State private var store = LiveTVStore.shared

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    studioChip(.favourites, symbol: "star.fill")
                    studioChip(.all)
                    if !store.recentIDs.isEmpty { studioChip(.recents) }
                    if !store.mostWatchedIDs.isEmpty { studioChip(.mostWatched) }
                    if store.hasTopNetworks { studioChip(.networks) }
                    ForEach(store.visibleGroups) { group in
                        studioChip(.group(group.name), symbol: store.isPinned(group.name) ? "pin.fill" : nil, count: group.count)
                            .contextMenu { groupMenu(group) }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .frame(height: 52)
            .onChange(of: filter) { _, new in
                withAnimation(.studioBase) { proxy.scrollTo(new, anchor: .center) }
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .animation(.studioBase, value: dimmed)
        .background(Color.canvas)
    }

    private func studioChip(_ value: LiveFilter, symbol: String? = nil, count: Int? = nil) -> some View {
        Chip(title: value.title, systemImage: symbol, isSelected: filter == value) {
            guard filter != value else { return }
            withAnimation(.studioBase) { filter = value }
        }
        .id(value)
        .accessibilityLabel(count.map { "\(value.title), \($0) channels" } ?? value.title)
    }

    @ViewBuilder
    private func groupMenu(_ group: LiveGroup) -> some View {
        Button(store.isPinned(group.name) ? "Unpin" : "Pin to the front", systemImage: store.isPinned(group.name) ? "pin.slash" : "pin") {
            store.togglePinned(group.name)
        }
        Button("Hide group", systemImage: "eye.slash") {
            if filter == .group(group.name) { filter = .all }
            store.setGroup(group.name, hidden: true)
        }
    }

    private var classic: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    chip(.all, symbol: nil)
                    chip(.favourites, symbol: "star.fill")
                    if !store.recentIDs.isEmpty { chip(.recents, symbol: "clock") }
                    if !store.mostWatchedIDs.isEmpty { chip(.mostWatched, symbol: "flame") }
                    if store.hasTopNetworks { chip(.networks, symbol: "antenna.radiowaves.left.and.right") }
                    ForEach(store.visibleGroups) { group in
                        chip(.group(group.name), symbol: store.isPinned(group.name) ? "pin.fill" : nil, count: group.count)
                            .contextMenu { groupMenu(group) }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .frame(height: 52)
            .onChange(of: filter) { _, new in
                withAnimation(.harbor()) { proxy.scrollTo(new, anchor: .center) }
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .animation(.harbor(), value: dimmed)
        .background(Color.canvas.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.edgeSoft).frame(height: 1) }
    }

    private func chip(_ value: LiveFilter, symbol: String?, count: Int? = nil) -> some View {
        let selected = filter == value
        return Button {
            guard filter != value else { return }
            Haptics.select()
            withAnimation(.harbor()) { filter = value }
        } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.caption.weight(.semibold)) }
                Text(value.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? Color.onAccent : Color.inkMuted)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(selected ? Color.accent : Color.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.edgeSoft, lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .id(value)
        .accessibilityLabel(count.map { "\(value.title), \($0) channels" } ?? value.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Progress

/// Thin capsule progress bar for the programme that is on now.
struct LiveProgressBar: View {
    var value: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.raised)
                Capsule().fill(Color.accent).frame(width: max(3, geo.size.width * (value ?? 0)))
            }
        }
        .frame(height: Studio.on ? 2 : 3)
        .opacity(value == nil ? 0 : 1)
        .accessibilityHidden(true)
    }
}

// MARK: - Rows and tiles

/// List row: logo, number + name, what's on now with progress, what's next.
struct LiveChannelRow: View {
    let channel: LiveChannel
    let now: Date

    @State private var store = LiveTVStore.shared
    @ScaledMetric(relativeTo: .body) private var logoSize: CGFloat = 52

    var body: some View {
        let schedule = store.schedule(for: channel, at: now)
        let favourite = store.isFavourite(channel)
        Group {
            if Studio.on { studio(schedule, favourite: favourite) } else { classic(schedule, favourite: favourite) }
        }
        .contentShape(Rectangle())
        .task(id: channel.id) { await store.loadShortGuideIfNeeded(for: channel) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(schedule, favourite: favourite))
        .accessibilityAddTraits(.isButton)
    }

    private func studio(_ schedule: (now: EPGProgramme?, next: EPGProgramme?), favourite: Bool) -> some View {
        HStack(spacing: 14) {
            ChannelLogo(url: channel.logo, name: channel.name, size: 48, width: 68)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(channel.name).font(.studio(Studio.bodySize, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                    if let number = channel.number {
                        Text(String(number)).font(.studio(Studio.metaSize).monospacedDigit()).foregroundStyle(Color.inkSubtle)
                    }
                    if favourite { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color.inkMuted) }
                }
                Text(schedule.now?.title ?? "No programme information")
                    .font(.studio(Studio.metaSize))
                    .foregroundStyle(schedule.now == nil ? Color.inkSubtle : Color.inkMuted)
                    .lineLimit(1)
                if let current = schedule.now {
                    LiveProgressBar(value: current.progress(at: now)).frame(maxWidth: 180).padding(.vertical, 2)
                }
                if let next = schedule.next {
                    Text(nextLine(next)).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 72)
    }

    private func classic(_ schedule: (now: EPGProgramme?, next: EPGProgramme?), favourite: Bool) -> some View {
        HStack(spacing: 12) {
            ChannelLogo(url: channel.logo, name: channel.name, size: min(logoSize, 72))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let number = channel.number {
                        Text(String(number))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.inkSubtle)
                    }
                    Text(channel.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    if favourite {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(Color.accent)
                    }
                }
                Text(schedule.now?.title ?? "No programme information")
                    .font(.subheadline)
                    .foregroundStyle(schedule.now == nil ? Color.inkSubtle : Color.inkMuted)
                    .lineLimit(1)
                LiveProgressBar(value: schedule.now?.progress(at: now))
                    .padding(.vertical, 1)
                Text(nextLine(schedule.next))
                    .font(.caption)
                    .foregroundStyle(Color.inkSubtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }

    private func nextLine(_ next: EPGProgramme?) -> String {
        guard let next else { return " " }
        return "\(next.startDate.formatted(date: .omitted, time: .shortened))  \(next.title)"
    }

    private func accessibilityText(_ schedule: (now: EPGProgramme?, next: EPGProgramme?), favourite: Bool) -> String {
        var parts: [String] = []
        if let number = channel.number { parts.append("Channel \(number)") }
        parts.append(channel.name)
        if favourite { parts.append("Favorite") }
        if let now = schedule.now { parts.append("Now: \(now.title)") }
        if let next = schedule.next {
            parts.append("Next at \(next.startDate.formatted(date: .omitted, time: .shortened)): \(next.title)")
        }
        return parts.joined(separator: ", ")
    }
}

/// Grid tile: large logo, name, what's on now.
struct LiveChannelTile: View {
    let channel: LiveChannel
    let now: Date

    @State private var store = LiveTVStore.shared

    var body: some View {
        let current = store.now(for: channel, at: now)
        let favourite = store.isFavourite(channel)
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: Studio.on ? 10 : Radius.lg, style: .continuous).fill(Color.surface)
                LogoFill(url: channel.logo, name: channel.name)
            }
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Studio.on ? Color.clear : Color.edgeSoft, lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if favourite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                        .padding(7)
                }
            }
            .overlay(alignment: .bottom) {
                LiveProgressBar(value: current?.progress(at: now))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                    .font(Studio.on ? .studio(Studio.labelSize, .medium) : .footnote.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                Text(current?.title ?? " ")
                    .font(Studio.on ? .studio(Studio.metaSize) : .caption)
                    .foregroundStyle(Color.inkSubtle)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .task(id: channel.id) { await store.loadShortGuideIfNeeded(for: channel) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([channel.name, favourite ? "Favorite" : nil, current.map { "Now: \($0.title)" }]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// Logo that fills its container (grid tiles), monogram fallback.
private struct LogoFill: View {
    let url: String?
    let name: String
    @State private var image: UIImage?

    init(url: String?, name: String) {
        self.url = url
        self.name = name
        _image = State(initialValue: ChannelLogoCache.shared.cached(url))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFit().padding(16)
            } else {
                Text(LiveTVText.monogram(name))
                    .font(.system(size: Studio.on ? 22 : 26, weight: Studio.on ? .medium : .semibold, design: Studio.on ? .default : .rounded))
                    .foregroundStyle(Color.inkSubtle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            guard let url, !url.isEmpty else { image = nil; return }
            if let hit = ChannelLogoCache.shared.cached(url) { image = hit; return }
            image = nil
            if let loaded = await ChannelLogoCache.shared.load(url), !Task.isCancelled {
                withAnimation(.harbor(0.2)) { image = loaded }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Skeletons

/// Placeholder rows shown while cached channels are read or the first download runs.
struct LiveTVSkeletonList: View {
    var grid = false
    @State private var pulse = false

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        ScrollView {
            if grid {
                LazyVGrid(columns: LiveTVMetrics.gridColumns, spacing: 20) {
                    ForEach(0..<15, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            Skeleton(radius: 10).aspectRatio(4.0 / 3.0, contentMode: .fit)
                            Skeleton(radius: 4).frame(height: 11).padding(.trailing, 24)
                        }
                    }
                }
                .padding(.horizontal, Spacing.page).padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { i in
                        HStack(spacing: 14) {
                            Skeleton(radius: 8).frame(width: 68, height: 48)
                            VStack(alignment: .leading, spacing: 9) {
                                Skeleton(radius: 4).frame(width: CGFloat(110 + (i * 37) % 90), height: 12)
                                Skeleton(radius: 4).frame(width: CGFloat(150 + (i * 53) % 80), height: 10)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 84)
                        .padding(.horizontal, Spacing.page)
                    }
                }
            }
        }
        .scrollDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading channels")
    }

    private var classic: some View {
        ScrollView {
            if grid {
                LazyVGrid(columns: LiveTVMetrics.gridColumns, spacing: 16) {
                    ForEach(0..<12, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            block(radius: Radius.lg).aspectRatio(4.0 / 3.0, contentMode: .fit)
                            block().frame(height: 11).padding(.trailing, 24)
                        }
                    }
                }
                .padding(Spacing.page)
            } else {
                VStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { i in
                        HStack(spacing: 12) {
                            block(radius: Radius.md).frame(width: 52, height: 52)
                            VStack(alignment: .leading, spacing: 8) {
                                block().frame(width: CGFloat(110 + (i * 37) % 90), height: 13)
                                block().frame(width: CGFloat(170 + (i * 53) % 80), height: 10)
                                block().frame(height: 3)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, Spacing.page)
                    }
                }
            }
        }
        .scrollDisabled(true)
        .opacity(pulse ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading channels")
    }

    private func block(radius: CGFloat = 4) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.surface)
    }
}

enum LiveTVMetrics {
    /// Three tiles on a phone in portrait, more as the width grows.
    static let gridColumns = [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 12, alignment: .top)]
}

// MARK: - Banners

/// Inline error with a Retry button. Says what failed and what to do about it.
struct LiveTVErrorBanner: View {
    let title: String
    let error: LiveTVError
    var isRetrying = false
    let retry: () -> Void

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 16)).foregroundStyle(Color.danger).padding(.top, 12).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.ink)
                Text([error.errorDescription, error.recoverySuggestion].compactMap { $0 }.joined(separator: " "))
                    .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10)
            Spacer(minLength: 4)
            Button(action: retry) {
                if isRetrying { ProgressView().controlSize(.small) } else { Text("Retry") }
            }
            .buttonStyle(.studio(.secondary, size: .small))
            .disabled(isRetrying)
            .accessibilityLabel("Retry")
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 2)
        .studioGroup()
    }

    private var classic: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.danger)
                .font(.body)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Text([error.errorDescription, error.recoverySuggestion].compactMap { $0 }.joined(separator: " "))
                    .font(.footnote)
                    .foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(action: retry) {
                Group {
                    if isRetrying { ProgressView().controlSize(.small) } else { Text("Retry").font(.subheadline.weight(.semibold)) }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 14)
                .frame(minWidth: 64, minHeight: 34)
                .background(Color.raised, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressScale)
            .disabled(isRetrying)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .harborCard(radius: Radius.lg)
    }
}

/// Small status line ("Updating guide…").
struct LiveTVStatusLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.footnote).foregroundStyle(Color.inkMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension Date {
    /// "2 hours ago", for "Updated …" lines.
    var liveTVRelative: String {
        if abs(timeIntervalSinceNow) < 60 { return "just now" }
        return formatted(.relative(presentation: .named, unitsStyle: .wide))
    }
}
