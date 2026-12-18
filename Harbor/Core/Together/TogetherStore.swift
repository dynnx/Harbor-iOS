import Foundation
import Observation
import SwiftUI
import UIKit

/// One chat line. System lines ("Sam left") have an empty `from`.
struct TogetherChatMessage: Identifiable, Equatable {
    let id = UUID()
    var from: String
    var name: String
    var text: String
    var at: Date
    var isSystem = false
}

struct TogetherIncomingInvite: Identifiable, Equatable {
    let id = UUID()
    var from: String
    var name: String
    var invite: TogetherPlayInvite
}

struct TogetherIncomingSummon: Identifiable, Equatable {
    let id = UUID()
    var from: String
    var name: String
    var target: TogetherSummonTarget
}

struct TogetherReaction: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var emoji: String
}

/// Where accepting an invite or a summon takes the app. Applied by `togetherHost()` on the root view.
enum TogetherDestination: Equatable {
    case detail(MetaItem)
    /// Opens the title and starts picking a source for it (`videoId` nil for a movie).
    case play(ResumeRoute)
    case tab(AppTab)
    case addons
}

/// What the shared timeline is doing to this player right now, for a line in the player overlay.
enum TogetherSyncNotice: Equatable {
    case waitingForHost
    case hostBuffering
    case countdown(Date)
    case hostAway
    case differentTitle(String?)

    var text: String {
        switch self {
        case .waitingForHost: "Waiting for the host to start"
        case .hostBuffering: "The host is buffering"
        case .countdown: "Starting together…"
        case .hostAway: "The host lost connection"
        case .differentTitle(let title): title.map { "The room is watching \($0)" } ?? "The room is watching something else"
        }
    }
}

/// Watch Together: a room on the user's own relay where everyone's player follows the host's
/// timeline, with chat, invites and summons. Speaks the desktop app's protocol, so a phone can
/// join a room hosted from desktop Harbor and the other way round.
@MainActor
@Observable
final class TogetherStore {
    static let shared = TogetherStore()

    /// Profile colours offered on the phone. The relay only accepts `#rrggbb`.
    static let colors = ["#e0a33e", "#e8785a", "#e5637f", "#b07ce8", "#5b9cf0", "#3fb6c9", "#45c08f", "#9bc64a"]
    private static let chatLimit = 200
    private static let relayAccount = "together.relayURL"
    /// A room nobody used for six hours is forgotten by the relay.
    private static let rejoinMaxAge: TimeInterval = 6 * 3600

    // MARK: Settings

    /// The user's relay (`wss://…workers.dev`). Kept in the Keychain: anyone who has it can use the worker.
    var relayURL: String {
        didSet {
            guard relayURL != oldValue else { return }
            if relayURL.isEmpty { LiveTVKeychain.remove(Self.relayAccount) } else { LiveTVKeychain.set(relayURL, for: Self.relayAccount) }
            client.setURL(relayURL)
        }
    }
    var nickname: String {
        didSet {
            guard nickname != oldValue else { return }
            defaults.set(nickname, forKey: "together.name")
            client.setProfile(name: effectiveName, color: colorHex)
        }
    }
    var colorHex: String {
        didSet {
            guard colorHex != oldValue else { return }
            defaults.set(colorHex, forKey: "together.color")
            client.setProfile(name: effectiveName, color: colorHex)
        }
    }
    /// Show incoming chat over the video.
    var chatInPlayer: Bool { didSet { defaults.set(chatInPlayer, forKey: "together.chatInPlayer") } }

    // MARK: Room state

    private(set) var snapshot = TogetherSnapshot()
    private(set) var chat: [TogetherChatMessage] = []
    private(set) var unreadCount = 0
    /// The newest line from someone else, for a few seconds; the player overlay shows it as a bubble.
    private(set) var latestMessage: TogetherChatMessage?
    private(set) var reactions: [TogetherReaction] = []
    var incomingInvite: TogetherIncomingInvite?
    var incomingSummon: TogetherIncomingSummon?
    /// An invite link that was opened or pasted and waits for the user to confirm joining.
    var pendingLink: TogetherInviteLink?
    /// Drives the Watch Together sheet that `togetherHost()` presents.
    var isPresented = false
    /// Set when an invite or summon is accepted; `togetherHost()` navigates and clears it.
    var destination: TogetherDestination?
    /// A short line about what just happened ("Sam paused"), cleared after a few seconds.
    private(set) var activity: String?
    var syncNotice: TogetherSyncNotice?

