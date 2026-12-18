import SwiftUI

/// Watch Together inside the player: who did what, incoming messages as a bubble, reactions, and
/// a chat panel behind one button. Draws nothing (and takes no touches) outside a room.
///
///     TogetherChatOverlay(controlsVisible: vm.controlsVisible && !vm.isLocked)
struct TogetherChatOverlay: View {
    /// The chat button shows with the player's controls (and whenever something is unread).
    var controlsVisible = true
    @State private var store = TogetherStore.shared
    @State private var expanded = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sidePanel: Bool { verticalSizeClass == .compact }

    var body: some View {
        if store.isInRoom {
            ZStack {
                VStack(spacing: 8) {
                    TogetherPromptBanner()
                    statusPill
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)

                if expanded {
                    panel
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sidePanel ? .trailing : .bottom)
                        .transition(reduceMotion ? .opacity : .move(edge: sidePanel ? .trailing : .bottom).combined(with: .opacity))
                } else {
                    collapsed
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .padding(.trailing, 14)
                }
            }
            .animation(.harbor(0.3), value: expanded)
            .animation(.harbor(0.3), value: store.latestMessage?.id)
            .animation(.harbor(0.3), value: store.activity)
            .animation(.harbor(0.3), value: store.syncNotice)
            .animation(.harbor(0.25), value: store.reactions)
            .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        }
    }

    /// "Sam paused", "The host is buffering", "Starting together…".
    @ViewBuilder
    private var statusPill: some View {
        if let text = store.activity ?? store.syncNotice?.text {
            Text(text)
                .font(.system(size: 13.5, weight: Studio.on ? .medium : .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(.black.opacity(0.6), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(Studio.on ? 0 : 0.12), lineWidth: 1))
                .transition(.opacity)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var collapsed: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(store.reactions) { reaction in
                Text(reaction.emoji)
                    .font(.system(size: 30))
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity),
                                                                      removal: .move(edge: .top).combined(with: .opacity)))
                    .accessibilityLabel("\(reaction.name) reacted \(reaction.emoji)")
            }
            if store.chatInPlayer, let message = store.latestMessage {
                Button {
                    expanded = true
                } label: {
                    Text("\(Text(message.name).font(.system(size: 13.5, weight: Studio.on ? .semibold : .bold)).foregroundStyle(store.color(ofSender: message.from, name: message.name)))  \(Text(message.text).font(.system(size: 14.5)).foregroundStyle(.white))")
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: 260, alignment: .leading)
                        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .buttonStyle(.plain)
                .transition(.opacity)
                .accessibilityLabel("\(message.name) says \(message.text)")
                .accessibilityHint("Opens the chat")
            }
            if controlsVisible || store.unreadCount > 0 {
                Button {
                    expanded = true
                    Haptics.tap()
                } label: {
                    chatSymbol
                        .overlay(alignment: .topTrailing) {
                            if store.unreadCount > 0 {
                                Text(store.unreadCount > 9 ? "9+" : "\(store.unreadCount)")
                                    .font(.system(size: 11, weight: Studio.on ? .semibold : .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .background(Color.danger, in: Capsule())
                                    .offset(x: 4, y: -4)
                            }
                        }
                }
                .buttonStyle(.pressScale)
                .transition(.opacity)
                .accessibilityLabel(store.unreadCount > 0 ? "Room chat, \(store.unreadCount) unread" : "Room chat")
            }
        }
    }

    /// Classic is a glass disc; Studio is flat, which is also cheaper over the video.
    @ViewBuilder private var chatSymbol: some View {
        if Studio.on {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Studio.onArt, in: Circle())
        } else {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Room \(store.room ?? "")")
                        .font(.system(size: Studio.on ? 16 : 15, weight: .semibold, design: Studio.on ? .default : .monospaced))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    expanded = false
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: Studio.on ? 12 : 14, weight: Studio.on ? .semibold : .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Studio.on ? Color.elevated : Color.clear, in: Circle().inset(by: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close chat")
            }
            TogetherChatList(maxHeight: .infinity, onVideo: true)
                .frame(maxHeight: .infinity)
            HStack(spacing: 0) {
                ForEach(TogetherWire.reactions, id: \.self) { emoji in
                    Button {
                        store.react(emoji)
                        Haptics.tap()
                    } label: {
                        Text(emoji)
                            .font(.system(size: 21))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("React \(emoji)")
                }
            }
            TogetherChatInput(onVideo: true)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: sidePanel ? 320 : .infinity, maxHeight: sidePanel ? .infinity : 380)
        .modifier(TogetherPanelBack())
        .padding(10)
        .environment(\.colorScheme, .dark)
    }

    private var subtitle: String {
        switch store.connection {
        case .joined:
            let count = store.participants.count
            let people = count == 1 ? "Just you" : "\(count) people"
            return store.isHost ? "\(people) · you host" : (store.hostName.map { "\(people) · \($0) hosts" } ?? people)
        case .connecting: return "Reconnecting…"
        case .error, .disconnected: return "Offline"
        }
    }
}

/// Behind the chat panel: flat in Studio, glass in the classic look.
private struct TogetherPanelBack: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if Studio.on {
            content.background(Color.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            content
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        }
    }
}
