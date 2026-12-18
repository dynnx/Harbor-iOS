import CryptoKit
import Foundation
import Observation
import UIKit

/// Keeps this phone's choices the same on every paired screen: a few seconds after Harbor opens, after a change, and
/// before iOS stops the app. A screen that is off is not an error; the next time both are on settles it.
///
/// What is kept in sync is listed in `LinkSyncTable`, how it is merged in `LinkSync`.
@Observable
@MainActor
final class LinkCenter {
    static let shared = LinkCenter()

    /// What is known about one screen besides its pairing.
    struct Standing: Codable, Equatable {
        var syncedAt: Date?
        /// Why it wasn't kept in sync the last time it answered.
        var note: String?
        /// It took channel lists and keys but gives none of its own.
        var keepsOwn = false
    }
    private(set) var standings: [String: Standing]
    private(set) var isSyncing = false
    /// The screen whose "Share your channel lists and keys?" is still to be answered.
    var asking: TVRemoteTarget?

    private static let standingsKey = "link.standings", identityName = "link.identity"
    private static let bookFile = "link-book.json", vaultName = "link.vaultBook"
    /// With adult titles locked nobody can tell which of the other things may be shown.
    private static let lockedOnly = ["sports.only", "sports.chosen", "sports.hideScores", "sports.hidden|", "sports.calendar|", "team|", "league|", "esports|", "twitch|", "pref|"]

    @ObservationIgnored private var space = ProfileSpace.current
    @ObservationIgnored private var books: (choices: LinkBook, sealed: LinkBook)?
    @ObservationIgnored private let keys = LinkPlaylistKeys { LinkCenter.shared.changed() }
    @ObservationIgnored private var choices = LinkTable([])
    @ObservationIgnored private var sealed = LinkTable([])
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var planned: (task: Task<Void, Never>, at: Date)?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var rounds: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var active = false
    @ObservationIgnored private var watched = false

