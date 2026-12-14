import Foundation
import Network
import NowPlaying
import Observation
import UIKit

/// Finds Harbor on an Apple TV or Google TV on the same Wi-Fi, pairs with it, follows what it plays and controls it.
///
/// Nothing touches the local network until the viewer opens the remote or has paired a TV: the first search makes
/// iOS ask for local network access.
@Observable
@MainActor
final class TVRemoteStore {
    static let shared = TVRemoteStore()
    static let bonjourType = "_harbor-link._tcp"

    struct Found: Identifiable, Equatable {
        var id: String
        var name: String
        var endpoint: NWEndpoint
        var kind: String?
    }

    enum Pairing: Equatable {
        case idle
        case contacting(String)
        case code(Found)
        case checking(Found)
    }

    private(set) var target: TVRemoteTarget?
    private(set) var state: TVRemoteState?
    private(set) var connected = false
    private(set) var found: [Found] = []
    private(set) var searching = false
    private(set) var searchProblem: String?
    private(set) var pairing = Pairing.idle
    /// The last thing that went wrong, for the remote and the pairing screen.
    var errorMessage: String?

    /// Show the TV's player on the lock screen (iOS 27 and later).
    var showsOnLockScreen: Bool {
        didSet {
            UserDefaults.standard.set(showsOnLockScreen, forKey: Self.lockScreenKey)
            syncLockScreen()
        }
    }

    var player: TVRemotePlayer? { connected ? state?.player : nil }
    var opening: TVRemoteState.Opening? { connected ? state?.opening : nil }
    /// The TV takes arrows, text and volume from here.
    var hasKeys: Bool { connected && state?.keys == true }
    var typing: TVRemoteState.Typing? { connected ? state?.typing : nil }

    private static let lockScreenKey = "tvRemoteLockScreen"
    private static let deviceKey = "tvRemoteDeviceId"

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var active = false
    @ObservationIgnored private var follow: Task<Void, Never>?
    @ObservationIgnored private var pendingPair: (found: Found, host: String, port: Int)?
    @ObservationIgnored private var lockScreenTask: Task<Void, Never>?
    @ObservationIgnored private var lockScreenWanted: TVRemoteState?
    @ObservationIgnored private var isPrimary = false
    @ObservationIgnored private var presses: [Press] = []
    @ObservationIgnored private var pressing = false

    private init() {
        showsOnLockScreen = UserDefaults.standard.object(forKey: Self.lockScreenKey) as? Bool ?? true
        target = TVRemoteVault.load()
    }

    private var deviceId: String {
        if let id = UserDefaults.standard.string(forKey: Self.deviceKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: Self.deviceKey)
        return id
    }

    // MARK: App lifecycle

    func appDidBecomeActive() {
        active = true
        isPrimary = false
        startFollowing()
        updateBrowser()
        if connected { TVMangaLink.shared.sync() }
    }

    func appDidEnterBackground() {
        active = false
        TVMangaLink.shared.syncBeforeSleeping()
        follow?.cancel()
        follow = nil
        updateBrowser()
    }

    // MARK: Finding TVs

    /// Call from `.onAppear` / `.onDisappear` of a screen that lists TVs.
    func beginSearching() { viewers += 1; updateBrowser() }
    func endSearching() { viewers = max(0, viewers - 1); updateBrowser() }

    /// Searches while a TV list is on screen, and while a paired TV can't be reached (its address may have changed).
    private func updateBrowser() {
        let wanted = active && (viewers > 0 || (target != nil && !connected))
        if wanted, browser == nil {
            startBrowser()
        } else if !wanted, let running = browser {
            running.cancel()
            browser = nil
            searching = false
            found = []
        }
    }

