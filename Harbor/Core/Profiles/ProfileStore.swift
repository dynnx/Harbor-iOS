import Foundation
import Observation
import SwiftUI

/// What a kid profile is for: how old they are and what they can open.
struct KidSettings: Codable, Hashable {
    /// One of `KidsGate.ages`.
    var age = 7
    var canSearch = false
    var canOpenLibrary = false
    /// Minutes a day; nil means no limit.
    var dailyMinutes: Int?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        age = try c.decodeIfPresent(Int.self, forKey: .age) ?? 7
        canSearch = try c.decodeIfPresent(Bool.self, forKey: .canSearch) ?? false
        canOpenLibrary = try c.decodeIfPresent(Bool.self, forKey: .canOpenLibrary) ?? false
        dailyMinutes = try c.decodeIfPresent(Int.self, forKey: .dailyMinutes)
    }
}

/// Someone who uses Harbor on this phone. Each has their own settings, accounts, library and history.
struct Profile: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var colorIndex = 0
    /// An SF Symbol name or an emoji.
    var avatar = "person.fill"
    var kid: KidSettings?

    var isKid: Bool { kid != nil }
    var color: Color { Self.avatarColors[abs(colorIndex) % Self.avatarColors.count] }

    static let avatarColors: [Color] = [
        Color(red: 0.94, green: 0.50, blue: 0.20), Color(red: 0.36, green: 0.62, blue: 0.96),
        Color(red: 0.48, green: 0.78, blue: 0.46), Color(red: 0.74, green: 0.58, blue: 0.98),
        Color(red: 0.95, green: 0.42, blue: 0.52), Color(red: 0.96, green: 0.80, blue: 0.36),
        Color(red: 0.35, green: 0.80, blue: 0.80), Color(red: 0.72, green: 0.72, blue: 0.76),
    ]
}

/// The people on this phone and who is watching now.
@MainActor
@Observable
final class ProfileStore {
    static let shared = ProfileStore()

    private(set) var profiles: [Profile]
    private(set) var activeID: String
    /// Goes up on every switch, so the app can build its screens again from the new person's stores.
    private(set) var generation = 0
    /// The "Who's watching?" screen covers the app.
    var isPicking = false
    var asksAtLaunch: Bool { didSet { d.set(asksAtLaunch, forKey: "harbor.profiles.askAtLaunch") } }
    private(set) var pinIDs: Set<String> = []

    @ObservationIgnored private let d = UserDefaults.standard
    private static let key = "harbor.profiles"

    private init() {
        let stored = d.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? []
        // Everything saved before there were profiles belongs to the first one.
        let all = stored.isEmpty ? [Profile(id: ProfileSpace.firstID, name: "Me")] : stored
        profiles = all
        let wanted = d.string(forKey: ProfileSpace.activeKey) ?? all[0].id
        let active = all.contains { $0.id == wanted } ? wanted : all[0].id
        activeID = active
        if wanted != active { d.set(active, forKey: ProfileSpace.activeKey) }
        asksAtLaunch = d.object(forKey: "harbor.profiles.askAtLaunch") as? Bool ?? true
        pinIDs = Set(all.map(\.id).filter { Keychain.get(Self.pinName($0)) != nil })
        isPicking = all.count > 1 && (asksAtLaunch || pinIDs.contains(active))
        #if DEBUG
        if d.bool(forKey: "debugNoPicker") { isPicking = false }
        #endif
    }

    var active: Profile { profiles.first { $0.id == activeID } ?? profiles[0] }
    /// What the person watching may do, when they are a kid.
    var kid: KidSettings? { active.kid }
    var hasSeveral: Bool { profiles.count > 1 }

    // MARK: Switching