    /// The player the room drives. Leave nil to follow `PlayerViewModel.current`.
    @ObservationIgnored weak var player: PlayerViewModel?

    @ObservationIgnored let clientId: String
    @ObservationIgnored private(set) var client: TogetherClient
    @ObservationIgnored private var sync: TogetherPlayerSync!
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var chatViewers = 0
    @ObservationIgnored private var latestTask: Task<Void, Never>?
    @ObservationIgnored private var activityTask: Task<Void, Never>?
    @ObservationIgnored private var summonTask: Task<Void, Never>?
    @ObservationIgnored private(set) var lastInviteKey: String?
    /// The room's own id for the invited title, which may differ from the id it plays under here.
    @ObservationIgnored private(set) var lastInviteMediaId: String?

    private init() {
        let d = UserDefaults.standard
        // Same key as the desktop app's localStorage entry.
        if let saved = d.string(forKey: "harbor.together.clientId") {
            clientId = saved
        } else {
            clientId = UUID().uuidString.lowercased()
            d.set(clientId, forKey: "harbor.together.clientId")
        }
        let relay = LiveTVKeychain.get(Self.relayAccount) ?? ""
        relayURL = relay
        var name = d.string(forKey: "together.name") ?? ""
        if name.isEmpty {
            name = "Guest \(Int.random(in: 1000...9999))"
            d.set(name, forKey: "together.name")
        }
        nickname = name
        var color = d.string(forKey: "together.color") ?? ""
        if !Self.colors.contains(color) {
            color = Self.colors.randomElement() ?? Self.colors[0]
            d.set(color, forKey: "together.color")
        }
        colorHex = color
        chatInPlayer = d.object(forKey: "together.chatInPlayer") as? Bool ?? true
        client = TogetherClient(url: relay, clientId: clientId, name: name, color: color)
        sync = TogetherPlayerSync(store: self)
        client.onEvent = { [weak self] event in self?.handle(event) }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.client.resumeIfNeeded() }
        }
    }

    // MARK: Derived

    var connection: TogetherSnapshot.Connection { snapshot.connection }
    var room: String? { snapshot.room }
    var participants: [TogetherParticipant] { snapshot.participants }
    /// In a room, connected or on the way back to it.
    var isInRoom: Bool { snapshot.room != nil }
    var isJoined: Bool { snapshot.connection == .joined }
    var isHost: Bool { snapshot.hostClientId == clientId }
    var hasRelay: Bool { !relayURL.trimmingCharacters(in: .whitespaces).isEmpty }
    var hostName: String? { snapshot.hostClientId.flatMap(name(of:)) }
    var relayOutdated: Bool { isJoined && (snapshot.relayVersion ?? 0) < TogetherWire.requiredRelayVersion }
    private var effectiveName: String {
        let trimmed = String(nickname.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        return trimmed.isEmpty ? "Guest" : trimmed
    }

    /// The invite link for the current room, in the format desktop Harbor shares.
    var inviteLink: TogetherInviteLink? {
        guard let room, hasRelay else { return nil }
        return TogetherInviteLink(relayURL: TogetherRelayURL.socketBase(relayURL), room: room)
    }

    func name(of clientId: String) -> String? {
        clientId == self.clientId ? client.effectiveName : snapshot.participants.first { $0.id == clientId }?.name
    }

    func color(of participant: TogetherParticipant) -> Color {
        Self.color(hex: participant.color, name: participant.name)
    }

    func color(ofSender id: String, name: String) -> Color {
        if id == clientId { return Self.color(hex: colorHex, name: name) }
        return Self.color(hex: snapshot.participants.first { $0.id == id }?.color, name: name)
    }

    /// The colour someone picked, else the one desktop derives from their name (`nameColor`).
    static func color(hex: String?, name: String) -> Color {
        if let hex, hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) {
            return Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                         blue: Double(value & 0xFF) / 255, opacity: 1)
        }
        var hue = 0
        for unit in name.utf16 { hue = (hue * 31 + Int(unit)) % 360 }
        return Color.oklch(0.78, 0.13, Double(hue))
    }

    /// A room left less than six hours ago without pressing Leave (the app was closed).
    var rejoinCode: String? {
        guard !isInRoom, hasRelay, let code = defaults.string(forKey: "together.lastRoom"),
              Date().timeIntervalSince1970 - defaults.double(forKey: "together.lastRoomAt") < Self.rejoinMaxAge else { return nil }
        return code
    }

    // MARK: Rooms

    /// Opens a new room and returns its code, or nil when no relay is set.
    @discardableResult
    func createRoom() -> String? {
        guard hasRelay else { return nil }
        let code = TogetherWire.generateRoomCode()
        enter(code)
        return code
    }

    /// Joins by six-character code. Returns false when the code is incomplete or no relay is set.
    @discardableResult
    func join(code: String) -> Bool {
        let room = TogetherWire.normalizeRoomCode(code)
        guard room.count == TogetherWire.roomLength, hasRelay else { return false }
        enter(room)
        return true
    }

    /// Adopts the invite's relay and joins its room.
    func join(link: TogetherInviteLink) {
        relayURL = link.relayURL
        pendingLink = nil
        enter(link.room)
    }

    private func enter(_ room: String) {
        chat = []
        unreadCount = 0
        incomingInvite = nil
        incomingSummon = nil
        lastInviteKey = nil
        lastInviteMediaId = nil
        client.setProfile(name: effectiveName, color: colorHex)
        client.join(room)
        sync.roomChanged()
        Haptics.tap()
    }

    func leave() {
        if isHost, isJoined, snapshot.participants.count > 1 { client.notifyHostLeaving() }
        sync.stop()
        client.leave()
        chat = []
        unreadCount = 0
        incomingInvite = nil
        incomingSummon = nil
        lastInviteKey = nil
        lastInviteMediaId = nil
        syncNotice = nil
        activity = nil
        defaults.removeObject(forKey: "together.lastRoom")
    }

    func retry() { client.retry() }

    // MARK: Links

    /// For `.onOpenURL`: true when the URL was a `harbor://together` invite (the sheet opens to confirm it).
    @discardableResult
    func handleDeepLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "harbor", url.host == "together" else { return false }
        if let link = TogetherInviteLink.parse(url.absoluteString) {
            pendingLink = link
            isPresented = true
        }
        return true
    }

    enum Pasted: Equatable { case invite(TogetherInviteLink), relay(String), code(String) }

    /// Understands what the user pasted: an invite link, a relay address or a room code.
    func interpret(_ text: String) -> Pasted? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let link = TogetherInviteLink.parse(trimmed) { return .invite(link) }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("wss://") || lower.hasPrefix("ws://") || lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard let comps = URLComponents(string: trimmed), !(comps.host ?? "").isEmpty, comps.queryItems == nil else { return nil }
            return .relay(TogetherRelayURL.socketBase(trimmed))
        }
        if lower.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+(/\S*)?$"#, options: .regularExpression) != nil {
            return .relay(TogetherRelayURL.socketBase(trimmed))
        }
        let code = TogetherWire.normalizeRoomCode(trimmed)
        return code.count == TogetherWire.roomLength && trimmed.count <= 8 ? .code(code) : nil
    }

    // MARK: Chat, reactions, summons

    func sendChat(_ text: String) {
        guard isInRoom else { return }
        client.sendChat(text)
    }

    func react(_ emoji: String) {
        client.sendReaction(emoji)
        show(reaction: TogetherReaction(name: client.effectiveName, emoji: emoji))
    }

    /// "Come look at this": asks everyone else to open a title.
    func summon(_ meta: MetaItem) {
        guard isInRoom else { return }
        client.sendSummon(TogetherSummonTarget(mediaId: meta.id, mediaType: meta.type == "series" ? "series" : "movie",
                                               mediaTitle: meta.name, posterUrl: meta.poster, backgroundUrl: meta.background))
        note("Asked everyone to open \(meta.name)")
        Haptics.success()
    }

    /// Call from chat UIs so unread counting knows the conversation is on screen.
    func chatAppeared() {
        chatViewers += 1
        unreadCount = 0
    }

    func chatDisappeared() { chatViewers = max(0, chatViewers - 1) }

    // MARK: Invites

    func accept(_ incoming: TogetherIncomingInvite) {
        incomingInvite = nil
        let invite = incoming.invite
        let meta = MetaItem(id: invite.mediaId, type: invite.mediaType, name: invite.mediaTitle,
                            poster: invite.posterUrl, background: invite.backgroundUrl)
        let videoId = invite.episode.map { $0.extra["kitsuStreamId"] ?? "\(invite.mediaId):\($0.season):\($0.episode)" }
        open(.play(ResumeRoute(meta: meta, videoId: videoId)))
    }

    func accept(_ incoming: TogetherIncomingSummon) {
        incomingSummon = nil
        summonTask?.cancel()
        let target = incoming.target
        if let view = target.view {
            switch view {
            case "queue": open(.tab(.library))
            case "discover", "anime": open(.tab(.discover))
            case "addons": open(.addons)
            default: open(.tab(.home))
            }
        } else if target.addonId != nil {
            open(.addons)
        } else if let id = target.mediaId, let type = target.mediaType {
            open(.detail(MetaItem(id: id, type: type, name: target.mediaTitle ?? "", poster: target.posterUrl,
                                  background: target.backgroundUrl)))
        }
    }

    private func open(_ destination: TogetherDestination) {
        if PlayerPresenter.shared.current != nil { PlayerPresenter.shared.dismiss() }
        isPresented = false
        self.destination = destination
        Haptics.tap()
    }

    // MARK: Events

    private func handle(_ event: TogetherEvent) {
        switch event {
        case .snapshot:
            let previous = snapshot
            snapshot = client.snapshot
            if snapshot.connection == .joined, let room = snapshot.room {
                defaults.set(room, forKey: "together.lastRoom")
                defaults.set(Date().timeIntervalSince1970, forKey: "together.lastRoomAt")
            }
            if previous.connection != .joined, snapshot.connection == .joined { Haptics.success() }
            if previous.room != nil, snapshot.room == nil { sync.stop() }
            sync.snapshotChanged(from: previous)
        case .state(let state):
            sync.received(state)
        case .command(let from, let command):
            sync.received(command, from: from)
        case .chat(let from, let name, let text, let at):
            let message = TogetherChatMessage(from: from, name: name, text: text, at: Date(timeIntervalSince1970: at / 1000))
            append(message)
            if from != clientId {
                if chatViewers == 0 { unreadCount += 1 }
                latestMessage = message
                latestTask?.cancel()
                latestTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    self?.latestMessage = nil
                }
                Haptics.select()
            }
        case .reaction(_, let name, let emoji):
            show(reaction: TogetherReaction(name: name, emoji: emoji))
        case .invite(let from, let name, let invite, _):
            lastInviteKey = invite.key
            lastInviteMediaId = invite.mediaId
            incomingSummon = nil
            incomingInvite = TogetherIncomingInvite(from: from, name: name, invite: invite)
            Haptics.success()
        case .summon(let from, let name, let target, _):
            incomingInvite = nil
            let summon = TogetherIncomingSummon(from: from, name: name, target: target)
            incomingSummon = summon
            summonTask?.cancel()
            summonTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(14))
                guard !Task.isCancelled, self?.incomingSummon?.id == summon.id else { return }
                self?.incomingSummon = nil
            }
            Haptics.success()
        case .hostLeaving(_, let name):
            append(TogetherChatMessage(from: "", name: "", text: "\(name) (host) is leaving", at: Date(), isSystem: true))
            note("\(name) is leaving the room")
        case .participantLeft(let id, let name):
            guard id != clientId else { return }
            append(TogetherChatMessage(from: "", name: "", text: "\(name) left", at: Date(), isSystem: true))
        case .started:
            break
        }
    }

    private func append(_ message: TogetherChatMessage) {
        chat.append(message)
        if chat.count > Self.chatLimit { chat.removeFirst(chat.count - Self.chatLimit) }
    }

    private func show(reaction: TogetherReaction) {
        reactions.append(reaction)
        if reactions.count > 12 { reactions.removeFirst(reactions.count - 12) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            self?.reactions.removeAll { $0.id == reaction.id }
        }
    }

    /// Shows a short activity line ("Sam paused") for a few seconds.
    func note(_ text: String) {
        activity = text
        activityTask?.cancel()
        activityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.activity = nil
        }
    }
}