    private func startBrowser() {
        searchProblem = nil
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.bonjourType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready: self.searching = true
                case .waiting, .failed:
                    self.searching = false
                    self.searchProblem = "Harbor can't search your network. Allow it in Settings, Privacy & Security, Local Network."
                    if case .failed = state { browser.cancel(); self.browser = nil }
                default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.take(results) }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    private func take(_ results: Set<NWBrowser.Result>) {
        found = results.compactMap { result in
            guard case .service(let service, _, _, _) = result.endpoint else { return nil }
            var id = service, name = service, kind: String?
            if case .bonjour(let record) = result.metadata {
                id = record["id"] ?? service
                name = record["name"] ?? service
                kind = record["kind"]
            }
            return Found(id: id, name: name, endpoint: result.endpoint, kind: kind)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // The paired TV may have a new address since last time.
        if !connected, let target, let same = found.first(where: { $0.id == target.id }) {
            Task {
                guard let address = await Self.resolve(same.endpoint), var current = self.target, current.id == same.id,
                      current.host != address.host || current.port != address.port else { return }
                current.host = address.host
                current.port = address.port
                current.name = same.name
                self.target = current
                TVRemoteVault.save(current)
                self.startFollowing()
            }
        }
    }

    /// Opens a connection just to learn which address and port a Bonjour service lives at.
    private static func resolve(_ endpoint: NWEndpoint) async -> (host: String, port: Int)? {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: parameters)
        return await withCheckedContinuation { continuation in
            var done = false
            func finish(_ value: (host: String, port: Int)?) {
                guard !done else { return }
                done = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(.ipv4(let address), let port)? = connection.currentPath?.remoteEndpoint {
                        let host = address.rawValue.map(String.init).joined(separator: ".")
                        finish((host, Int(port.rawValue)))
                    } else { finish(nil) }
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(nil) }
        }
    }

    // MARK: Pairing

    func pair(with tv: Found) {
        errorMessage = nil
        pairing = .contacting(tv.id)
        Task {
            do {
                guard let address = await Self.resolve(tv.endpoint) else { throw TVRemoteError.unreachable }
                try await TVRemoteAPI(host: address.host, port: address.port)
                    .startPairing(deviceId: deviceId, deviceName: UIDevice.current.name)
                guard pairing == .contacting(tv.id) else { return }
                pendingPair = (tv, address.host, address.port)
                pairing = .code(tv)
            } catch {
                guard pairing == .contacting(tv.id) else { return }
                pairing = .idle
                errorMessage = error.localizedDescription
            }
        }
    }