    func switchTo(_ id: String) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        guard id != activeID else { isPicking = false; return }
        PlayerPresenter.shared.dismiss()
        LibraryStore.shared.flush()
        MangaStore.shared.flush()
        d.set(id, forKey: ProfileSpace.activeKey)
        activeID = id
        reopenStores()
        generation += 1
        isPicking = false
        NotificationCenter.default.post(name: .harborProfileChanged, object: nil)
    }

    /// Every store that belongs to a person, opened again for the one watching now.
    private func reopenStores() {
        AppSettings.useActiveProfile()
        ThemeStore.useActiveProfile()
        HomeRailsStore.useActiveProfile()
        MenuStore.useActiveProfile()
        AddonStore.useActiveProfile()
        StremioAccount.useActiveProfile()
        TraktStore.useActiveProfile()
        SimklStore.useActiveProfile()
        MALStore.useActiveProfile()
        LetterboxdStore.useActiveProfile()
        AniListStore.useActiveProfile()
        AniListLibrary.useActiveProfile()
        AudiobookPlayer.useActiveProfile()   // first: it sends the last place through the old profile's server
        BookStore.useActiveProfile()
        OwnServerStore.useActiveProfile()   // before manga, which lists its sources
        ForeignAddons.useActiveProfile()
        FreeLibraryStore.useActiveProfile()
        VideoSites.useActiveProfile()
        MangaStore.useActiveProfile()
        MangaTracking.useActiveProfile()
        MangaUpdates.useActiveProfile()
        MangaPicks.useActiveProfile()
        ListsStore.useActiveProfile()
        CalendarModel.useActiveProfile()
        LibraryStore.useActiveProfile()
        BrowseTasteStore.useActiveProfile()
        PlayerPresenter.shared.reporter = LibraryStore.shared
    }

    // MARK: Changing people

    /// Settings a new profile starts with, taken from whoever is watching.
    private static let startingFiles = ["addons.json", "manga-servers.json"]
    private static let personalKeys = ["stremio.", "trakt.", "simkl.", "mal.", "anilist.", "manga.", "discover.", "search.",
                                       "library.", "parental.", "harbor.", "notifications.", "sports.", "debug", "tmdbKey",
                                       "streamingServerURL"]

    @discardableResult
    func add(_ draft: Profile) -> Profile {
        var profile = draft
        profile.id = UUID().uuidString.lowercased()
        let from = ProfileSpace.current, to = ProfileSpace(id: profile.id)
        for name in Self.settingNames {
            if let value = from.defaults.object(forKey: name) { to.defaults.set(value, forKey: name) }
        }
        to.defaults.set(true, forKey: "hasOnboarded")
        for file in Self.startingFiles {
            try? FileManager.default.copyItem(at: Storage.url(from.file(file)), to: Storage.url(to.file(file)))
        }
        profiles.append(profile)
        save()
        return profile
    }

    /// A profile made on another device. It starts like a new one there, not with the settings of whoever is watching here.
    func addArrived(_ draft: Profile) -> Profile {
        var profile = draft
        profile.id = UUID().uuidString.lowercased()
        ProfileSpace(id: profile.id).defaults.set(true, forKey: "hasOnboarded")
        profiles.append(profile)
        save()
        return profile
    }

    /// The names `AppSettings`, the theme, the Home rows and the manga reader save under.
    private static let settingNames: [String] = {
        let settings = Mirror(reflecting: AppSettings.shared).children.compactMap(\.label)
            .map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 }
        return (settings + ["themePreset", "themeCustom", "themePresetAccentBaseline", "themeStudioMoved", "homeRails.classic", "homeRails.streaming", "homeRails.services",
                            "homeRails.region", "reduceMotion", "homeRows", AddonStore.offKey, "detail.hidesWatched", "manga.usesMangaDex", "manga.readerPrefs"])
            .filter { name in name == "manga.usesMangaDex" || name == "manga.readerPrefs" || !personalKeys.contains { name.hasPrefix($0) } }
    }()

    func update(_ profile: Profile) {
        guard let i = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[i] = profile
        save()
    }

    /// The first profile holds what the phone had before, so it stays.
    func canDelete(_ id: String) -> Bool { id != ProfileSpace.firstID && profiles.contains { $0.id == id } }

    func delete(_ id: String) {
        guard canDelete(id) else { return }
        if id == activeID { switchTo(ProfileSpace.firstID) }
        profiles.removeAll { $0.id == id }
        save()
        setPin(nil, for: id)
        let space = ProfileSpace(id: id)
        for name in ["stremio.authKey", "trakt.session", "trakt.clientId", "trakt.clientSecret", "simkl.session", "simkl.clientId",
                     "mal.session", "mal.clientId", "anilist.session", "anilist.clientId"] {
            Keychain.set(nil, for: name.hasPrefix("stremio") ? space.vault(name) : "tracker." + space.vault(name))
        }
        ForeignAddons.forgetSecrets(of: space)
        UserDefaults.standard.removePersistentDomain(forName: space.suite)
        Storage.remove("Profiles/\(id)")
        CloudSync.shared.profileDeleted(id)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profiles) { d.set(data, forKey: Self.key) }
    }

    // MARK: PINs

    private static func pinName(_ id: String) -> String { "profile.pin.\(id)" }

    func hasPin(_ id: String) -> Bool { pinIDs.contains(id) }

    func setPin(_ pin: String?, for id: String) {
        let record = pin.flatMap(ParentalStore.record(for:))
        Keychain.set(record, for: Self.pinName(id))
        // Kept as typed too, only so it can go sealed to this person's other devices.
        Keychain.set(record == nil ? nil : pin, for: Self.pinName(id) + ".plain")
        if record == nil { pinIDs.remove(id) } else { pinIDs.insert(id) }
        pinChanges += 1
    }

    /// Bumped on every PIN change, so the sealed sync notices one.
    private(set) var pinChanges = 0
    /// The PIN as typed, as `key|pin` in the sealed sync file. Nil for a PIN set before Harbor kept it.
    func sharedPin(_ id: String) -> String? {
        _ = pinChanges
        return hasPin(id) ? Keychain.get(Self.pinName(id) + ".plain") : nil
    }
    /// A PIN set or taken away on another device.
    func adoptPin(_ pin: String?, for id: String) {
        if let pin {
            guard ParentalStore.isValidPin(pin), pin != sharedPin(id) else { return }
            setPin(pin, for: id)
        } else if hasPin(id) {
            setPin(nil, for: id)
        }
    }

    func checkPin(_ pin: String, for id: String) -> Bool {
        Keychain.get(Self.pinName(id)).map { ParentalStore.matches(pin, record: $0) } ?? true
    }

    /// Whether a grown-up has a PIN at all: the parental controls' own, or the one of a grown-up's profile.
    var hasGrownUpPin: Bool { ParentalStore.shared.hasPin || profiles.contains { !$0.isKid && hasPin($0.id) } }

    func checkGrownUpPin(_ pin: String) -> Bool {
        if profiles.contains(where: { !$0.isKid && hasPin($0.id) && checkPin(pin, for: $0.id) }) { return true }
        return ParentalStore.shared.hasPin && ParentalStore.shared.unlock(pin: pin)
    }
}
