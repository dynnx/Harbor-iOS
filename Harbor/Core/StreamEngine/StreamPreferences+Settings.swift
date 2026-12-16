import Foundation

extension StreamPreferences {
    /// Snapshot the user's stream settings. Main-actor only because `AppSettings` is; the returned
    /// value is a plain struct that can be handed to a background task.
    @MainActor
    static func from(_ s: AppSettings) -> StreamPreferences {
        let cap: Resolution?
        switch s.qualityCap {
        case .any: cap = nil
        case .uhd: cap = .uhd
        case .p1080: cap = .p1080
        case .p720: cap = .p720
        }
        var prefs = StreamPreferences(
            preferredLanguages: s.preferredLanguages,
            strict: s.strictTrust,
            allowCam: !s.hideCamRips,
            maxResolution: cap,
            maxSizeBytes: s.maxSizeGB > 0 ? Int64(s.maxSizeGB * 1_073_741_824) : nil,
            respectAddonOrder: s.respectAddonOrder,
            preferHDR: s.preferHDR,
            allowSeasonPacks: s.allowSeasonPacks
        )
        prefs.minResolution = s.minQuality == "p1080" ? .p1080 : s.minQuality == "p720" ? .p720 : nil
        prefs.requirePreferredLanguage = s.requirePreferredLanguage
        prefs.cachedOnly = s.cachedOnly
        prefs.bandwidthMbps = s.bandwidthMbps > 0 ? s.bandwidthMbps : nil
        prefs.customFilter = s.streamFilters.first { $0.id == s.activeStreamFilter }
        return prefs
    }
}
