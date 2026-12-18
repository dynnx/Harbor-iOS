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
    /// Set when another Harbor can look this title up: it shows the Harbors on the network in the same list.
    var harborJob: HarborCast.Job? = nil
    /// Set by the player: AirPlay video goes through the system player.
    var airPlay: CastAirPlay? = nil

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
        .accessibilityLabel(store.isCasting ? "Casting to \(store.activeDevice?.name ?? "a device")" : "Cast to another screen")
        .accessibilityAddTraits(store.isCasting ? .isSelected : [])
        .sheet(isPresented: $showing) {
            CastPickerSheet(media: CastMedia(url: url, headers: headers, title: title, poster: poster,
                                             position: position, isLive: isLive),
                            onCastStart: onCastStart, onCastEnd: onCastEnd, harborJob: harborJob, airPlay: airPlay)
        }
    }
}

/// Device list. Switches to `CastRemoteView` once a cast is running.
/// AirPlay from the cast list. Harbor's own player can't hand video to AirPlay, so it opens the system player.
struct CastAirPlay {
    /// Why AirPlay video can't take this stream; nil when it can.
    var problem: String?
    var open: () -> Void
}

struct CastPickerSheet: View {
    let media: CastMedia
    var onCastStart: () -> Void = {}
    var onCastEnd: ((Double) -> Void)? = nil
    var harborJob: HarborCast.Job? = nil
    var airPlay: CastAirPlay? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var harbors = HarborCast.shared
    @State private var code = ""
    @FocusState private var typingCode: Bool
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
            .navigationTitle(store.isCasting ? "Casting" : "Cast to another screen")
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
            if harborJob != nil { harbors.begin() }
        }
        .onDisappear {
            store.endDiscovery()
            if harborJob != nil { harbors.end() }
        }
    }

    @ViewBuilder private var picker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.on ? 30 : 22) {
                if let harborJob {
                    switch harbors.stage {
                    case .code(let peer), .checking(let peer): harborCode(peer)
                    default: harborSection(harborJob)
                    }
                }
                if let airPlay, !harbors.stage.wantsCode { airPlaySection(airPlay) }
                if !harbors.stage.wantsCode { tvSection }
            }
            .padding(Spacing.page)
        }
    }

    @ViewBuilder private var tvSection: some View {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("TVs and speakers", detail: "Chromecast and Google TV, Roku, and smart TVs from Samsung, LG, Sony and others (DLNA)")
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
                               text: "Chromecast, Google TV, Roku and DLNA TVs on the same Wi-Fi show up here. Make sure the TV is on, and that Local Network is allowed for Harbor in the Settings app.")
                        if Studio.on, !store.isScanning {
                            Button("Search again") {
                                Haptics.tap()
                                store.refresh()
                            }
                            .buttonStyle(.studio(.primary, size: .large, fill: true))
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.devices.enumerated()), id: \.element.id) { index, device in
                                if index > 0, !Studio.on { Divider().overlay(Color.edgeSoft).padding(.leading, 58) }
                                row(device)
                            }
                        }
                        .castList()
                        Text("The TV fetches the stream by itself, so it plays only what it can decode. Subtitles and the audio track chosen here are not sent.")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSubtle)
                    }
                }
            }
    }

    // MARK: Other Harbors

    @ViewBuilder private func harborSection(_ job: HarborCast.Job) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Harbor apps", detail: "Goes on in Harbor on an Apple TV, Google TV, computer or iPhone, with its own subtitles and best source")
            if let problem = harbors.problem { StatusLine(kind: .failure, text: problem) }
            if harbors.peers.isEmpty {
                HStack(spacing: 10) {
                    if harbors.looking { ProgressView().controlSize(.small) }
                    Text(harbors.looking ? "Looking for other Harbors…" : "No other Harbor is open on this Wi-Fi. Open Harbor on the TV or computer. On a computer, also let other devices find it in Settings, Remotes.")
                        .font(.footnote).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(harbors.peers.enumerated()), id: \.element.id) { index, peer in
                        if index > 0, !Studio.on { Divider().overlay(Color.edgeSoft).padding(.leading, 58) }
                        harborRow(peer, job)
                    }
                }
                .castList()
            }
        }
    }

    private func harborRow(_ peer: HarborPeer, _ job: HarborCast.Job) -> some View {
        let busy = harbors.stage.peer == peer
        return listRow(symbol: peer.symbol, title: peer.name,
                       detail: busy ? "Sending…" : (harbors.isPaired(peer) ? "Harbor · \(peer.brand)" : "Harbor · \(peer.brand) · asks for a code the first time"),
                       busy: busy) {
            Haptics.select()
            harbors.pick(peer, finishing(job))
        }
        .disabled(harbors.stage.isBusy || store.connectingID != nil)
    }

    /// The same job, but the sheet goes away once the other Harbor took it.
    private func finishing(_ job: HarborCast.Job) -> HarborCast.Job {
        var job = job
        let sent = job.sent
        job.sent = { peer in
            dismiss()
            sent(peer)
        }
        return job
    }

    @ViewBuilder private func harborCode(_ peer: HarborPeer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Type the code shown on \(peer.name)", detail: "Only the first time. After that, \(peer.name) knows this \(CastHere.name).")
            TextField("0000", text: $code)
                .font(Studio.on ? .studio(32, .semibold) : .system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().multilineTextAlignment(.center)
                .foregroundStyle(Color.ink)
                .keyboardType(.numberPad).textContentType(.oneTimeCode)
                .focused($typingCode)
                .padding(.vertical, 12)
                .castCard()
                .accessibilityLabel("Code")
                .onChange(of: code) { _, now in
                    let digits = String(now.filter(\.isASCII).filter(\.isNumber).prefix(4))
                    if digits != now { code = digits } else if digits.count == 4 { harbors.submit(code: digits) }
                }
                .onChange(of: harbors.problem) { if harbors.problem != nil { code = "" } }
                .onAppear { code = ""; typingCode = true }
            if harbors.stage.isBusy { ProgressView().frame(maxWidth: .infinity) }
            if let problem = harbors.problem { StatusLine(kind: .failure, text: problem) }
            if Studio.on {
                Button("Back") { harbors.back() }.buttonStyle(.studio(.secondary, size: .large, fill: true))
            } else {
                Button("Back") { harbors.back() }
                    .buttonStyle(PrimaryPillStyle(tint: .surface, foreground: .ink))
            }
        }
    }

    // MARK: AirPlay

    @ViewBuilder private func airPlaySection(_ airPlay: CastAirPlay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("AirPlay", detail: "Apple TV, AirPlay TVs from Samsung, LG, Sony and others, and Macs")
            VStack(spacing: 0) {
                listRow(symbol: "airplay.video", title: "AirPlay video",
                        detail: airPlay.problem == nil ? "Opens the system player and its AirPlay list" : "Not for this stream",
                        busy: false) {
                    Haptics.select()
                    dismiss()
                    // The sheet has to be gone before another screen can be shown over the player.
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        airPlay.open()
                    }
                }
                .disabled(airPlay.problem != nil || store.connectingID != nil)
                .opacity(airPlay.problem == nil ? 1 : 0.5)
                if !Studio.on { Divider().overlay(Color.edgeSoft).padding(.leading, 58) }
                HStack(spacing: 12) {
                    Image(systemName: "hifispeaker.2")
                        .modifier(CastTile())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AirPlay sound only").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink)
                        Text("HomePod, AirPlay speakers; the picture stays here").font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    AirPlayRouteButton().frame(width: 44, height: 44)
                }
                .padding(.horizontal, Studio.on ? 0 : 12)
                .frame(minHeight: 58)
            }
            .castList()
            if let problem = airPlay.problem {
                Text(problem).font(.footnote).foregroundStyle(Color.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Pieces

    private func sectionTitle(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Studio.on ? .studio(17, .semibold) : .display(19)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text(detail).font(.footnote).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func listRow(symbol: String, title: String, detail: String, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .modifier(CastTile())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                    Text(detail).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(2)
                }
                Spacer(minLength: 8)
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.inkSubtle)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Studio.on ? 0 : 12)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(CastRowStyle())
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
                    .modifier(CastTile())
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
            .padding(.horizontal, Studio.on ? 0 : 12)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(CastRowStyle())
        .disabled(busy || harbors.stage.isBusy)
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
            notice(symbol: "tv.badge.wifi", title: "Find TVs and speakers",
                   text: "Harbor can look for Chromecast and Google TV, Roku and DLNA smart TVs on your Wi-Fi and play this stream on one. iOS will ask for permission to find devices on your local network.")
            if Studio.on {
                Button("Look for devices") {
                    Haptics.tap()
                    store.discoveryEnabled = true
                }
                .buttonStyle(.studio(.primary, size: .large, fill: true))
            } else {
                Button {
                    Haptics.tap()
                    store.discoveryEnabled = true
                } label: {
                    Text("Look for devices").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryPillStyle(tint: .accent, foreground: .onAccent))
            }
        }
    }

    private func notice(symbol: String, title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: Studio.on ? 20 : 26, weight: Studio.on ? .regular : .medium))
                .foregroundStyle(Color.inkMuted)
                .accessibilityHidden(true)
            Text(title).font(Studio.on ? .studio(Studio.bodySize, .semibold) : .display(20)).foregroundStyle(Color.ink)
            Text(text)
                .font(Studio.on ? .studio(Studio.metaSize) : .subheadline)
                .foregroundStyle(Color.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .castCard()
    }
}

