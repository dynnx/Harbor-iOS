import SwiftUI
import AVKit

/// The strip above the tab bar while an audiobook is open.
struct AudiobookBar: View {
    @State private var isOpen = false
    private var player: AudiobookPlayer { .shared }

    var body: some View {
        if let title = player.title {
            HStack(spacing: 10) {
                Button { Haptics.tap(); isOpen = true } label: {
                    HStack(spacing: 10) {
                        MangaCover(url: title.cover, radius: 6).frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title.episode?.title ?? title.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                            Text(player.error != nil ? "Couldn't play" : player.chapter?.title ?? title.author ?? "Audiobook").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title.episode?.title ?? title.title). Open the player")
                Button { Haptics.tap(); player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .sheet(isPresented: $isOpen) { AudiobookPlayerView().presentationBackground(Color.canvas) }
        }
    }
}

/// The full player: cover, timeline, chapters, speed and sleep timer.
struct AudiobookPlayerView: View {
    @State private var scrub: Double?
    @State private var showsChapters = false
    @Environment(\.dismiss) private var dismiss
    private var player: AudiobookPlayer { .shared }

    var body: some View {
        NavigationStack {
            if let title = player.title {
                if Studio.on { studio(title) } else { content(title) }
            } else { Color.clear.onAppear { dismiss() } }
        }
    }

    // MARK: Studio

    /// The whole screen: big art, the name, a thin line, the controls, and three quiet pills.
    private func studio(_ title: AudioTitle) -> some View {
        ScrollView {
            VStack(spacing: 26) {
                MangaCover(url: title.cover, title: title.title, radius: 12).aspectRatio(1, contentMode: .fit).frame(maxWidth: 400)
                    .padding(.top, 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.episode?.title ?? title.title).font(.studio(22, .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                    let name = title.episode == nil ? title.author ?? "" : title.title
                    if !name.isEmpty { Text(name).font(.studio(16)).foregroundStyle(Color.inkMuted).lineLimit(1) }
                    if let chapter = player.chapter { Text(chapter.title).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkSubtle).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let error = player.error {
                    VStack(alignment: .leading, spacing: 10) {
                        StatusLine(kind: .failure, text: error)
                        Button("Try again") { player.retry() }.buttonStyle(.studio(.secondary))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                timeline
                controls
                ViewThatFits(in: .horizontal) { pills(wide: true); pills(wide: false) }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .top, spacing: 0) { studioTop(title) }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsChapters) { chapters }
    }

    private func studioTop(_ title: AudioTitle) -> some View {
        HStack(spacing: 8) {
            StudioIconButton(symbol: "chevron.down", label: "Close the player") { dismiss() }
            VStack(spacing: 1) {
                Text(title.isPodcast || title.episode != nil ? "Playing from podcast" : "Playing from audiobook").font(.studio(Studio.microSize)).foregroundStyle(Color.inkSubtle)
                Text(title.title).font(.studio(Studio.metaSize, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            Menu {
                if !player.chapters.isEmpty { Button { showsChapters = true } label: { Label("Chapters", systemImage: "list.bullet") } }
                Button(role: .destructive) { Haptics.tap(); player.stop(); dismiss() } label: { Label("Stop", systemImage: "stop.fill") }
            } label: { StudioIcon(symbol: "ellipsis") }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
        .background(Color.canvas)
    }

    private func pills(wide: Bool) -> some View {
        HStack(spacing: 8) {
            speedMenu { ReadingPillLabel(symbol: wide ? "gauge.with.dots.needle.50percent" : nil, title: Self.speed(player.speed)) }
            sleepMenu { ReadingPillLabel(symbol: wide ? "moon.zzz" : nil, title: sleepLabel) }
            if !player.chapters.isEmpty {
                Button { showsChapters = true } label: { ReadingPillLabel(symbol: wide ? "list.bullet" : nil, title: "Chapters") }.buttonStyle(.pressScale)
            }
            AirPlayButton().frame(width: 40, height: 40).background(Color.elevated, in: Circle()).frame(width: 44, height: 44).accessibilityLabel("AirPlay")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func speedMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            Picker("Speed", selection: Binding(get: { player.speed }, set: { player.speed = $0 })) {
                ForEach(AudiobookPlayer.speeds, id: \.self) { Text(Self.speed($0)).tag($0) }
            }
        } label: { label() }
        .accessibilityLabel("Speed, \(Self.speed(player.speed))")
    }

    private func sleepMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { player.setSleep(minutes: m) } }
            if !player.chapters.isEmpty { Button("End of the chapter") { player.sleepAtChapterEnd() } }
            if player.sleep != nil { Button("Turn off", role: .destructive) { player.setSleep(minutes: nil) } }
        } label: { label() }
        .accessibilityLabel("Sleep timer, \(sleepLabel)")
    }

    // MARK: Classic

    private func content(_ title: AudioTitle) -> some View {
        ScrollView {
            VStack(spacing: 22) {
                MangaCover(url: title.cover, title: title.title).aspectRatio(1, contentMode: .fit).frame(maxWidth: 300)
                VStack(spacing: 4) {
                    Text(title.episode?.title ?? title.title).font(.display(22, weight: .semibold)).foregroundStyle(Color.ink)
                    Text(title.episode == nil ? title.author ?? "" : title.title).foregroundStyle(Color.inkMuted)
                    if let chapter = player.chapter { Text(chapter.title).font(.footnote).foregroundStyle(Color.inkSubtle) }
                }
                .multilineTextAlignment(.center)
                if let error = player.error {
                    StatusLine(kind: .failure, text: error)
                    Button("Try again") { player.retry() }.buttonStyle(GlassPillStyle())
                }
                timeline
                controls
                options(title)
            }
            .padding(Spacing.page)
        }
        .toolbar {
            DoneToolbar()
            ToolbarItem(placement: .topBarTrailing) { Button("Stop") { Haptics.tap(); player.stop(); dismiss() } }
        }
        .sheet(isPresented: $showsChapters) { chapters }
    }

    private var timeline: some View {
        let shown = scrub ?? player.time
        return VStack(spacing: 4) {
            Slider(value: Binding(get: { shown }, set: { scrub = $0 }), in: 0...max(1, player.duration)) { editing in
                if !editing, let to = scrub { player.seek(to: to); scrub = nil }
            }
            .tint(Color.accent)
            .accessibilityLabel("Place in the book")
            .accessibilityValue(shown.clockString)
            HStack {
                Text(shown.clockString)
                Spacer()
                Text("-" + max(0, player.duration - shown).clockString)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.inkSubtle)
        }
        .disabled(player.duration <= 0)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            control("backward.end.fill", "Previous chapter", 20) { player.previousChapter() }.disabled(player.chapters.isEmpty)
            control("gobackward.15", "Back 15 seconds", 26) { player.skip(-15) }
            Button { Haptics.tap(); player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.ink)
                    if player.isLoading { ProgressView().tint(Color.canvas) } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 28, weight: .semibold)).foregroundStyle(Color.canvas)
                    }
                }
                .frame(width: 72, height: 72)
            }
            .buttonStyle(.pressScale)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            control("goforward.30", "Forward 30 seconds", 26) { player.skip(30) }
            control("forward.end.fill", "Next chapter", 20) { player.nextChapter() }.disabled(player.chapters.isEmpty)
        }
    }

    private func control(_ symbol: String, _ label: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(label)
    }

    private func options(_ title: AudioTitle) -> some View {
        HStack(spacing: 10) {
            speedMenu { option("gauge.with.dots.needle.50percent", Self.speed(player.speed)) }
            sleepMenu { option("moon.zzz", sleepLabel) }
            if !player.chapters.isEmpty {
                Button { showsChapters = true } label: { option("list.bullet", "Chapters") }
            }
            AirPlayButton().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
        }
    }

    private var sleepLabel: String {
        switch player.sleep {
        case nil: "Sleep"
        case .chapterEnd: "Chapter"
        case .at(let date): date.formatted(date: .omitted, time: .shortened)
        }
    }
    private static func speed(_ s: Float) -> String { Double(s).formatted(.number.precision(.fractionLength(0...2))) + "×" }

    private func option(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
            Text(text).font(.caption).lineLimit(1)
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, minHeight: 56)
        .harborCard()
    }

    private var chapters: some View {
        NavigationStack {
            ScrollViewReader { list in
                List(player.chapters) { c in
                    let isNow = c.id == player.chapter?.id
                    Button { Haptics.tap(); player.seek(to: c.start); showsChapters = false } label: {
                        HStack {
                            Text(c.title).foregroundStyle(isNow ? Color.accent : Studio.on ? Color.inkMuted : Color.ink).fontWeight(Studio.on && isNow ? .semibold : nil)
                            Spacer()
                            if Studio.on, isNow { Image(systemName: "waveform").font(.system(size: 13)).foregroundStyle(Color.ink).accessibilityHidden(true) }
                            Text(c.start.clockString).font(.footnote.monospacedDigit()).foregroundStyle(Color.inkSubtle)
                        }
                    }
                    .harborRows()
                    .accessibilityAddTraits(isNow ? .isSelected : [])
                }
                .harborList()
                .onAppear { if let id = player.chapter?.id { list.scrollTo(id, anchor: .center) } }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showsChapters = false } } }
        }
        .presentationBackground(Color.canvas)
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor(Color.ink)
        v.activeTintColor = UIColor(Color.accent)
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
