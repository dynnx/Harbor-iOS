import SwiftUI

/// The Apple TV remote: finds and pairs a TV, then controls what it plays.
struct TVRemoteView: View {
    private var store: TVRemoteStore { .shared }

    var body: some View {
        Group {
            if store.target == nil { TVPairingView() } else { TVRemoteControls() }
        }
        .navigationTitle(store.target?.name ?? "Apple TV")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color.canvas)
        .onAppear { store.beginSearching() }
        .onDisappear { store.endSearching() }
    }
}

// MARK: - Pairing

private struct TVPairingView: View {
    @State private var code = ""
    @FocusState private var typing: Bool
    private var store: TVRemoteStore { .shared }

    var body: some View {
        Form {
            switch store.pairing {
            case .code(let tv), .checking(let tv): codeSection(tv)
            default: listSection
            }
        }
        .formStyle(.grouped)
        .harborList()
    }

    private var listSection: some View {
        Section {
            ForEach(store.found) { tv in
                Button { store.pair(with: tv) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "appletv.fill").foregroundStyle(Color.accent).frame(width: 30)
                        Text(tv.name).foregroundStyle(Color.ink)
                        Spacer()
                        if store.pairing == .contacting(tv.id) { ProgressView() }
                    }
                }
                .disabled(store.pairing != .idle)
            }
            if store.found.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for Harbor on your Apple TV…").foregroundStyle(Color.inkMuted)
                }
            }
            if let problem = store.errorMessage ?? store.searchProblem { StatusLine(kind: .failure, text: problem) }
        } footer: {
            Text("Open Harbor on the Apple TV and keep both on the same Wi-Fi. The TV shows a code to type here once.")
        }
        .listRowBackground(Color.surface)
    }

    private func codeSection(_ tv: TVRemoteStore.Found) -> some View {
        Section {
            TextField("Code", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.system(size: 34, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .focused($typing)
                .onAppear { code = ""; typing = true }
                .onChange(of: code) { _, value in
                    let digits = String(value.filter(\.isNumber).prefix(4))
                    if digits != value { code = digits }
                    if digits.count == 4 { store.submit(code: digits) }
                }
                .onChange(of: store.errorMessage) { _, message in if message != nil { code = ""; typing = true } }
                .accessibilityLabel("Code shown on the TV")
            if case .checking = store.pairing {
                HStack(spacing: 12) { ProgressView(); Text("Pairing…").foregroundStyle(Color.inkMuted) }
            }
            if let error = store.errorMessage { StatusLine(kind: .failure, text: error) }
            Button("Cancel", role: .cancel) { store.cancelPairing() }
        } header: {
            Text("Type the code on \(tv.name)")
        }
        .listRowBackground(Color.surface)
    }
}

// MARK: - Remote

private struct TVRemoteControls: View {
    @State private var scrub: Double?
    private var store: TVRemoteStore { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if let opening = store.opening {
                    openingView(opening)
                } else if let player = store.player {
                    artwork(player)
                    titles(player)
                    if !player.live { seekBar(player) }
                    transport(player)
                    options(player)
                    if let error = store.errorMessage ?? player.error { StatusLine(kind: .failure, text: error) }
                    Button { Haptics.tap(); store.send("stop") } label: {
                        Label("Stop on the TV", systemImage: "stop.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.danger)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.danger.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.pressScale)
                } else {
                    idle
                }
            }
            .padding(Spacing.page)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    private func openingView(_ opening: TVRemoteState.Opening) -> some View {
        VStack(spacing: 16) {
            RemoteImage(url: opening.poster.flatMap(URL.init(string:)), maxPoints: 220) { Color.elevated }
                .frame(width: 140, height: 206)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .accessibilityHidden(true)
            Text(opening.title ?? "Opening").font(.display(22)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                ProgressView()
                Text("Finding a source on the TV…").font(.subheadline).foregroundStyle(Color.inkMuted)
            }
        }
        .padding(.top, 60)
    }

    private var idle: some View {
        VStack(spacing: 14) {
            Image(systemName: store.connected ? "appletv.fill" : "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(store.connected ? Color.accent : Color.inkSubtle)
            Text(store.connected ? "Nothing is playing" : "Connecting…").font(.display(22)).foregroundStyle(Color.ink)
            Text(store.connected
                 ? "Open a movie or show here and tap Apple TV to play it on \(store.target?.name ?? "the TV")."
                 : "Open Harbor on \(store.target?.name ?? "the Apple TV") and keep both on the same Wi-Fi.")
                .font(.subheadline)
                .foregroundStyle(Color.inkMuted)
                .multilineTextAlignment(.center)
            if let error = store.errorMessage ?? (store.connected ? store.state?.openError : nil) { StatusLine(kind: .failure, text: error) }
            if !store.connected {
                Button("Use a Different Apple TV") { store.forget() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 6)
            }
        }
        .padding(.top, 80)
        .padding(.horizontal, 24)
    }

    private func artwork(_ player: TVRemotePlayer) -> some View {
        Color.elevated
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                // Posters are tall and backdrops wide: show all of it, over a blurred copy that fills the rest.
                RemoteImage(url: player.artworkURL, maxPoints: 120) { Color.elevated }
                    .blur(radius: 30, opaque: true)
                    .overlay(Color.black.opacity(0.35))
            }
            .overlay {
                RemoteImage(url: player.artworkURL, contentMode: .fit, maxPoints: 560) {
                    Image(systemName: "appletv").font(.system(size: 40)).foregroundStyle(Color.inkSubtle)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .accessibilityHidden(true)
    }

    private func titles(_ player: TVRemotePlayer) -> some View {
        VStack(spacing: 5) {
            Text(player.title).font(.display(24)).foregroundStyle(Color.ink).lineLimit(2)
            if let subtitle = player.subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(2)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func seekBar(_ player: TVRemotePlayer) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let shown = min(scrub ?? store.state?.position(at: context.date) ?? 0, player.duration)
            VStack(spacing: 4) {
                Slider(value: Binding(get: { shown }, set: { scrub = $0 }), in: 0...player.duration) { editing in
                    guard !editing, let target = scrub else { return }
                    Haptics.select()
                    store.send("seek", value: target)
                    scrub = nil
                }
                .tint(Color.accent)
                .accessibilityLabel("Position")
                .accessibilityValue("\(CastClock.display(shown)) of \(CastClock.display(player.duration))")
                HStack {
                    Text(CastClock.display(shown))
                    Spacer()
                    Text(CastClock.display(player.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.inkMuted)
            }
        }
    }

    private func transport(_ player: TVRemotePlayer) -> some View {
        HStack(spacing: 22) {
            if !player.live { button("gobackward.10", "Back 10 seconds") { store.send("skip", value: -10) } }
            Button { Haptics.tap(); store.send("toggle") } label: {
                ZStack {
                    Circle().fill(Color.ink)
                    if player.buffering == true {
                        ProgressView().tint(Color.canvasBase)
                    } else {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Color.canvasBase)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 74, height: 74)
            }
            .buttonStyle(.pressScale)
            .accessibilityLabel(player.paused ? "Play" : "Pause")
            if !player.live { button("goforward.10", "Forward 10 seconds") { store.send("skip", value: 10) } }
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(Color.ink)
                .frame(width: 60, height: 60)
                .contentShape(Circle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func options(_ player: TVRemotePlayer) -> some View {
        if player.skipLabel != nil || player.hasNext == true {
            HStack(spacing: 10) {
                if let skip = player.skipLabel { pill(skip, "forward.fill") { store.send("skipSegment") } }
                if player.hasNext == true { pill("Next episode", "forward.end.fill") { store.send("next") } }
            }
        }
        VStack(spacing: 0) {
            if let audio = player.audio, audio.count > 1 {
                trackMenu("Audio", "speaker.wave.2.fill", tracks: audio, allowsOff: false) { store.send("audio", id: $0) }
            }
            if let subtitles = player.subtitles, !subtitles.isEmpty {
                trackMenu("Subtitles", "captions.bubble.fill", tracks: subtitles, allowsOff: true) { store.send("subtitle", id: $0) }
            }
            if !player.live {
                Menu {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { speed in
                        Button { store.send("rate", value: speed) } label: {
                            if speed == player.rate { Label(Self.speed(speed), systemImage: "checkmark") } else { Text(Self.speed(speed)) }
                        }
                    }
                } label: { row("Speed", "gauge.with.dots.needle.67percent", Self.speed(player.rate ?? 1)) }
            }
            if let subling = player.subling, subling.available {
                Toggle(isOn: Binding(get: { subling.enabled }, set: { store.send("subling", value: $0 ? 1 : 0) })) {
                    Label("Subling", systemImage: "character.bubble.fill").foregroundStyle(Color.ink)
                }
                .tint(Color.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
            }
        }
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    private static func speed(_ value: Double) -> String { "\(value.formatted())×" }

    private func pill(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Color.elevated, in: Capsule())
        }
        .buttonStyle(.pressScale)
    }

    private func trackMenu(_ title: String, _ symbol: String, tracks: [TVRemoteTrack], allowsOff: Bool,
                           choose: @escaping (String?) -> Void) -> some View {
        let current = tracks.first(where: \.selected)
        return Menu {
            if allowsOff {
                Button { choose(nil) } label: {
                    if current == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                }
            }
            ForEach(tracks) { track in
                Button { choose(track.id) } label: {
                    if track.selected { Label(track.label, systemImage: "checkmark") } else { Text(track.label) }
                }
            }
        } label: { row(title, symbol, current?.label ?? "Off") }
    }

    private func row(_ title: String, _ symbol: String, _ value: String) -> some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(Color.ink)
            Spacer()
            Text(value).foregroundStyle(Color.inkMuted).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.inkSubtle)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

// MARK: - Entry points

/// What the TV is playing, above the tab bar. Tap for the full remote.
struct TVRemoteBar: View {
    var open: () -> Void
    private var store: TVRemoteStore { .shared }

    var body: some View {
        if let player = store.player {
            HStack(spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        Image(systemName: "appletv.fill").foregroundStyle(Color.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(player.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                            Text(player.subtitle ?? store.target?.name ?? "Apple TV").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(player.title) on \(store.target?.name ?? "Apple TV"). Open remote")
                Button { Haptics.tap(); store.send("toggle") } label: {
                    Image(systemName: player.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.paused ? "Play" : "Pause")
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
        }
    }
}

extension View {
    /// Adds the TV bar above the tab bar while the TV plays something (iOS 26.1 and later).
    @ViewBuilder
    func tvRemoteBar(open: @escaping () -> Void) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: TVRemoteStore.shared.player != nil) { TVRemoteBar(open: open) }
        } else {
            self
        }
    }
}

struct TVRemoteSettingsView: View {
    private var store: TVRemoteStore { .shared }

    var body: some View {
        Form {
            Section {
                if let target = store.target {
                    LabeledContent(target.name, value: store.connected ? "Connected" : "Not reachable")
                    Button("Forget This Apple TV", role: .destructive) { store.forget() }
                }
                NavigationLink { TVRemoteView() } label: {
                    Label(store.target == nil ? "Pair an Apple TV" : "Open Remote", systemImage: "appletvremote.gen4.fill")
                }
            } footer: {
                Text("Controls Harbor on an Apple TV on your Wi-Fi. Nothing leaves your home network.")
            }
            .listRowBackground(Color.surface)
            if #available(iOS 27.0, *) {
                Section {
                    Toggle("Show on the Lock Screen", isOn: Binding(get: { store.showsOnLockScreen }, set: { store.showsOnLockScreen = $0 }))
                        .tint(Color.accent)
                } footer: {
                    Text("Shows what the Apple TV plays on the Lock Screen and in the Dynamic Island. Open Harbor here once after starting something on the TV and it appears.")
                }
                .listRowBackground(Color.surface)
            }
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle("Apple TV remote")
        .navigationBarTitleDisplayMode(.inline)
    }
}
