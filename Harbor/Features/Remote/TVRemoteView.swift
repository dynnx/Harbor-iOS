import SwiftUI

/// The TV remote: finds and pairs a TV or a Mac, then controls what it plays.
struct TVRemoteView: View {
    private var store: TVRemoteStore { .shared }

    var body: some View {
        Group {
            if store.target == nil || store.isAdding { TVPairingView() } else { TVRemoteControls() }
        }
        .navigationTitle(store.isAdding ? "Add a Device" : store.target?.name ?? "TV")
        .toolbar { if store.target != nil { ToolbarItem(placement: .topBarTrailing) { TVSwitcher() } } }
        .linkShareQuestion()
        .navigationBarTitleDisplayMode(.inline)
        .background(Color.canvas)
        .onAppear { store.beginSearching() }
        .onDisappear {
            store.endSearching()
            store.isAdding = false
        }
    }
}

/// Which screen the remote controls, and ways to add or forget one.
private struct TVSwitcher: View {
    @State private var forgetting: TVRemoteTarget?
    private var store: TVRemoteStore { .shared }

    var body: some View {
        if store.isAdding {
            Button("Cancel") { store.cancelPairing(); store.isAdding = false }
        } else {
            Menu {
                Picker("Control", selection: Binding(get: { store.target?.id ?? "" }, set: { Haptics.select(); store.select($0) })) {
                    ForEach(store.targets) { Label($0.name, systemImage: $0.symbol).tag($0.id) }
                }
                Button { store.isAdding = true } label: { Label("Add a Device", systemImage: "plus") }
                if let target = store.target {
                    Button(role: .destructive) { forgetting = target } label: { Label("Forget \(target.name)", systemImage: "trash") }
                }
            } label: {
                Image(systemName: (store.target?.symbol ?? "appletv") + ".fill")
            }
            .accessibilityLabel("Change device")
            .forgetQuestion($forgetting)
        }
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
                        Image(systemName: TVRemoteTarget.symbol(tv.kind) + ".fill").foregroundStyle(Color.accent).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tv.name).foregroundStyle(Color.ink)
                            if store.targets.contains(where: { $0.id == tv.id }) { Text("Paired. Choose it to pair again.").font(.footnote).foregroundStyle(Color.inkMuted) }
                        }
                        Spacer()
                        if store.pairing == .contacting(tv.id) { ProgressView() }
                    }
                }
                .disabled(store.pairing != .idle)
            }
            if store.found.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for Harbor on your TV or Mac…").foregroundStyle(Color.inkMuted)
                }
            }
            if let problem = store.errorMessage ?? store.searchProblem { StatusLine(kind: .failure, text: problem) }
        } footer: {
            Text("Open Harbor on the TV or Mac and keep both on the same Wi-Fi. It shows a code to type here once.")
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
                .accessibilityLabel("Code shown on \(tv.name)")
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
    @State private var showsKeys = false
    private var store: TVRemoteStore { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if let opening = store.opening {
                    openingView(opening)
                } else if let player = store.player {
                    if store.hasKeys { modes }
                    openProblem
                    if store.hasKeys, showsKeys {
                        titles(player)
                        TVRemotePad()
                        if let error = store.errorMessage { StatusLine(kind: .failure, text: error) }
                    } else {
                        artwork(player)
                        titles(player)
                        if !player.live { seekBar(player) }
                        transport(player)
                        options(player)
                        TVTitleLink(player: player)
                        TVCastSwitch()
                        if let error = store.errorMessage ?? player.error { StatusLine(kind: .failure, text: error) }
                        Button { Haptics.tap(); store.send("stop") } label: {
                            Label("Stop on the TV", systemImage: "stop.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.danger)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.danger.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.pressScale)
                    }
                } else if store.hasKeys {
                    if let error = store.errorMessage { StatusLine(kind: .failure, text: error) }
                    openProblem
                    TVRemotePad()
                    TVCastSwitch()
                    TVContinueRow()
                } else {
                    idle
                }
            }
            .padding(Spacing.page)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    /// Why the last title sent to the TV didn't start, and a way to pick its source by hand.
    @ViewBuilder
    private var openProblem: some View {
        if let problem = store.state?.openError {
            VStack(spacing: 12) {
                StatusLine(kind: .failure, text: problem)
                if TVRemoteCasting.shared.canChooseSource {
                    Button("Choose a Source on the TV") { Haptics.tap(); showsKeys = true; TVRemoteCasting.shared.chooseSource() }
                        .buttonStyle(GlassPillStyle())
                }
            }
        }
    }

    private var modes: some View {
        Picker("Controls", selection: $showsKeys) {
            Text("Player").tag(false)
            Text("Remote").tag(true)
        }
        .pickerStyle(.segmented)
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
            if TVRemoteCasting.shared.can("cancel") {
                Button("Cancel") { Haptics.tap(); TVRemoteCasting.shared.cancelOpening() }.buttonStyle(GlassPillStyle())
            }
        }
        .padding(.top, 60)
    }

    private var idle: some View {
        VStack(spacing: 14) {
            Image(systemName: store.connected ? (store.target?.symbol ?? "appletv") + ".fill" : "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(store.connected ? Color.accent : Color.inkSubtle)
            Text(store.connected ? "Nothing is playing" : "Connecting…").font(.display(22)).foregroundStyle(Color.ink)
            Text(store.connected
                 ? "Open a movie or show here and tap \(store.target?.brand ?? "Apple TV") to play it on \(store.target?.name ?? "the TV")."
                 : "Open Harbor on \(store.target?.name ?? "the TV") and keep both on the same Wi-Fi.")
                .font(.subheadline)
                .foregroundStyle(Color.inkMuted)
                .multilineTextAlignment(.center)
            if let error = store.errorMessage ?? (store.connected ? store.state?.openError : nil) { StatusLine(kind: .failure, text: error) }
            if !store.connected {
                Button("Use a Different Device") { store.isAdding = true }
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
                    Image(systemName: store.target?.symbol ?? "appletv").font(.system(size: 40)).foregroundStyle(Color.inkSubtle)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            // The blurred copy is taller than what shows of it and would take the taps meant for the switch above.
            .allowsHitTesting(false)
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
                        Image(systemName: (store.target?.symbol ?? "appletv") + ".fill").foregroundStyle(Color.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(player.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                            Text(player.subtitle ?? store.target?.name ?? "TV").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(player.title) on \(store.target?.name ?? "the TV"). Open remote")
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
    /// Says why a manga chapter sent to the TV didn't open there.
    func tvMangaFailure() -> some View {
        alert("Not on the TV", isPresented: Binding(get: { TVMangaLink.shared.failure != nil }, set: { if !$0 { TVMangaLink.shared.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(TVMangaLink.shared.failure ?? "") }
    }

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

/// What manga the TV gets from this phone.
private struct TVMangaSettings: View {
    private let link = TVMangaLink.shared

    var body: some View {
        @Bindable var link = link
        Section {
            if link.tvName == nil {
                Text("Off while the adult filter is locked with a PIN.").foregroundStyle(Color.inkMuted)
            } else {
                Toggle("Same manga on both", isOn: $link.isOn).tint(Color.accent)
                let missing = link.missingExtensions
                if link.isOn, !missing.isEmpty {
                    Button { Task { await link.sendExtensions() } } label: {
                        HStack {
                            Text(missing.count == 1 ? "Add \(missing[0].manifest.name) to the TV" : "Add \(missing.count) Extensions to the TV")
                            Spacer()
                            if link.isSendingExtensions { ProgressView() }
                        }
                    }
                    .disabled(link.isSendingExtensions)
                }
                if let note = link.extensionsNote, !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.inkMuted) }
                if link.isOn, let problem = link.problem { StatusLine(kind: .failure, text: problem) }
            }
        } header: {
            Text("Manga")
        } footer: {
            Text("Favourites and the page you are on go both ways whenever Harbor is open on the phone and the TV."
                 + (link.syncedAt.map { " Last matched \($0.formatted(date: .omitted, time: .shortened))." } ?? ""))
        }
        .listRowBackground(Color.surface)
    }
}

struct TVRemoteSettingsView: View {
    private var store: TVRemoteStore { .shared }

    var body: some View {
        Form {
            Section {
                NavigationLink { TVRemoteView() } label: {
                    Label(store.target == nil ? "Pair a TV or Mac" : "Open Remote", systemImage: "av.remote.fill")
                }
            } footer: {
                Text("Controls Harbor on an Apple TV, Google TV or Mac on your Wi-Fi. Nothing leaves your home network.")
            }
            .listRowBackground(Color.surface)
            LinkedDevicesSection()
            if store.target != nil { TVMangaSettings() }
            Section {
                Label("Apple TV on the Lock Screen", systemImage: "lock.iphone")
            } footer: {
                Text("While Harbor plays on an Apple TV, your iPhone shows it on the Lock Screen and in Control Center by itself, with pause, skip and the progress bar. Harbor here doesn't need to be open. If it isn't there, tap the AirPlay button on the Control Center player, then Control Other Speakers & TVs, and pick the Apple TV.")
            }
            .listRowBackground(Color.surface)
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle("TV remote")
        .navigationBarTitleDisplayMode(.inline)
        .linkShareQuestion()
    }
}
