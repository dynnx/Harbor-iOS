import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import Security

/// Parental controls and app lock: the iOS counterpart of desktop Harbor's parental PIN (src/lib/parental.tsx).
/// A numeric PIN (salted, stretched hash in the Keychain; the PIN itself is never stored) with optional
/// Face ID / Touch ID. Nothing is enforced without a PIN, so every `locks…` / `hides…` flag reads false until one is set.
@MainActor
@Observable
final class ParentalStore {
    static let shared = ParentalStore()

    static let pinLengthRange = 4...8
    private static let maxAttempts = 5
    private static let cooldown: TimeInterval = 30

    @ObservationIgnored private let d = UserDefaults.standard
    private enum Key {
        static let lockOnLaunch = "parental.lockOnLaunch"
        static let lockSettings = "parental.lockSettings"
        static let lockAdult = "parental.lockAdult"
        static let hideLiveTV = "parental.hideLiveTV"
        static let hideAnime = "parental.hideAnime"
        static let biometrics = "parental.biometrics"
        static let pinLength = "parental.pinLength"
        static let failures = "parental.failures"
        static let blockedUntil = "parental.blockedUntil"
    }

    // MARK: Options (what the user switched on; bind toggles to these)

    var lockOnLaunchEnabled: Bool { didSet { d.set(lockOnLaunchEnabled, forKey: Key.lockOnLaunch) } }
    var lockSettingsEnabled: Bool { didSet { d.set(lockSettingsEnabled, forKey: Key.lockSettings) } }
    var lockAdultEnabled: Bool { didSet { d.set(lockAdultEnabled, forKey: Key.lockAdult) } }
    var hideLiveTVEnabled: Bool { didSet { d.set(hideLiveTVEnabled, forKey: Key.hideLiveTV) } }
    var hideAnimeEnabled: Bool { didSet { d.set(hideAnimeEnabled, forKey: Key.hideAnime) } }
    var biometricsEnabled: Bool { didSet { d.set(biometricsEnabled, forKey: Key.biometrics) } }

    // MARK: State

    private(set) var hasPin: Bool
    /// Digits in the current PIN, so entry can submit on the last digit.
    private(set) var pinLength: Int
    /// The whole app is behind the lock screen.
    private(set) var isAppLocked: Bool
    /// A gate was passed since the app last left the foreground; further gates stay open until then.
    private(set) var sessionUnlocked = false
    private(set) var failedAttempts: Int
    private(set) var blockedUntil: Date?

    // MARK: What the rest of the app reads (all false without a PIN)

    var locksOnLaunch: Bool { hasPin && lockOnLaunchEnabled }
    var locksSettings: Bool { hasPin && lockSettingsEnabled }
    /// Adult content stays hidden, whatever the "Hide adult content" setting says.
    var locksAdult: Bool { hasPin && lockAdultEnabled }
    var hidesLiveTV: Bool { hasPin && hideLiveTVEnabled }
    var hidesAnime: Bool { hasPin && hideAnimeEnabled }
    /// Whether adult content may be shown at all right now.
    var allowsAdult: Bool { !AppSettings.shared.hideAdult && !locksAdult }

    private init() {
        let d = UserDefaults.standard
        lockOnLaunchEnabled = d.bool(forKey: Key.lockOnLaunch)
        lockSettingsEnabled = d.object(forKey: Key.lockSettings) as? Bool ?? true
        lockAdultEnabled = d.object(forKey: Key.lockAdult) as? Bool ?? true
        hideLiveTVEnabled = d.bool(forKey: Key.hideLiveTV)
        hideAnimeEnabled = d.bool(forKey: Key.hideAnime)
        biometricsEnabled = d.bool(forKey: Key.biometrics)
        pinLength = d.object(forKey: Key.pinLength) as? Int ?? 4
        failedAttempts = d.integer(forKey: Key.failures)
        blockedUntil = d.object(forKey: Key.blockedUntil) as? Date
        let has = ParentalKeychain.read() != nil
        hasPin = has
        isAppLocked = has && d.bool(forKey: Key.lockOnLaunch)
    }

    // MARK: PIN

