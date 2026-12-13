import SwiftUI

// Casting UI: the button that goes in the player, the device picker it opens, the remote shown while a cast is
// running, and the Settings section with the opt-in.

/// Opens the device picker, or the remote when a cast is already running.
///
///     CastButton(url: vm.currentURL, headers: vm.currentHeaders, title: vm.title, poster: artwork, position: vm.position,
///                onCastStart: { vm.pause() })
struct CastButton: View {
    let url: URL
    var headers: [String: String] = [:]
    let title: String
    var poster: URL? = nil
    /// Seconds into the stream right now; the TV starts from here.
    var position: Double = 0
    var isLive = false
    var size: CGFloat = 44
    var iconSize: CGFloat = 17
    /// The receiver accepted the stream. Pause local playback here.
    var onCastStart: () -> Void = {}
    /// The cast ended (stopped here, stopped on the TV, finished or failed), with the TV's last position in seconds.
    var onCastEnd: ((Double) -> Void)? = nil

    @State private var showing = false
    private var store: CastStore { CastStore.shared }

    var body: some View {
        Button {
            Haptics.tap()
            showing = true
        } label: {
            Image(systemName: store.isCasting ? "tv.badge.wifi.fill" : "tv.badge.wifi")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(store.isCasting ? Color.accent : Color.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.isCasting ? "Casting to \(store.activeDevice?.name ?? "a device")" : "Cast to a TV")
        .accessibilityAddTraits(store.isCasting ? .isSelected : [])
        .sheet(isPresented: $showing) {
            CastPickerSheet(media: CastMedia(url: url, headers: headers, title: title, poster: poster,
                                             position: position, isLive: isLive),
                            onCastStart: onCastStart, onCastEnd: onCastEnd)
        }
    }
}

/// Device list. Switches to `CastRemoteView` once a cast is running.
struct CastPickerSheet: View {
    let media: CastMedia
    var onCastStart: () -> Void = {}
    var onCastEnd: ((Double) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    private var store: CastStore { CastStore.shared }
    private var ability: CastAbility { CastAbility.check(url: media.url, headers: media.headers) }

    var body: some View {
        NavigationStack {
            Group {
                if store.isCasting {
                    CastRemoteView()
                } else {
                    picker
                }
            }
            .harborBackground()
            .navigationTitle(store.isCasting ? "Casting" : "Cast to a device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !store.isCasting, store.discoveryEnabled, ability.isCastable {
                        if store.isScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel("Search again")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color.accent)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .onAppear {
            store.errorMessage = nil
            store.beginDiscovery()
        }
        .onDisappear { store.endDiscovery() }
    }

    @ViewBuilder private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if case .notCastable(let reason) = ability {
                    notice(symbol: "tv.slash", title: "This stream can't be cast", text: reason)
                } else if !store.discoveryEnabled {
                    optIn
                } else {
                    if let explanation = ability.headerExplanation {
                        StatusLine(kind: .info, text: explanation)
                    }
                    if let problem = store.discoveryProblem {
                        StatusLine(kind: .failure, text: problem)
                    }
                    if let error = store.errorMessage {
                        StatusLine(kind: .failure, text: error)
                    }
                    if store.devices.isEmpty {
                        notice(symbol: "tv.badge.wifi", title: store.isScanning ? "Looking for devices" : "No devices found",
                               text: "Chromecast, Roku and DLNA TVs on the same Wi-Fi show up here. Make sure the TV is on, and that Local Network is allowed for Harbor in the Settings app.")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.devices.enumerated()), id: \.element.id) { index, device in
                                if index > 0 { Divider().overlay(Color.edgeSoft).padding(.leading, 58) }
                                row(device)
                            }
                        }
                        .harborCard()
                        Text("The TV fetches the stream by itself, so it plays only what it can decode. Subtitles and the audio track chosen here are not sent.")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                    }
                }
            }
            .padding(Spacing.page)
        }
    }

    private func row(_ device: CastDevice) -> some View {
        let connecting = store.connectingID == device.id
        let busy = store.connectingID != nil
        return Button {
            Haptics.select()
            Task {
                if await store.cast(media, to: device, onEnded: onCastEnd) { onCastStart() }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: device.audioOnly ? "hifispeaker" : device.kind.symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.accent)
                    .frame(width: 34, height: 34)
                    .background(Color.accentSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    Text(subtitle(device, connecting: connecting))
                        .font(.footnote)
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if connecting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.inkSubtle)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy && !connecting ? 0.5 : 1)
    }

    private func subtitle(_ device: CastDevice, connecting: Bool) -> String {
        if connecting { return "Connecting…" }
        var parts = [device.kind.label]
        if let model = device.model, !model.isEmpty, model.caseInsensitiveCompare(device.name) != .orderedSame { parts.append(model) }
        if device.audioOnly { parts.append("Speaker, sound only") }
        return parts.joined(separator: " · ")
    }

    private var optIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            notice(symbol: "tv.badge.wifi", title: "Cast to a TV",
                   text: "Harbor can look for Chromecast, Roku and DLNA devices on your Wi-Fi and play this stream on one. iOS will ask for permission to find devices on your local network.")
            Button {
                Haptics.tap()
                store.discoveryEnabled = true
            } label: {
                Text("Look for devices").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryPillStyle(tint: .accent, foreground: .onAccent))
        }
    }

    private func notice(symbol: String, title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.inkMuted)
                .accessibilityHidden(true)
            Text(title).font(.display(20)).foregroundStyle(Color.ink)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .harborCard()
    }
}