    func submit(code: String) {
        guard let pending = pendingPair, case .code = pairing else { return }
        errorMessage = nil
        pairing = .checking(pending.found)
        Task {
            do {
                let token = try await TVRemoteAPI(host: pending.host, port: pending.port)
                    .finishPairing(deviceId: deviceId, code: code)
                guard pairing == .checking(pending.found) else { return }
                let paired = TVRemoteTarget(id: pending.found.id, name: pending.found.name, host: pending.host,
                                            port: pending.port, token: token, kind: pending.found.kind)
                target = paired
                TVRemoteVault.save(paired)
                pendingPair = nil
                pairing = .idle
                state = nil
                Haptics.success()
                startFollowing()
            } catch {
                guard pairing == .checking(pending.found) else { return }
                if error as? TVRemoteError == .codeExpired {
                    pendingPair = nil
                    pairing = .idle
                } else {
                    pairing = .code(pending.found)
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancelPairing() {
        pendingPair = nil
        pairing = .idle
        errorMessage = nil
    }

    func forget() {
        follow?.cancel()
        follow = nil
        target = nil
        TVRemoteVault.save(nil)
        state = nil
        connected = false
        errorMessage = nil
        syncLockScreen()
        updateBrowser()
    }

    // MARK: Following the TV

    private func startFollowing() {
        follow?.cancel()
        guard active, let target else { return }
        let api = TVRemoteAPI(target)
        follow = Task { [weak self] in
            var since: Int?
            var failures = 0
            while !Task.isCancelled {
                do {
                    let next = try await api.state(since: since)
                    guard !Task.isCancelled, let self else { return }
                    failures = 0
                    since = next.rev
                    self.take(next)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    since = nil
                    failures += 1
                    self.connected = false
                    self.updateBrowser()
                    if error as? TVRemoteError == .notPaired {
                        self.errorMessage = error.localizedDescription
                        self.forgetRejected()
                        return
                    }
                    try? await Task.sleep(for: .seconds(min(Double(failures) * 2, 15)))
                }
            }
        }
    }

    /// The TV no longer knows this phone: drop the token but keep the message on screen.
    private func forgetRejected() {
        let message = errorMessage
        forget()
        errorMessage = message
    }

    /// A command's answer can arrive after newer news from the long poll, which then stands.
    private func takeAnswer(_ answer: TVRemoteState) {
        if connected, let state, answer.rev < state.rev { return }
        take(answer)
    }

    private func take(_ next: TVRemoteState) {
        state = next
        if var current = target, current.kind != next.kind {
            current.kind = next.kind
            target = current
            TVRemoteVault.save(current)
        }
        if !connected {
            connected = true
            errorMessage = nil
            updateBrowser()
            TVMangaLink.shared.sync()
        }
        syncLockScreen()
    }

    // MARK: Commands

    func send(_ command: String, value: Double? = nil, id: String? = nil) {
        guard let target else { return }
        errorMessage = nil
        // Move the controls right away; the TV's answer follows.
        if var now = state, var player = now.player {
            let position = now.position()
            switch command {
            case "toggle": player.paused.toggle()
            case "play": player.paused = false
            case "pause": player.paused = true
            default: break
            }
            player.position = position
            if command == "seek", let value { player.position = value }
            if command == "skip", let value { player.position = max(0, min(position + value, player.duration > 0 ? player.duration : .infinity)) }
            now.player = player
            now.sampled = .now
            state = now
        }
        Task {
            do {
                takeAnswer(try await TVRemoteAPI(target).command(command, value: value, id: id))
            } catch {
                errorMessage = error.localizedDescription
                startFollowing()
            }
        }
    }

    // MARK: Keys

    private struct Press { var command: String; var value: Double?; var id: String?; var text: String? }

    /// up, down, left, right, select or back.
    func press(_ key: String) { push(Press(command: "key", id: key)) }
    func openPage(_ page: String) { push(Press(command: "page", id: page)) }
    /// 1 louder, -1 quieter, 0 mutes or unmutes.
    func changeVolume(_ step: Int) { push(Press(command: "volume", value: Double(step))) }
    func type(_ text: String) { push(Press(command: "text", text: text)) }
    func finishTyping() { push(Press(command: "textDone")) }

    /// One at a time, so the TV gets them in the order they were pressed.
    private func push(_ press: Press) {
        errorMessage = nil
        // A held arrow stops on the TV when the finger lifts instead of running on.
        if press.command == "key", presses.count >= 3 { return }
        presses.append(press)
        guard !pressing else { return }
        pressing = true
        Task {
            defer { pressing = false }
            while !presses.isEmpty {
                let next = presses.removeFirst()
                guard let target else { presses = []; return }
                do {
                    takeAnswer(try await TVRemoteAPI(target).command(next.command, value: next.value, id: next.id, text: next.text))
                } catch {
                    presses = []
                    errorMessage = error.localizedDescription
                    startFollowing()
                }
            }
        }
    }

    /// Carries on with something from this phone's Continue Watching.
    func resume(_ entry: LibraryEntry) {
        Haptics.tap()
        let video = entry.progress?.videoId ?? entry.id
        let position = LibraryStore.shared.resumePoint(metaId: entry.id, videoId: video)?.position
        Task { await play(type: entry.type, id: entry.id, name: entry.name, poster: entry.poster, videoId: video, position: position) }
    }

    /// Opens a title on the TV and plays it there. True when the TV accepted it.
    @discardableResult
    func play(type: String, id: String, name: String, poster: String?, videoId: String?, position: Double?) async -> Bool {
        guard let target else { return false }
        errorMessage = nil
        TVRemoteCasting.shared.noteSent(type: type, id: id, name: name, poster: poster)
        do {
            try await TVRemoteAPI(target).open(type: type, id: id, name: name, poster: poster, videoId: videoId, position: position)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Plays a movie or an episode on the TV, from where the phone's library left it.
    func play(meta: MetaItem, video: Video?) {
        Haptics.tap()
        let stream = PlaybackBuilder.streamTarget(meta: meta, video: video)
        let resume = LibraryStore.shared.resumePoint(metaId: meta.id, videoId: stream.id)
        Task {
            await play(type: meta.type, id: meta.id, name: meta.name, poster: meta.poster, videoId: stream.id, position: resume?.position)
        }
    }

    // MARK: Lock screen

    /// Mirrors the TV's player into the system's remote session, one change at a time.
    private func syncLockScreen() {
        guard #available(iOS 27.0, *) else { return }
        lockScreenWanted = showsOnLockScreen && target != nil ? state : nil
        guard lockScreenTask == nil else { return }
        lockScreenTask = Task { [weak self] in
            while let self {
                let wanted = self.lockScreenWanted
                await self.publish(wanted)
                if self.lockScreenWanted == wanted { break }
            }
            self?.lockScreenTask = nil
        }
    }

    @available(iOS 27.0, *)
    private func publish(_ state: TVRemoteState?) async {
        do {
            let sessions = (try? await RemoteMediaSession<TVMediaAttributes>.sessions()) ?? []
            guard var state, state.player != nil, let target else {
                for session in sessions { try? await session.end() }
                isPrimary = false
                return
            }
            state.typing = nil
            state.pages = nil
            state.can = nil
            let attributes = TVMediaAttributes(id: target.id, tvName: target.name, state: state)
            for stale in sessions where stale.id != target.id { try? await stale.end() }
            let session: RemoteMediaSession<TVMediaAttributes>
            if let running = sessions.first(where: { $0.id == target.id }) {
                session = running
                try await running.update(attributes)
            } else {
                session = try await .start(attributes: attributes)
                isPrimary = false
            }
            // Something playing on the phone itself keeps the lock screen.
            if !isPrimary, active, PlayerPresenter.shared.current == nil {
                try await session.requestToBecomeSystemPrimary()
                isPrimary = true
            }
        } catch {
            #if DEBUG
            print("[TVRemote] lock screen: \(error)")
            #endif
        }
    }

    #if DEBUG
    /// `-debugRoute tvlock`: shows a made-up player on the lock screen for a few seconds and prints what the system
    /// said. The simulator has no support for these sessions, so this is for a real iPhone.
    func debugLockScreenCheck() async {
        guard #available(iOS 27.0, *) else { return }
        let player = TVRemotePlayer(sessionId: "check", title: "Harbor check", subtitle: "Goes away by itself",
                                    paused: false, position: 60, duration: 1200, rate: 1)
        let attributes = TVMediaAttributes(id: "debug-tv", tvName: "Debug TV",
                                           state: TVRemoteState(rev: 1, player: player, sampled: .now))
        do {
            let session = try await RemoteMediaSession<TVMediaAttributes>.start(attributes: attributes)
            print("[TVRemote] check: started \(session.id)")
            do { try await session.requestToBecomeSystemPrimary() } catch { print("[TVRemote] check: primary failed \(error)") }
            try? await Task.sleep(for: .seconds(6))
            print("[TVRemote] check: primary=\(session.isSystemPrimary)")
            try await session.end()
            print("[TVRemote] check: ended")
        } catch {
            print("[TVRemote] check: failed \(error)")
        }
    }
    #endif
}