    static func isValidPin(_ pin: String) -> Bool {
        pinLengthRange.contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Sets or replaces the PIN. Returns false if it isn't 4–8 digits or the Keychain refused it.
    @discardableResult
    func setPin(_ pin: String) -> Bool {
        guard Self.isValidPin(pin) else { return false }
        guard let record = Self.record(for: pin), ParentalKeychain.write(record) else { return false }
        Keychain.set(pin, for: Self.plainName)
        pinChanges += 1
        hasPin = true
        pinLength = pin.count
        d.set(pin.count, forKey: Key.pinLength)
        clearFailures()
        sessionUnlocked = true
        return true
    }

    /// Removes the PIN, which switches every lock off. Callers gate this behind the current PIN.
    /// The PIN as typed, kept only so it can go sealed to this person's other devices (`key|pin|parental`).
    private static let plainName = "parental.pin.plain"
    /// Bumped on every PIN change, so the sealed sync notices one.
    private(set) var pinChanges = 0
    var sharedPin: String? {
        _ = pinChanges
        return hasPin ? Keychain.get(Self.plainName) : nil
    }

    /// A PIN set or taken away on another device. It locks this one too, without opening any gate here.
    func adoptPin(_ pin: String?) {
        if let pin {
            guard Self.isValidPin(pin), pin != sharedPin, let record = Self.record(for: pin), ParentalKeychain.write(record) else { return }
            Keychain.set(pin, for: Self.plainName)
            pinChanges += 1
            hasPin = true
            pinLength = pin.count
            d.set(pin.count, forKey: Key.pinLength)
            clearFailures()
        } else if hasPin {
            removePin()
        }
    }

    func removePin() {
        ParentalKeychain.delete()
        Keychain.set(nil, for: Self.plainName)
        hasPin = false
        isAppLocked = false
        biometricsEnabled = false
        clearFailures()
    }

    /// Seconds left before another attempt is allowed, or nil.
    var cooldownRemaining: Int? {
        guard let until = blockedUntil else { return nil }
        let left = until.timeIntervalSinceNow
        return left > 0 ? Int(left.rounded(.up)) : nil
    }

    /// Checks a PIN. On success every gate (and the app lock) opens until the app next leaves the foreground.
    func unlock(pin: String) -> Bool {
        guard hasPin else { didUnlock(); return true }
        guard cooldownRemaining == nil else { return false }
        guard let record = ParentalKeychain.read() else { return false }
        if Self.matches(pin, record: record) {
            didUnlock()
            return true
        }
        failedAttempts += 1
        d.set(failedAttempts, forKey: Key.failures)
        if failedAttempts >= Self.maxAttempts {
            let until = Date().addingTimeInterval(Self.cooldown)
            blockedUntil = until
            d.set(until, forKey: Key.blockedUntil)
            failedAttempts = 0
            d.set(0, forKey: Key.failures)
        }
        return false
    }

    private func didUnlock() {
        clearFailures()
        sessionUnlocked = true
        isAppLocked = false
    }

    private func clearFailures() {
        failedAttempts = 0
        blockedUntil = nil
        d.removeObject(forKey: Key.failures)
        d.removeObject(forKey: Key.blockedUntil)
    }

    /// "salt:hash" for a PIN, the only form one is ever saved in. Profiles use it for theirs too.
    static func record(for pin: String) -> String? {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard status == errSecSuccess else { return nil }
        return salt.base64EncodedString() + ":" + hash(pin, salt: salt).base64EncodedString()
    }

    static func matches(_ pin: String, record: String) -> Bool {
        let parts = record.split(separator: ":").map(String.init)
        guard parts.count == 2, let salt = Data(base64Encoded: parts[0]), let stored = Data(base64Encoded: parts[1]) else { return false }
        let candidate = hash(pin, salt: salt)
        // Constant-time compare.
        var diff: UInt8 = candidate.count == stored.count ? 0 : 1
        for (a, b) in zip(candidate, stored) { diff |= a ^ b }
        return diff == 0
    }

    /// PBKDF-style stretch: 30 000 rounds of SHA-256 over salt + PIN. A short numeric PIN can't be made strong,
    /// but this keeps a lifted Keychain item from being reversed instantly.
    private static func hash(_ pin: String, salt: Data) -> Data {
        var digest = Data(SHA256.hash(data: salt + Data(pin.utf8)))
        for _ in 0..<30_000 { digest = Data(SHA256.hash(data: digest + salt)) }
        return digest
    }

    // MARK: Biometrics

    enum Biometry { case none, faceID, touchID, opticID }

    /// What this device can offer, whether or not the option is on.
    var availableBiometry: Biometry {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .none }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .none
        }
    }

    var biometryName: String {
        switch availableBiometry {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .none: "Biometrics"
        }
    }

    var biometrySymbol: String {
        switch availableBiometry {
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "faceid"
        }
    }

    var canUseBiometrics: Bool { hasPin && biometricsEnabled && availableBiometry != .none }

    /// Prompts for Face ID / Touch ID. Opens the gates on success.
    @discardableResult
    func unlockWithBiometrics(reason: String) async -> Bool {
        guard canUseBiometrics else { return false }
        let context = LAContext()
        context.localizedFallbackTitle = "Enter PIN"
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
        if ok { didUnlock() }
        return ok
    }

    /// Runs a biometric check without touching lock state (used to confirm before switching the option on).
    func confirmBiometrics(reason: String) async -> Bool {
        let context = LAContext()
        return (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
    }

    // MARK: App lifecycle

    /// Call when the scene goes to the background: closes the gates and re-arms the app lock.
    func appDidEnterBackground() {
        sessionUnlocked = false
        if locksOnLaunch { isAppLocked = true }
    }

    /// Locks right now ("Lock now" in settings).
    func lockNow() {
        guard hasPin else { return }
        sessionUnlocked = false
        if lockOnLaunchEnabled { isAppLocked = true }
    }
}

/// One Keychain item holding "salt:hash" for the parental PIN. Device-only, never synced.
private enum ParentalKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.harbor.parental",
        kSecAttrAccount as String: "pin",
    ]

    static func write(_ value: String) -> Bool {
        let update: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query
        add.merge(update) { _, new in new }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