    private init() {
        standings = UserDefaults.standard.data(forKey: Self.standingsKey).flatMap { try? JSONDecoder().decode([String: Standing].self, from: $0) } ?? [:]
        choices = LinkTable(LinkSyncTable.lines(held: { LinkCenter.shared.books?.choices.items[$0]?.v }, playlists: keys))
        sealed = LinkTable(LinkSyncTable.sealedLines(keys))
        let center = NotificationCenter.default
        center.addObserver(forName: .harborProfileChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LinkCenter.shared.changeProfile() }
        }
        center.addObserver(forName: .harborThemesChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                LinkSyncTable.forgetArtStamps()
                LinkCenter.shared.changed()
            }
        }
    }

    // MARK: Whose screens

    /// The paired screens of the person watching. Nobody else's choices reach them, and a kid has none.
    var screens: [TVRemoteTarget] {
        guard ProfileStore.shared.kid == nil else { return [] }
        let id = ProfileStore.shared.activeID
        return TVRemoteStore.shared.targets.filter { ($0.profile ?? ProfileSpace.firstID) == id }
    }
    func isMine(_ screen: TVRemoteTarget) -> Bool { screens.contains { $0.id == screen.id } }

    /// This phone's own key, shown to a screen while pairing. It never leaves the phone.
    private static var identity: LinkVaultBox.Private {
        if let held = Keychain.get(identityName).flatMap({ Data(base64Encoded: $0) }), let key = try? LinkVaultBox.Private(rawRepresentation: held) { return key }
        let key = LinkVaultBox.Private()
        Keychain.set(key.rawRepresentation.base64EncodedString(), for: identityName)
        return key
    }
    static var identityText: String { LinkVaultBox.text(identity) }

    // MARK: When

    func appDidBecomeActive() {
        active = true
        plan(after: 3)
        rounds?.cancel()
        rounds = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(180))
                if !Task.isCancelled { plan(after: 0) }
            }
        }
    }

    /// What was changed last is sent before iOS stops the app.
    func appDidEnterBackground() {
        active = false
        rounds?.cancel()
        planned?.task.cancel()
        planned = nil
        guard !screens.isEmpty else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
        id = UIApplication.shared.beginBackgroundTask { end() }
        sync()
        Task {
            await running?.value
            await TVMangaLink.shared.finish()
            end()
        }
    }

    /// A screen answers again, or has a new address.
    func cameBack(_ id: String) { if screens.contains(where: { $0.id == id }) { plan(after: 1) } }

    /// The question about keys comes once, right after pairing; a screen that showed no key can't have them.
    func paired(_ screen: TVRemoteTarget) {
        standings[screen.id] = nil
        if screen.key != nil, isGrownUp { asking = screen }
    }
    func answerShare(_ yes: Bool) {
        guard let screen = asking else { return }
        asking = nil
        setShare(screen.id, yes)
    }
    func setShare(_ id: String, _ on: Bool) {
        TVRemoteStore.shared.update(id) { $0.share = on }
        if on { plan(after: 0.5) }
    }
    func setSync(_ id: String, _ on: Bool) {
        TVRemoteStore.shared.update(id) { $0.sync = on }
        if on { plan(after: 0.5) }
    }
    func forgot(_ id: String) {
        standings[id] = nil
        if asking?.id == id { asking = nil }
        saveStandings()
    }
    private var isGrownUp: Bool { ProfileStore.shared.kid == nil && !ParentalStore.shared.locksAdult }

    private func plan(after seconds: Double) {
        guard active, !screens.isEmpty else { return }
        let at = Date().addingTimeInterval(seconds)
        if let planned, planned.at <= at { return }
        planned?.task.cancel()
        planned = (Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            planned = nil
            sync()
        }, at)
    }

    // MARK: Changes here

    /// Something in one of the stores may have changed. It is noted at once, so the moment is right even when no screen is
    /// on, and sent a little later, together with whatever follows.
    fileprivate func changed() {
        guard looking == nil, isWanted else { return }
        looking = Task {
            // A title on screen moves all the time.
            try? await Task.sleep(for: .seconds(PlayerPresenter.shared.current == nil ? 1 : 20))
            looking = nil
            guard !Task.isCancelled, isWanted else { return }
            let before = (open().choices.items, open().sealed.items)
            look()
            if open().choices.items != before.0 || open().sealed.items != before.1 { plan(after: 3) }
        }
    }

    private func look() {
        let books = open(), before = books.choices.items
        LinkSync.look(books.choices, choices, now: LinkSync.now)
        if books.choices.items != before { CloudSync.shared.changed() }
        if watchesKeys {
            let held = books.sealed.items
            LinkSync.look(books.sealed, sealed, now: LinkSync.now)
            if books.sealed.items != held, CloudSync.shared.isSealReady { CloudSync.shared.changed() }
        }
        save()
        watch()
    }
    /// There is a screen, or an account on GitHub, to keep them the same with.
    private var isWanted: Bool { ProfileStore.shared.kid == nil && (CloudSync.shared.isSignedIn || !screens.isEmpty) }

    // MARK: The Harbor account

    /// The open profile's choices as they are right now, for GitHub. Never the sealed ones.
    func openForCloud() -> (book: LinkBook, table: LinkTable, allowed: (String) -> Bool) {
        look()
        let locked = ParentalStore.shared.locksAdult
        return (open().choices, choices, { !locked || LinkSync.starts($0, Self.lockedOnly) })
    }
    /// Keys, sign-ins, PINs and addons, for the sealed file on GitHub.
    func openSealedForCloud() -> (book: LinkBook, table: LinkTable) {
        let books = open()
        LinkSync.look(books.sealed, sealed, now: LinkSync.now)
        return (books.sealed, sealed)
    }
    func closeForCloud(news: Bool) {
        save()
        watch()
        if news { plan(after: 1) }
    }

    private var sharesKeys: Bool { isGrownUp && screens.contains { $0.share == true && $0.key != nil } }
    /// Keys go to a paired screen, or sealed to GitHub.
    private var watchesKeys: Bool { sharesKeys || (ProfileStore.shared.kid == nil && CloudSync.shared.isSealReady) }

    /// `@Observable` stores say once that something that was read has changed, so this asks again after every look.
    private func watch() {
        guard !watched else { return }
        watched = true
        withObservationTracking {
            for line in choices.lines { _ = line.read() }
            if watchesKeys { for line in sealed.lines { _ = line.read() } }
        } onChange: {
            Task { @MainActor in
                LinkCenter.shared.watched = false
                LinkCenter.shared.changed()
            }
        }
    }

    // MARK: The books

    private func open() -> (choices: LinkBook, sealed: LinkBook) {
        if let books { return books }
        let now = LinkSync.now
        let made = (LinkBook(data: try? Data(contentsOf: Storage.url(space.file(Self.bookFile))), now: now),
                    LinkBook(data: Keychain.get(space.vault(Self.vaultName)).map { Data($0.utf8) }, now: now))
        books = made
        return made
    }

    private func save() {
        guard let books else { return }
        if let data = books.choices.takeChanges() { try? data.write(to: Storage.url(space.file(Self.bookFile)), options: .atomic) }
        // Holds no key, only what tells whether one has changed. Still nobody else's business.
        if let data = books.sealed.takeChanges() { Keychain.set(String(decoding: data, as: UTF8.self), for: space.vault(Self.vaultName)) }
    }

    /// The stores are someone else's from here on, so nothing that was under way may go on.
    private func changeProfile() {
        running?.cancel()
        looking?.cancel()
        looking = nil
        planned?.task.cancel()
        planned = nil
        books = nil
        space = .current
        watched = false
        asking = nil
        isSyncing = false
        plan(after: 3)
        CloudSync.shared.profileChanged()
    }

    private func saveStandings() {
        if let data = try? JSONEncoder().encode(standings) { UserDefaults.standard.set(data, forKey: Self.standingsKey) }
    }

    // MARK: Exchanging

    func sync() {
        guard !screens.isEmpty else { return }
        TVMangaLink.shared.sync()
        if let running, !running.isCancelled { again = true; return }
        isSyncing = true
        let last = running
        running = Task {
            await last?.value
            var pass = 0
            repeat {
                again = false
                pass += 1
                look()
                let before = open().choices.items
                for screen in screens where screen.keepsInSync && !Task.isCancelled { await exchange(screen) }
                if open().choices.items != before { CloudSync.shared.changed() }
                // News from a later screen for the ones before it.
                if !Task.isCancelled, screens.count > 1, pass == 1, open().choices.items != before { again = true }
            } while again && pass < 4 && !Task.isCancelled
            guard !Task.isCancelled else { return }
            running = nil
            isSyncing = false
        }
    }

    private func exchange(_ screen: TVRemoteTarget) async {
        let api = TVRemoteAPI(screen), books = open()
        do {
            // Another device may have this address by now; it gets nothing.
            let info = try await api.info()
            guard info.id == screen.id else { throw TVRemoteError.unreachable }
            // An older version there: the remote and manga work as before.
            guard info.sync == 1 else { return }
            let locked = ParentalStore.shared.locksAdult
            let stremio = StremioAccount.shared.isSignedIn && StremioAccount.shared.syncLibrary
            try await LinkSync.exchange(books.choices, choices, stremio: stremio, only: locked ? Self.lockedOnly : nil) { body in
                try Self.answer(try await api.link("/sync", body: body.data))
            }
            var keepsOwn = false
            if screen.share == true, let key = screen.key.flatMap(LinkVaultBox.publicKey), !locked {
                await keys.prepare(LinkSyncTable.playlistIdentities)
                try Task.checkCancellation()
                keepsOwn = try await LinkSync.exchange(books.sealed, sealed, secret: true) { body in try await Self.exchangeSealed(body, api: api, screenKey: key) }
            }
            save()
            standings[screen.id] = Standing(syncedAt: Date(), keepsOwn: keepsOwn)
            saveStandings()
        } catch is CancellationError {
        } catch TVRemoteError.notPaired {
            save()
            TVRemoteStore.shared.forgetRejected(screen, TVRemoteError.notPaired.localizedDescription)
        } catch let error as LinkSyncError {
            save()
            var standing = standings[screen.id] ?? Standing()
            standing.note = Self.note(error, screen.name)
            standings[screen.id] = standing
            saveStandings()
        } catch {
            // Off, asleep or away. Its address may also have changed.
            save()
            TVRemoteStore.shared.lookForMissing()
        }
    }

    private static func answer(_ answer: (status: Int, data: Data)) throws -> LinkValue {
        let value = LinkValue(data: answer.data)
        switch answer.status {
        case 200: if let value { return value } else { throw LinkSyncError.unreadable }
        case 401: throw TVRemoteError.notPaired
        default: throw LinkSyncError.refused(value?["error"]?.string ?? "\(answer.status)", value?["message"]?.text(200))
        }
    }

    /// One request of the sealed kind, with a fresh key on both sides.
    private static func exchangeSealed(_ body: LinkValue, api: TVRemoteAPI, screenKey: LinkVaultBox.Public) async throws -> LinkValue {
        guard let offered = try answer(await api.link("/vault"))["pub"]?.string, let theirOnce = LinkVaultBox.publicKey(offered) else { throw LinkSyncError.unreadable }
        let once = LinkVaultBox.Private(), pub = LinkVaultBox.text(once)
        guard let box = LinkVaultBox(once: once, own: identity, theirOnce: theirOnce, their: screenKey, token: api.token ?? "", phoneOnce: pub, screenOnce: offered) else {
            throw LinkSyncError.unreadable
        }
        var request = box.seal(.request, body.data)
        request["pub"] = .string(pub)
        let sealed = try answer(await api.link("/vault", body: LinkValue.object(request).data))
        guard let opened = box.open(.answer, sealed).flatMap(LinkValue.init(data:)) else { throw LinkSyncError.unreadable }
        return opened
    }

    private static func note(_ error: LinkSyncError, _ name: String) -> String? {
        switch error {
        case .refused("sync-off", _): "Keep in sync is off on \(name)."
        case .refused("profile", _): "Another profile is open on \(name)."
        case .refused("kids", _): "\(name) is on a kids profile."
        case .refused("busy", _): nil
        case .refused("key", _), .refused("sealed", _): "Pair again once to share channel lists and keys."
        default: error.localizedDescription
        }
    }
}