/// The symbol before a device: a coloured tile in the classic look, a plain grey one in Studio.
private struct CastTile: ViewModifier {
    func body(content: Content) -> some View {
        if Studio.on {
            content
                .font(.system(size: 17, weight: .regular)).foregroundStyle(Color.ink)
                .frame(width: 40, height: 40)
                .background(Color.elevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            content
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color.accent)
                .frame(width: 34, height: 34)
                .background(Color.accentSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }
}

/// Rows dim while pressed in Studio; the classic ones act like the plain style.
private struct CastRowStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if Studio.on { Button(configuration).buttonStyle(StudioDimStyle()) } else { Button(configuration).buttonStyle(.plain) }
    }
}

private extension View {
    /// Studio's lists sit on the page itself.
    @ViewBuilder func castList() -> some View { if Studio.on { self } else { harborCard() } }
    @ViewBuilder func castCard() -> some View { if Studio.on { studioGroup() } else { harborCard() } }
}

private extension HarborCast.Stage {
    /// The code entry takes the whole sheet.
    var wantsCode: Bool {
        switch self {
        case .code, .checking: true
        default: false
        }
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
                if Studio.on { studioStop } else { classicStop }
            }
            .padding(Spacing.page)
        }
    }

    private var studioStop: some View {
        Button("Stop casting", role: .destructive) {
            Haptics.tap()
            Task {
                await store.stop()
                dismiss()
            }
        }
        .buttonStyle(.studio(.danger, size: .large, fill: true))
    }

    private var classicStop: some View {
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
                    .font(Studio.on ? .studio(Studio.sectionSize, .semibold) : .display(20))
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
                    .foregroundStyle(Studio.on ? Color.inkSubtle : Color.accent)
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
            .tint(Studio.on ? Color.ink : Color.accent)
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
            if Studio.on {
                StudioIcon(symbol: symbol, size: 52)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .frame(width: 52, height: 52)
                    .contentShape(Circle())
            }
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
            SettingsHeader("Casting")
        } footer: {
            Text("Looks for Chromecast and Google TV, Roku and DLNA smart TVs on your Wi-Fi when you open the cast menu in the player. The same menu lists other Harbors and AirPlay. iOS asks for local network access the first time. Only direct and debrid streams can be cast; the TV plays them by itself.")
        }
        .harborRows()
    }
}
