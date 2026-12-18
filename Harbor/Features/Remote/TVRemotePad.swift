import SwiftUI

/// The keys of a TV remote, for a TV that takes them from the phone.
struct TVRemotePad: View {
    @State private var wantsKeyboard = false
    @State private var pressingOK = false
    private var store: TVRemoteStore { .shared }

    var body: some View {
        VStack(spacing: 24) {
            if let typing = store.typing { TVTypingField(typing: typing, wantsKeyboard: $wantsKeyboard) }
            arrows
            HStack(spacing: Studio.on ? 0 : 14) {
                key("arrow.uturn.backward", "Back") { store.press("back") }
                key("house.fill", "Home") { store.openPage("home") }
                key("magnifyingglass", "Search") { wantsKeyboard = true; store.openPage("search") }
            }
            HStack(spacing: Studio.on ? 0 : 14) {
                key("speaker.minus.fill", "Quieter", repeats: true) { store.changeVolume(-1) }
                key("speaker.slash.fill", "Mute") { store.changeVolume(0) }
                key("speaker.plus.fill", "Louder", repeats: true) { store.changeVolume(1) }
            }
            pages
        }
    }

    private var arrows: some View {
        ZStack {
            Circle().fill(Color.surface)
            arrow("chevron.up", "Up", "up", .top)
            arrow("chevron.down", "Down", "down", .bottom)
            arrow("chevron.left", "Left", "left", .leading)
            arrow("chevron.right", "Right", "right", .trailing)
            ok
        }
        .frame(width: 268, height: 268)
        // The arrows stay where they are on the TV whatever way the phone reads.
        .environment(\.layoutDirection, .leftToRight)
    }

    @ViewBuilder
    private var ok: some View {
        let label = Text("OK")
            .font(.system(size: Studio.on ? 19 : 22, weight: Studio.on ? .semibold : .bold))
            .foregroundStyle(Color.canvasBase)
            .frame(width: Studio.on ? 100 : 104, height: Studio.on ? 100 : 104)
            .background(Color.ink, in: Circle())
            .contentShape(Circle())
        if TVRemoteCasting.shared.can("hold") {
            label
                .scaleEffect(pressingOK ? 0.95 : 1)
                .animation(.harbor(0.2), value: pressingOK)
                .onTapGesture(perform: select)
                .onLongPressGesture(minimumDuration: 0.45, perform: holdSelect) { pressingOK = $0 }
                .accessibilityElement()
                .accessibilityLabel("Select")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, select)
                .accessibilityAction(named: "Press and hold", holdSelect)
        } else {
            Button(action: select) { label }.buttonStyle(.pressScale).accessibilityLabel("Select")
        }
    }

    private func select() {
        Haptics.tap()
        // On a text field the phone's keyboard opens instead of the TV's.
        wantsKeyboard = true
        if store.typing == nil { store.press("select") }
    }

    /// What holding the middle of a Siri Remote does: opens the menu of the poster in focus.
    private func holdSelect() {
        Haptics.success()
        Task {
            TVRemoteCasting.shared.hold("select", down: true)
            try? await Task.sleep(for: .milliseconds(900))
            TVRemoteCasting.shared.hold("select", down: false)
        }
    }

    private func arrow(_ symbol: String, _ label: String, _ name: String, _ edge: Alignment) -> some View {
        let vertical = edge == .top || edge == .bottom
        return Button {
            Haptics.select()
            wantsKeyboard = false
            store.press(name)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: Studio.on ? 22 : 26, weight: Studio.on ? .medium : .semibold))
                .foregroundStyle(Color.ink)
                .frame(width: vertical ? 110 : 80, height: vertical ? 80 : 110)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge)
    }

    private func key(_ symbol: String, _ label: String, repeats: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            if Studio.on {
                VStack(spacing: 7) {
                    StudioIcon(symbol: symbol.replacingOccurrences(of: ".fill", with: ""), size: 60)
                    Text(label).font(.studio(Studio.microSize, .medium)).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color.surface, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(.pressScale)
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .accessibilityLabel(label)
    }

    private static let shortcuts: [(id: String, title: String, symbol: String)] = [
        ("movies", "Movies", "film"), ("shows", "Shows", "tv"), ("anime", "Anime", "sparkles"),
        ("live", "Live TV", "antenna.radiowaves.left.and.right"), ("sports", "Sports", "sportscourt"), ("library", "Library", "books.vertical"),
        ("manga", "Manga", "book"), ("settings", "Settings", "gearshape"),
    ]

    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Studio.on ? 8 : 10) {
                ForEach(Self.shortcuts.filter { store.state?.pages?.contains($0.id) ?? true }, id: \.id) { page in
                    Button { Haptics.tap(); store.openPage(page.id) } label: {
                        if Studio.on {
                            Text(page.title).font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.ink)
                                .padding(.horizontal, 15).frame(minHeight: 36).background(Color.elevated, in: Capsule())
                                .frame(minHeight: 44).contentShape(Rectangle())
                        } else {
                            Label(page.title, systemImage: page.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.ink)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(Color.surface, in: Capsule())
                        }
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityHint("Opens it on the TV")
                }
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -Spacing.page)
    }
}