private extension CastAbility {
    var isCastable: Bool {
        if case .notCastable = self { return false }
        return true
    }
}

/// Remote for the running cast: title, play/pause, seek bar, stop.
struct CastRemoteView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    private var store: CastStore { CastStore.shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                header
                if let error = store.errorMessage {
                    StatusLine(kind: .failure, text: error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if store.canSeek { seekBar }
                transport
                Button(role: .destructive) {
                    Haptics.tap()
                    Task {
                        await store.stop()
                        dismiss()
                    }
                } label: {
                    Label("Stop casting", systemImage: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.danger)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.danger.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.pressScale)
            }
            .padding(Spacing.page)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            RemoteImage(url: store.media?.poster, maxPoints: 120) {
                ZStack {
                    Color.elevated
                    Image(systemName: "tv").font(.system(size: 22)).foregroundStyle(Color.inkSubtle)
                }
            }
            .frame(width: 64, height: 92)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(store.media?.title ?? "")
                    .font(.display(20))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                if let device = store.activeDevice {
                    Label("\(device.name) · \(device.kind.label)", systemImage: device.kind.symbol)
                        .font(.footnote)
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(1)
                }
                Text(stateText)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.accent)
            }
            Spacer(minLength: 0)
        }
    }

    private var stateText: String {
        switch store.playerState {
        case .playing: "Playing on the TV"
        case .paused: "Paused"
        case .buffering: "Starting…"
        case .idle: "Stopped"
        }
    }

    private var seekBar: some View {
        let length = max(store.duration, 1)
        let shown = min(scrub ?? store.position, length)
        return VStack(spacing: 4) {
            Slider(value: Binding(get: { shown }, set: { scrub = $0 }), in: 0...length) { editing in
                if !editing, let target = scrub {
                    Haptics.select()
                    store.seek(to: target)
                    scrub = nil
                }
            }
            .tint(Color.accent)
            .accessibilityLabel("Position")
            .accessibilityValue("\(CastClock.display(shown)) of \(CastClock.display(length))")
            HStack {
                Text(CastClock.display(shown))
                Spacer()
                Text(CastClock.display(length))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Color.inkMuted)
        }
    }

    private var transport: some View {
        HStack(spacing: 28) {
            if store.canSeek {
                remoteButton("gobackward.10", label: "Back 10 seconds", size: 24) { store.skip(by: -10) }
            }
            Button {
                Haptics.tap()
                store.togglePlayPause()
            } label: {
                ZStack {
                    Circle().fill(Color.ink)
                    if store.playerState == .buffering {
                        ProgressView().tint(Color.canvasBase)
                    } else {
                        Image(systemName: store.playerState == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color.canvasBase)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 68, height: 68)
            }
            .buttonStyle(.pressScale)
            .accessibilityLabel(store.playerState == .playing ? "Pause" : "Play")
            if store.canSeek {
                remoteButton("goforward.10", label: "Forward 10 seconds", size: 24) { store.skip(by: 10) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func remoteButton(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(Color.ink)
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(label)
    }
}

/// Settings section with the opt-in. Put it in the Settings `List`.
struct CastSettingsSection: View {
    private var store: CastStore { CastStore.shared }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { store.discoveryEnabled }, set: { store.discoveryEnabled = $0 })) {
                Label("Find devices to cast to", systemImage: "tv.badge.wifi")
            }
            .tint(Color.accent)
            if store.isCasting, let device = store.activeDevice {
                HStack {
                    Text("Casting to \(device.name)").foregroundStyle(Color.ink)
                    Spacer()
                    Button("Stop", role: .destructive) { Task { await store.stop() } }
                }
            }
        } header: {
            Text("Casting")
        } footer: {
            Text("Looks for Chromecast, Roku and DLNA devices on your Wi-Fi when you open the cast menu in the player. iOS asks for local network access the first time. Only direct and debrid streams can be cast; the TV plays them by itself.")
        }
        .listRowBackground(Color.surface)
    }
}
