import Foundation

/// Stream extensions from other apps, asked beside the addons.
@MainActor
enum ForeignStreams {
    /// A title as the stream list asks about it.
    struct Title: Sendable {
        var meta: MetaItem
        var video: Video?
        /// Every id it goes by there, the one the addons are asked with first.
        var ids: [String]

        /// An anime entry without episodes is a film.
        var isSeries: Bool { video?.episode != nil || meta.isSeries && (meta.type != "anime" || meta.videos?.isEmpty == false) }
    }
    struct Job: Sendable {
        var entry: ForeignEntry
        var addonId: String
        var plugin: ForeignPlugin
        /// What the stream list knows it as.
        var addon: Addon
    }

    /// Whether any extension could bring streams, whatever the title.
    static var hasAny: Bool { !OfflineMode.shared.isOn && !ForeignAddons.shared.usable(.streams).isEmpty }

    /// The extensions worth asking about this title.
    static func jobs(_ title: Title) -> [Job] {
        guard !OfflineMode.shared.isOn else { return [] }
        let store = ForeignAddons.shared
        return store.usable(.streams).filter { a in
            if a.entry.animeOnly || a.entry.format.hasPrefix("seanime-") { return ForeignMatch.mayBeAnime(title) && !ParentalStore.shared.hidesAnime }
            return a.entry.types.isEmpty || a.entry.types.contains(title.isSeries ? "series" : "movie")
        }.map { a in
            Job(entry: a.entry, addonId: a.id, plugin: store.plugin(a),
                addon: Addon(transportUrl: "harbor-extension://" + a.id,
                             manifest: AddonManifest(id: "foreign." + a.id, version: a.entry.version, name: a.entry.name, logo: a.entry.icon, types: a.entry.types)))
        }
    }

    /// `about` is shared by every extension asked about the title, and its time counts towards `limit`.
    nonisolated static func ask(_ job: Job, about: Task<ForeignRequest, Never>, title: Title, priority: Int, limit: TimeInterval) async -> AddonStreamBatch {
        let start = Date()
        let request = await about.value
        guard !Task.isCancelled, request.suits(job.entry) else { return AddonStreamBatch(addon: job.addon, streams: [], error: nil) }
        let left = max(min(5, limit), limit - Date().timeIntervalSince(start))
        do {
            let late = ForeignError(message: "took too long", timedOut: true)
            let rows = try await within(left + 1, late) { try await job.plugin.streams(request, limit: left, web: ForeignAddons.web(job.entry)) }
            await ForeignAddons.shared.record(job.addonId, nil)
            let streams = rows.enumerated().map { i, s in
                var out = ForeignMatch.stream(s, request, season: title.video?.season, episode: title.video?.episode)
                out.addonId = job.addon.manifest.id
                out.addonName = job.addon.manifest.name
                out.addonPriority = priority
                out.addonReturnIdx = i
                return out
            }
            return AddonStreamBatch(addon: job.addon, streams: streams, error: nil)
        } catch {
            if Task.isCancelled || error is CancellationError { return AddonStreamBatch(addon: job.addon, streams: [], error: nil) }
            await ForeignAddons.shared.record(job.addonId, error)
            return AddonStreamBatch(addon: job.addon, streams: [], error: error.localizedDescription)
        }
    }

    /// `work`, or `failure` when it takes longer. What is late is cancelled and not waited for.
    nonisolated static func within<T: Sendable>(_ seconds: TimeInterval, _ failure: Error, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task { try await work() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                let once = Once()
                let clock = Task {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled, once.claim() else { return }
                    task.cancel()
                    c.resume(throwing: failure)
                }
                Task {
                    let result = await task.result
                    clock.cancel()
                    if once.claim() { c.resume(with: result) }
                }
            }
        } onCancel: { task.cancel() }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool { lock.withLock { defer { used = true }; return !used } }
    }

    /// What every extension is told about a title.
    static func request(_ title: Title) async -> ForeignRequest {
        let key = TMDB.key
        let known = ForeignMatch.request(title)
        let late = CancellationError()
        var r = known
        if ForeignMatch.mayBeAnime(title), let found = try? await within(8, late, { await AnimeEntryLookup.shared.fill(known, title) }) { r = found }
        if r.tmdbId == nil, let imdb = r.imdbId, !key.isEmpty {
            let series = r.isSeries
            r.tmdbId = (try? await within(5, late) { await TMDB.tmdbId(imdb: imdb, series: series, key: key) }) ?? nil
        }
        return r
    }
}