/// The text field open on the TV, typed into from here.
private struct TVTypingField: View {
    let typing: TVRemoteState.Typing
    @Binding var wantsKeyboard: Bool
    @State private var draft = ""
    /// What the TV has, so a value that came from there isn't sent back to it.
    @State private var sent = ""
    @State private var sending: Task<Void, Never>?
    @FocusState private var focused: Bool
    private var store: TVRemoteStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(typing.label.isEmpty ? "Type on the TV" : typing.label)
                .font(Studio.on ? .studio(Studio.metaSize, .medium) : .footnote.weight(.semibold))
                .foregroundStyle(Color.inkMuted)
            HStack(spacing: 10) {
                Group {
                    if typing.secret { SecureField("Type or paste", text: $draft) } else { TextField("Type or paste", text: $draft) }
                }
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(finish)
                .foregroundStyle(Color.ink)
                .padding(.leading, 16)
                .padding(.trailing, draft.isEmpty ? 16 : 44)
                .frame(minHeight: 50)
                .overlay(alignment: .trailing) {
                    if !draft.isEmpty {
                        Button { draft = ""; focused = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkSubtle).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Clear text")
                    }
                }
                .background(Color.surface, in: RoundedRectangle(cornerRadius: Studio.on ? 25 : Radius.lg, style: .continuous))
                if Studio.on {
                    Button("Done", action: finish).buttonStyle(.studio(.secondary))
                } else {
                    Button("Done", action: finish).font(.subheadline.weight(.semibold))
                }
            }
        }
        .onAppear { take(typing); if wantsKeyboard { focused = true; wantsKeyboard = false } }
        .onChange(of: typing) { old, new in
            if old.label != new.label || old.secret != new.secret { sending?.cancel(); take(new) } else if !focused { take(new) }
        }
        .onChange(of: wantsKeyboard) { _, wanted in if wanted { focused = true; wantsKeyboard = false } }
        .onChange(of: draft) { _, text in
            sending?.cancel()
            guard text != sent else { return }
            sending = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                sent = text
                store.type(text)
            }
        }
        .onDisappear { sending?.cancel() }
    }

    private func take(_ typing: TVRemoteState.Typing) {
        sent = typing.value ?? ""
        draft = sent
    }

    private func finish() {
        sending?.cancel()
        if draft != sent { sent = draft; store.type(draft) }
        focused = false
        store.finishTyping()
    }
}

/// Titles started on this phone, one tap from carrying on with them on the TV.
struct TVContinueRow: View {
    private var store: TVRemoteStore { .shared }

    var body: some View {
        let entries = LibraryStore.shared.continueWatching.prefix(12)
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Continue on the TV").font(Studio.on ? .studio(Studio.sectionSize, .semibold) : .display(19)).foregroundStyle(Color.ink)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(entries)) { entry in
                            Button { store.resume(entry) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    RemoteImage(url: entry.poster.flatMap(URL.init(string:)), maxPoints: 160) { Color.elevated }
                                        .frame(width: 104, height: 154)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                                    Text(entry.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                }
                                .frame(width: 104, alignment: .leading)
                            }
                            .buttonStyle(.pressScale)
                            .accessibilityLabel("Play \(entry.name) on the TV")
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -Spacing.page)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