/// Between the app's titles and streams and those of the extensions. Nothing here touches the network.
enum ForeignMatch {
    static func mayBeAnime(_ t: ForeignStreams.Title) -> Bool {
        let genres = (t.meta.genres ?? []).map { $0.lowercased() }
        return t.meta.type == "anime" || t.ids.contains(where: AddonStore.isAnimeId) || AddonStore.isAnimeId(t.meta.id) || genres.isEmpty || genres.contains { $0.contains("anim") }
    }
    static func request(_ t: ForeignStreams.Title) -> ForeignRequest {
        var r = ForeignRequest(isSeries: t.isSeries, ids: t.ids, title: t.meta.name, year: t.meta.yearInt, season: t.video?.season, episode: t.video?.episode)
        r.imdbId = t.meta.imdb ?? t.ids.first { $0.hasPrefix("tt") }.map { String($0.prefix { $0 != ":" }) }
        if let id = ([t.meta.id] + t.ids).first(where: { $0.hasPrefix("tmdb:") }) { r.tmdbId = id.split(separator: ":").dropFirst().lazy.compactMap { Int($0) }.first }
        return r
    }

    /// The row as an addon would have sent it.
    static func stream(_ s: ForeignStream, _ about: ForeignRequest, season: Int?, episode: Int?) -> AddonStream {
        // The list compares with the numbers the title page uses, which for an anime count from the entry's start.
        var named = about
        named.season = season
        named.episode = episode
        let facts = [s.quality, s.language, s.provider, s.isBatch ? "Batch" : nil, s.seeders.map { "👤 \($0)" },
                     s.bytes.map { String(format: "💾 %.2f GB", Double($0) / 1_073_741_824) }].compactMap { $0 }
        var out = AddonStream(name: s.name.nilIfEmpty, title: s.title,
                              description: [s.description, facts.isEmpty ? nil : facts.joined(separator: " ")].compactMap { $0 }.joined(separator: "\n").nilIfEmpty,
                              url: s.url, infoHash: s.infoHash, fileIdx: s.fileIndex)
        if !s.trackers.isEmpty { out.sources = s.trackers }
        var hints = StreamBehaviorHints()
        hints.bingeGroup = s.bingeGroup
        hints.filename = s.isBatch ? s.filename : s.fileName(for: named)
        // A pack's size says nothing about the one file that plays.
        hints.videoSize = s.isBatch ? nil : s.bytes
        hints.requestHeaders = s.headers.isEmpty ? nil : s.headers
        out.behaviorHints = hints
        if !s.subtitles.isEmpty {
            out.subtitles = s.subtitles.map { t in
                let code = t.language.map { $0.count <= 3 ? $0 : $0.contains("-") && $0.count <= 7 ? String($0.prefix { $0 != "-" }) : "" }
                return SubtitleTrack(id: t.id ?? t.url, url: t.url, lang: code?.nilIfEmpty ?? ForeignMatch.languageCode(t.language) ?? "und", label: code?.isEmpty == true ? t.language : nil)
            }
        }
        return out
    }

    /// "English (CC)" → "en".
    static func languageCode(_ name: String?) -> String? {
        guard let word = name?.lowercased().split(whereSeparator: { !$0.isLetter }).first else { return nil }
        return names[String(word)]
    }
    private static let names: [String: String] = {
        let english = Locale(identifier: "en")
        return Dictionary(Set(LanguageNames.iso3to2.values).compactMap { code in english.localizedString(forLanguageCode: code).map { ($0.lowercased(), code) } }, uniquingKeysWith: { a, _ in a })
    }()
}
