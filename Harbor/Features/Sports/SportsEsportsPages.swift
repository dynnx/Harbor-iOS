import Charts
import SwiftUI

// MARK: - Match

/// One series: where to watch it, each map's video, League stats, and how both teams have been doing.
struct SportsEsportsMatchView: View {
    let match: SportsEsportsMatch
    @State private var board = SportsBoardStore.shared
    @State private var store = SportsEsportsStore.shared
    @State private var details: SportsEsportsDetails?
    @State private var stats: [String: SportsLoLGame] = [:]
    @State private var chosen: String?
    @State private var video: SportsWebVideo?
    @State private var revealed = false

    /// The store's copy keeps refreshing; the pushed value is the fallback once it drops off the feed.
    private var shown: SportsEsportsMatch {
        board.esports[match.title]?.matches.first { $0.id == match.id } ?? store.seasons[match.title]?.first { $0.id == match.id } ?? match
    }
    private var spoils: Bool { revealed || !SportsSettings.shared.hidesScores }

    var body: some View {
        let m = shown
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.on ? 28 : 24) {
                if Studio.on { studioHeader(m); studioWatch(m) } else { header(m); watch(m) }
                if !spoils, m.state != .upcoming {
                    Button("Show the score", systemImage: "eye") { revealed = true }.buttonStyle(GlassPillStyle()).frame(maxWidth: .infinity)
                } else {
                    if let details, !details.games.isEmpty, m.state != .upcoming { games(m, details.games) }
                    if !stats.isEmpty { lolStats(m) }
                }
                teams(m)
                meetings(m)
                if let url = URL(string: m.sourceURL) {
                    Button("From \(m.title.sourceName)") { video = .init(url: url) }.font(.system(size: 13)).tint(Color.inkMuted).padding(.horizontal, Spacing.page)
                }
            }
            .padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(m.title.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { Menu("More", systemImage: "ellipsis") { SportsEsportsMenu(match: m) } }
        .sportsWebPlayer($video)
        .task { await load() }
        .task {
            while !Task.isCancelled, shown.state != .recent {
                try? await Task.sleep(for: SportsBoardStore.esportsInterval)
                await board.refreshEsports()
                await refreshDetails()
            }
        }
    }

    private func load() async {
        async let ranking: Void = store.loadRanking(match.title)
        async let channels: Void = store.refreshChannels()
        await refreshDetails()
        _ = await (ranking, channels)
        await store.loadSeason(match.title)
    }

    private func refreshDetails() async {
        if let fresh = await SportsEsportsClient.details(shown) { details = fresh }
        guard match.title == .lol else { return }
        for game in details?.games ?? [] where game.state == "completed" || game.state == "inProgress" {
            if stats[game.id]?.state == "finished" { continue }
            if let one = await SportsEsportsClient.lolGame(game) { stats[game.id] = one }
        }
    }

    private func studioHeader(_ m: SportsEsportsMatch) -> some View {
        VStack(spacing: 16) {
            Text(m.eventName.isEmpty ? m.title.name : m.eventName).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).multilineTextAlignment(.center)
            HStack(alignment: .top, spacing: 6) {
                if let first = m.teams.first { side(first, m) }
                VStack(spacing: 8) {
                    if m.state != .upcoming, m.teams.count > 1, let a = m.teams[0].score, let b = m.teams[1].score {
                        Text(spoils ? "\(a)–\(b)" : "•–•").font(.studio(40, .semibold)).monospacedDigit().contentTransition(.numericText()).animation(.studioBase, value: a + b)
                    } else { Text("vs").font(.studio(22, .semibold)) }
                    if m.state == .live { SportsLivePill() }
                }
                .foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.5).frame(minWidth: 100).padding(.top, 8)
                if m.teams.count > 1 { side(m.teams[1], m) }
            }
            Text(info(m, separator: ", ")).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
        }
        .padding(.horizontal, Spacing.page).padding(.top, 16).frame(maxWidth: .infinity)
    }

    private func header(_ m: SportsEsportsMatch) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                Text(m.eventName.isEmpty ? m.title.name : m.eventName).foregroundStyle(Color.ink)
                if m.state == .live { Text("LIVE").font(.system(size: 11, weight: .sportsHeavy)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(Color.danger, in: Capsule()) }
            }
            .font(.system(size: 14, weight: .semibold))
            HStack(alignment: .top, spacing: 6) {
                if let first = m.teams.first { side(first, m) }
                Group {
                    if m.state != .upcoming, m.teams.count > 1, let a = m.teams[0].score, let b = m.teams[1].score {
                        Text(spoils ? "\(a) : \(b)" : "• : •").font(.system(size: 44, weight: .sportsHeavy)).monospacedDigit().foregroundStyle(Color.ink)
                    } else { Text("vs").font(.display(26)).foregroundStyle(Color.inkMuted) }
                }
                .lineLimit(1).minimumScaleFactor(0.5).frame(minWidth: 92).padding(.top, 16)
                if m.teams.count > 1 { side(m.teams[1], m) }
            }
            Text(info(m)).font(.system(size: 13)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
        }
        .padding(.horizontal, Spacing.page).padding(.top, 22).padding(.bottom, 8).frame(maxWidth: .infinity)
        .background {
            ZStack {
                SportsEsportsArt(title: m.title).opacity(0.4)
                LinearGradient(colors: [Color.canvas.opacity(0.35), Color.canvas], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private func side(_ team: SportsEsportsTeam, _ m: SportsEsportsMatch) -> some View {
        let club = store.filled(team.club(m.title)), row = store.rankings[m.title]?.row(for: club)
        return VStack(spacing: 7) {
            SportsLogo(url: club.logoURL, name: team.name, size: Studio.on ? 60 : 72)
            Text(team.isDecided ? team.name : "To be decided").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            if team.winner == true, m.state == .recent, spoils { Label("Winner", systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Studio.on ? Color.inkMuted : Color.accent) }
            else if let row { Text("#\(row.rank) in the world").font(.system(size: 12)).foregroundStyle(Color.inkMuted) }
        }
        .frame(maxWidth: .infinity)
    }

    private func info(_ m: SportsEsportsMatch, separator: String = " · ") -> String {
        var parts: [String] = m.start > Date(timeIntervalSince1970: 0) ? [m.start.formatted(date: .abbreviated, time: .shortened)] : []
        if !m.stage.isEmpty { parts.append(m.stage) }
        if let bestOf = m.bestOf { parts.append("Best of \(bestOf)") }
        if m.title == .dota2, m.state != .upcoming { parts.append("Score is kills") }
        return parts.joined(separator: separator)
    }

    // MARK: Watch

    /// Every way to watch this match, best first.
    private func ways(_ m: SportsEsportsMatch) -> [(name: String, play: () -> Void)] {
        guard m.state != .recent else {
            guard let first = details?.games.first(where: { $0.video != nil })?.video else { return [] }
            return [("Watch replay", { video = .youtube(first, title: m.teams.map(\.name).joined(separator: " vs ")) })]
        }
        if m.streams.isEmpty, let channel = SportsTwitch.channel(for: m) {
            let onAir = store.liveChannels?.contains(channel.login) == true
            return [(onAir ? "Watch live on Twitch" : "\(channel.name) on Twitch", { video = .twitch(channel) }), ("Open in the Twitch app", { openTwitchApp(channel) })]
        }
        return m.streams.prefix(4).compactMap { stream in
            guard let url = URL(string: stream.url) else { return nil }
            let site = stream.platform == .twitch ? "Twitch" : stream.platform == .kick ? "Kick" : "YouTube"
            return (stream.title.isEmpty ? "Watch on \(site)" : "\(site), \(stream.title)", { video = .init(url: url) })
        }
    }

    /// One white button; the other streams are behind its arrow.
    @ViewBuilder
    private func studioWatch(_ m: SportsEsportsMatch) -> some View {
        let all = ways(m), channel = SportsTwitch.channel(for: m)
        let onAir = channel.map { store.liveChannels?.contains($0.login) == true } ?? false
        if !all.isEmpty || m.state != .recent {
            VStack(spacing: 12) {
                if let first = all.first {
                    if all.count == 1 { StudioSplitButton(title: first.name, fill: true, action: first.play) } else {
                        StudioSplitButton(title: first.name, fill: true, action: first.play) {
                            ForEach(Array(all.enumerated()), id: \.offset) { _, way in Button(way.name, action: way.play) }
                        }
                    }
                }
                if m.state != .recent {
                    Text(note(m, channel: channel, onAir: onAir)).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                if m.state == .upcoming, m.start > Date() {
                    let on = SportsReminders.shared.isSet(m)
                    Button(on ? "Reminder set" : "Remind me", systemImage: on ? "bell.fill" : "bell") { Task { await SportsReminders.shared.toggle(m) } }.buttonStyle(.studio(.secondary))
                }
            }
            .frame(maxWidth: .infinity).padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder
    private func watch(_ m: SportsEsportsMatch) -> some View {
        let channel = SportsTwitch.channel(for: m), onAir = channel.map { store.liveChannels?.contains($0.login) == true } ?? false
        VStack(alignment: .leading, spacing: 10) {
            if m.state != .recent {
                if m.streams.isEmpty, let channel {
                    big(onAir ? "Watch live on Twitch" : "\(channel.name) on Twitch") { video = .twitch(channel) }
                    Button("Open in the Twitch app") { openTwitchApp(channel) }.font(.system(size: 13, weight: .semibold)).tint(Color.accent).frame(maxWidth: .infinity, minHeight: 32)
                }
                ForEach(m.streams.prefix(4), id: \.url) { stream in
                    if let url = URL(string: stream.url) {
                        big("\(stream.platform == .twitch ? "Twitch" : stream.platform == .kick ? "Kick" : "YouTube")\(stream.title.isEmpty ? "" : " · \(stream.title)")") { video = .init(url: url) }
                    }
                }
                Text(note(m, channel: channel, onAir: onAir)).font(.system(size: 12.5)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                if m.state == .upcoming, m.start > Date() {
                    let on = SportsReminders.shared.isSet(m)
                    Button(on ? "Reminder set" : "Remind me", systemImage: on ? "bell.fill" : "bell") { Task { await SportsReminders.shared.toggle(m) } }.buttonStyle(GlassPillStyle())
                }
            } else if let first = details?.games.first(where: { $0.video != nil })?.video {
                big("Watch replay") { video = .youtube(first, title: m.teams.map(\.name).joined(separator: " vs ")) }
            }
        }
        .padding(.horizontal, Spacing.page)
    }

    private func big(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(name, systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity) }.buttonStyle(PrimaryPillStyle())
    }

    private func note(_ m: SportsEsportsMatch, channel: SportsTwitchChannel?, onAir: Bool) -> String {
        if !m.streams.isEmpty { return "The publisher's streams for this match." }
        guard let channel else { return "The organiser hasn't listed an official stream for this match." }
        if onAir { return "\(channel.name) is on air now." }
        return m.state == .live ? "\(channel.name) isn't on air right now, so this one may be on another channel." : "The official channel for this event. It goes live around match time."
    }

    private func games(_ m: SportsEsportsMatch, _ games: [SportsEsportsGame]) -> some View {
        VStack(alignment: .leading, spacing: SportsGap.heading) {
            SportsEsportsHeading(title: "\(m.title.gameWord)s", note: games.contains { $0.video != nil } ? "Each opens the video where it starts" : nil)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SportsGap.rail) {
                    ForEach(games) { game in
                        Button { if let v = game.video { video = .youtube(v, title: "\(m.teams.map(\.name).joined(separator: " vs ")) · \(m.title.gameWord) \(game.number)") } } label: {
                            if Studio.on { studioGame(m, game) } else { RemoteImage(url: game.video.flatMap { URL(string: "https://i.ytimg.com/vi/\($0.youtubeID)/hqdefault.jpg") }, maxPoints: 220) { Color.elevated }
                                .frame(width: 190, height: 107)
                                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom) }
                                .overlay(alignment: .bottomLeading) {
                                    HStack(spacing: 6) {
                                        if game.video != nil { Image(systemName: "play.fill").font(.system(size: 11)) }
                                        Text("\(m.title.gameWord) \(game.number)")
                                        Spacer()
                                        if game.state == "inProgress" { Text("LIVE").foregroundStyle(Color.danger) } else if game.video == nil { Text(game.state == "completed" ? "No video yet" : "Not played yet").font(.system(size: 11)).opacity(0.7) }
                                    }
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(10)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)) }
                        }
                        .buttonStyle(.pressScale).disabled(game.video == nil)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    private func studioGame(_ m: SportsEsportsMatch, _ game: SportsEsportsGame) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.surface
                .overlay { RemoteImage(url: game.video.flatMap { URL(string: "https://i.ytimg.com/vi/\($0.youtubeID)/hqdefault.jpg") }, maxPoints: 260) { Color.surface } }
                .frame(width: 220, height: 124)
                .overlay(alignment: .topLeading) { if game.state == "inProgress" { SportsLivePill().padding(9) } }
                .overlay(alignment: .bottomTrailing) { if game.video != nil { StudioArtPill(text: "Play", symbol: "play.fill").padding(9) } }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 6) {
                Text("\(m.title.gameWord) \(game.number)").font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink)
                Spacer(minLength: 4)
                if game.video == nil, game.state != "inProgress" { Text(game.state == "completed" ? "No video yet" : "Not played yet").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle) }
            }
        }
        .frame(width: 220)
    }

    // MARK: League game stats

    private func lolStats(_ m: SportsEsportsMatch) -> some View {
        let list = (details?.games ?? []).filter { stats[$0.id] != nil }
        let game = list.first { $0.id == chosen } ?? list.last
        return VStack(alignment: .leading, spacing: SportsGap.heading) {
            SportsEsportsHeading(title: "Game stats", note: "From Riot, about a minute behind")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(list) { g in Chip(title: "Game \(g.number)", isSelected: g.id == game?.id) { chosen = g.id } } }.padding(.horizontal, Spacing.page)
            }
            if let game, let data = stats[game.id] {
                SportsLoLSide(game: data, side: data.blue, name: name(data.blue, m), other: data.red.gold)
                SportsLoLSide(game: data, side: data.red, name: name(data.red, m), other: data.blue.gold)
            }
        }
    }

    private func name(_ side: SportsLoLGame.Side, _ m: SportsEsportsMatch) -> String { details?.teams.first { $0.id == side.teamID }?.name ?? m.teams.first?.name ?? "" }

    // MARK: Teams

    @ViewBuilder
    private func teams(_ m: SportsEsportsMatch) -> some View {
        let clubs = m.teams.filter(\.isDecided).map { store.filled($0.club(m.title)) }
        if !clubs.isEmpty {
            VStack(alignment: .leading, spacing: SportsGap.heading) {
                SportsEsportsHeading(title: "The teams")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SportsGap.rail) { ForEach(clubs) { SportsEsportsTeamTile(club: $0) } }.padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
                ForEach(clubs) { club in
                    let on = store.follows(club)
                    Button { store.toggle(club); Haptics.success() } label: { Label(on ? "Following \(club.name)" : "Follow \(club.name)", systemImage: on ? "star.fill" : "star").frame(maxWidth: .infinity) }
                        .buttonStyle(GlassPillStyle()).padding(.horizontal, Spacing.page)
                }
            }
        }
    }

    @ViewBuilder
    private func meetings(_ m: SportsEsportsMatch) -> some View {
        let clubs = m.teams.filter(\.isDecided).map { $0.club(m.title) }
        if clubs.count == 2 {
            let past = store.recent(m.title).filter { $0.id != m.id && $0.involves(clubs[0]) && $0.involves(clubs[1]) }
            if !past.isEmpty { SportsEsportsRail(name: "Past meetings", note: "This season", matches: past) }
        }
    }
}

/// One side of a League game: totals, then each player's champion and score line.
struct SportsLoLSide: View {
    let game: SportsLoLGame
    let side: SportsLoLGame.Side
    let name: String
    let other: Int

    var body: some View {
        SportsBlock {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.system(size: 17, weight: .sportsBold)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer()
                Text("\(side.kills)").font(.system(size: 26, weight: .sportsHeavy)).monospacedDigit().foregroundStyle(Color.ink)
                Text("kills").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
            }
            HStack {
                fact("Gold", "\(String(format: "%.1f", Double(side.gold) / 1000))k", better: side.gold > other)
                fact("Towers", "\(side.towers)"); fact("Dragons", "\(side.dragons.count)"); fact("Barons", "\(side.barons)")
            }
            ForEach(side.players) { p in
                HStack(spacing: 10) {
                    RemoteImage(url: game.icon(p.champion), maxPoints: 44) { Color.raised }.frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                        Text("\(p.champion.replacingOccurrences(of: "(?<=[a-z])(?=[A-Z])", with: " ", options: .regularExpression)) · level \(p.level)").font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(p.kills)/\(p.deaths)/\(p.assists)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                    Text("\(p.creeps) CS").font(.system(size: 12)).foregroundStyle(Color.inkMuted).frame(width: 54, alignment: .trailing)
                }
                .monospacedDigit().accessibilityElement(children: .combine)
            }
        }
    }

    private func fact(_ label: String, _ value: String, better: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 16, weight: .sportsBold)).monospacedDigit().foregroundStyle(better ? Color.accent : Color.ink)
            Text(label).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Team

struct SportsEsportsTeamView: View {
    let club: SportsEsportsClub
    @State private var store = SportsEsportsStore.shared
    @State private var players: [SportsEsportsPlayer] = []
    @State private var dota: [SportsEsportsMatch] = []
    @State private var loaded = false

    var body: some View {
        let team = store.filled(club), row = store.rankings[club.title]?.row(for: club), hidden = SportsSettings.shared.hidesScores
        let coming = store.matches(club.title).filter { $0.involves(club) && $0.state != .recent }.sorted { $0.start < $1.start }
        let results = club.title == .dota2 ? dota : store.results(for: club)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Studio.on ? 28 : 24) {
                if Studio.on { studioHeader(team, row, hidden ? [] : results) } else { header(team, row, hidden ? [] : results) }
                if !coming.isEmpty { SportsEsportsRail(name: "Next matches", matches: coming) }
                if !players.isEmpty { roster } else if let names = row?.roster, !names.isEmpty {
                    SportsBlock(title: "Roster") { Text(names.joined(separator: " · ")).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink) }
                }
                if !results.isEmpty { SportsEsportsRail(name: "Results", note: club.title == .dota2 ? "Scores are kills" : "This season", matches: Array(results.prefix(40))) }
                if let row, row.history.count > 2 { trend(row) }
                if let row, !row.finishes.isEmpty, !hidden { finishes(row) }
                if loaded, coming.isEmpty, results.isEmpty { Text("No matches published for \(team.name) right now.").font(.system(size: 14)).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page) }
            }
            .padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(team.name).navigationBarTitleDisplayMode(.inline)
        .task {
            await store.loadRanking(club.title)
            async let people = SportsEsportsClient.roster(await withID())
            async let games = SportsEsportsClient.dotaResults(store.filled(club))
            players = await people; dota = await games
            await store.loadSeason(club.title)
            if players.isEmpty { players = await SportsEsportsClient.roster(await withID()) }
            loaded = true
        }
    }

    /// Schedules leave out team ids; a match page has them.
    private func withID() async -> SportsEsportsClub {
        var team = store.filled(club)
        if team.teamID.isEmpty, club.title.isRiot, let match = store.matches(club.title).first(where: { $0.involves(club) }), let details = await SportsEsportsClient.details(match) {
            team.teamID = details.teams.first { SportsEsportsClub.key($0.name) == club.key }?.id ?? ""
        }
        return team
    }

    private func studioHeader(_ team: SportsEsportsClub, _ row: SportsEsportsRanking.Row?, _ results: [SportsEsportsMatch]) -> some View {
        let on = store.follows(club)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                SportsLogo(url: team.logoURL, name: team.name, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(team.name).font(.studio(Studio.titleSize, .semibold)).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                    Text([club.title.name, team.region].filter { !$0.isEmpty }.joined(separator: ", ")).font(.studio(Studio.labelSize)).foregroundStyle(Color.inkMuted)
                }
                Spacer(minLength: 0)
            }
            if let row {
                HStack(spacing: 0) {
                    fact("World rank", "#\(row.rank)"); fact("Points", row.points.formatted())
                    if let w = row.wins, let l = row.losses { fact(club.title == .dota2 ? "All time" : "Season", "\(w)–\(l)") }
                }
            }
            if !results.isEmpty { SportsEsportsForm(club: club, results: Array(results.prefix(8))) }
            HStack(spacing: 10) {
                Button { store.toggle(team); Haptics.success() } label: { Label(on ? "Following" : "Follow", systemImage: on ? "star.fill" : "star").frame(maxWidth: .infinity) }.buttonStyle(.studio(on ? .secondary : .primary, fill: true))
                NavigationLink(value: SportsRoute.esportsRanking(club.title)) { Label("Rankings", systemImage: "list.number").frame(maxWidth: .infinity) }.buttonStyle(.studio(.secondary, fill: true))
            }
        }
        .padding(.horizontal, Spacing.page).padding(.top, 12)
    }

    private func header(_ team: SportsEsportsClub, _ row: SportsEsportsRanking.Row?, _ results: [SportsEsportsMatch]) -> some View {
        let on = store.follows(club)
        return VStack(spacing: 14) {
            SportsLogo(url: team.logoURL, name: team.name, size: 104)
            VStack(spacing: 3) {
                Text(team.name).font(.display(28, weight: .semibold)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                Text([club.title.name, team.region].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 14, weight: .semibold)).foregroundStyle(club.title.accent)
            }
            if let row {
                HStack(spacing: 0) {
                    fact("World rank", "#\(row.rank)"); fact("Points", row.points.formatted())
                    if let w = row.wins, let l = row.losses { fact(club.title == .dota2 ? "All time" : "Season", "\(w)–\(l)") }
                }
            }
            if !results.isEmpty { SportsEsportsForm(club: club, results: Array(results.prefix(8))) }
            HStack(spacing: 10) {
                Button { store.toggle(team); Haptics.success() } label: { Label(on ? "Following" : "Follow", systemImage: on ? "star.fill" : "star").frame(maxWidth: .infinity) }.buttonStyle(PrimaryPillStyle())
                NavigationLink(value: SportsRoute.esportsRanking(club.title)) { Label("Rankings", systemImage: "list.number").frame(maxWidth: .infinity) }.buttonStyle(GlassPillStyle())
            }
        }
        .padding(.horizontal, Spacing.page).padding(.top, 20).frame(maxWidth: .infinity)
        .background { LinearGradient(colors: [(SportsRGB(hex: club.title.accentHex)?.backdrop.color ?? Color.raised).opacity(0.6), .clear], startPoint: .top, endPoint: .bottom) }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: Studio.on ? .leading : .center, spacing: 2) {
            Text(value).font(.system(size: 19, weight: .sportsBold)).monospacedDigit().foregroundStyle(Color.ink)
            Text(label).font(.system(size: 12)).foregroundStyle(Color.inkMuted)
        }
        .frame(maxWidth: .infinity, alignment: Studio.on ? .leading : .center).accessibilityElement(children: .combine)
    }

    private var roster: some View {
        VStack(alignment: .leading, spacing: SportsGap.heading) {
            SportsEsportsHeading(title: "Roster")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SportsGap.rail) {
                    ForEach(players) { p in
                        VStack(spacing: 4) {
                            RemoteImage(url: p.imageURL, contentMode: .fit, maxPoints: 130) { Image(systemName: "person.fill").font(.system(size: 40)).foregroundStyle(Color.inkSubtle) }.frame(width: 104, height: 92)
                            Text(p.name).font(.system(size: 14, weight: .sportsBold)).foregroundStyle(Color.ink).minimumScaleFactor(0.7)
                            Text([p.realName, p.role.capitalized].first { !$0.isEmpty } ?? " ").font(.system(size: 11.5)).foregroundStyle(Color.inkMuted)
                        }
                        .lineLimit(1).padding(10).frame(width: 124).sportsCard().accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }

    private func trend(_ row: SportsEsportsRanking.Row) -> some View {
        SportsBlock(title: "Ranking points", note: store.rankings[club.title]?.source) {
            Chart(row.history, id: \.date) { point in
                LineMark(x: .value("Date", point.date), y: .value("Points", point.points)).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: Studio.on ? 2 : 3, lineCap: .round))
            }
            .foregroundStyle(Studio.on ? Color.ink : club.title.accent)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine(); AxisValueLabel() } }
            .frame(height: 160)
        }
    }

    private func finishes(_ row: SportsEsportsRanking.Row) -> some View {
        SportsBlock(title: "Events this year") {
            ForEach(row.finishes) { finish in
                HStack(spacing: 12) {
                    Text(Self.ordinal(finish.place)).font(.system(size: 19, weight: .sportsHeavy)).foregroundStyle(finish.place == 1 ? Color.accent : Color.ink).frame(width: 54, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(finish.event).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Color.ink)
                        Text("of \(finish.teams) · \(finish.wins) won, \(finish.losses) lost").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .ordinal
        return f.string(from: n as NSNumber) ?? "\(n)"
    }
}

// MARK: - Ranking

private struct SportsEsportsTitleChips: View {
    @Binding var title: SportsEsportsTitle
    var every = false
    /// The games the viewer picked, plus the one open now. The team picker offers every game.
    private var titles: [SportsEsportsTitle] {
        let picked = SportsBoardStore.shared.esportsTitles
        return SportsEsportsTitle.allCases.filter { every || picked.isEmpty || picked.contains($0) || $0 == title }
    }
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(titles) { t in Chip(title: t.name, isSelected: title == t) { title = t } } }.padding(.horizontal, Spacing.page)
        }
    }
}

private struct SportsEsportsRegionMenu: View {
    let regions: [String]
    @Binding var region: String?
    var body: some View {
        Picker("Region", selection: $region) {
            Text("World").tag(String?.none)
            ForEach(regions, id: \.self) { Text($0).tag(String?.some($0)) }
        }
        .pickerStyle(.menu).tint(Color.accent)
    }
}

struct SportsEsportsRankingView: View {
    @State var title: SportsEsportsTitle
    @State private var region: String?
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        let ranking = store.rankings[title]
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                SportsEsportsTitleChips(title: $title).onChange(of: title) { region = nil }
                if let ranking {
                    HStack {
                        Text([ranking.source, ranking.updated.map { "updated \($0.formatted(date: .abbreviated, time: .omitted))" }].compactMap { $0 }.joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if ranking.regions.count > 1 { SportsEsportsRegionMenu(regions: ranking.regions, region: $region) }
                    }
                    .padding(.leading, Spacing.page).padding(.trailing, 4)
                    let rows = ranking.rows.filter { region == nil || $0.club.region == region }
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            NavigationLink(value: SportsRoute.esportsTeam(store.filled(row.club))) { SportsEsportsRankRow(row: row) }.buttonStyle(.plain)
                            if row.id != rows.last?.id { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
                        }
                    }
                    .sportsPlainList()
                } else if store.rankingFailed.contains(title) {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: !title.hasRanking ? "No ranking for this game" : "Couldn't load the ranking", message: !title.hasRanking ? "Nobody publishes one Harbor can read yet." : "The site that publishes it did not answer.", actionTitle: "Try again") { Task { await store.loadRanking(title) } }.frame(minHeight: 320)
                } else { ForEach(0..<8, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 52).padding(.horizontal, Spacing.page) } }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Rankings").navigationBarTitleDisplayMode(.inline)
        .task(id: title) { await store.loadRanking(title) }
    }
}

// MARK: - Schedule

struct SportsEsportsScheduleView: View {
    @State var title: SportsEsportsTitle
    @State private var results = false
    @State private var mine = false
    @State private var store = SportsEsportsStore.shared
    @State private var board = SportsBoardStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                SportsEsportsTitleChips(title: $title)
                HarborSegments("Show", selection: $results, options: [(false, "Coming up"), (true, "Results")]).padding(.horizontal, Spacing.page)
                if store.teams.contains(where: { $0.title == title }) { Toggle("Only my teams", isOn: $mine).font(.system(size: 15)).tint(Color.accent).padding(.horizontal, Spacing.page) }
                if results { past } else { coming }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Schedule").navigationBarTitleDisplayMode(.inline)
        .onChange(of: title) { mine = false }
        .refreshable { await board.refreshEsports() }
        .task(id: title) { if !board.esportsLoaded { await board.refreshEsports() }; await store.loadRanking(title); await store.loadSeason(title) }
    }

    @ViewBuilder private var coming: some View {
        let days = store.days(title, followedOnly: mine)
        ForEach(days) { day in
            SportsEsportsHeading(title: SportsFormat.day(day.date), note: day.undecided.isEmpty ? nil : day.undecided.joined(separator: "\n")).padding(.top, 8)
            if !day.matches.isEmpty { SportsEsportsMatchList(matches: day.matches) }
        }
        if days.isEmpty { empty(mine ? "Nothing scheduled for your teams" : "Nothing scheduled") }
    }

    @ViewBuilder private var past: some View {
        let days = Dictionary(grouping: store.recent(title).filter { !mine || store.follows($0) }) { Calendar.current.startOfDay(for: $0.start) }.sorted { $0.key > $1.key }
        ForEach(days.prefix(60), id: \.key) { day, list in
            SportsEsportsHeading(title: SportsFormat.day(day)).padding(.top, 8)
            SportsEsportsMatchList(matches: list)
        }
        if days.isEmpty { empty("No results published") }
    }

    @ViewBuilder private func empty(_ text: String) -> some View {
        if title.isRiot && store.seasons[title] == nil || !board.esportsLoaded { ForEach(0..<4, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 110).padding(.horizontal, Spacing.page) } }
        else { EmptyStateView(symbol: "calendar", title: text, message: "Matches appear here once \(title.sourceName) lists them.").frame(minHeight: 320) }
    }
}

// MARK: - Event

struct SportsEsportsEventView: View {
    let event: SportsEsportsTournament
    @State private var sections: [SportsEsportsTable]?
    @State private var failed = false
    @State private var chosen: String?
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                SportsEsportsHeading(title: event.name, note: "\(event.title.name) · \(event.start.formatted(date: .abbreviated, time: .omitted)) to \(event.end.formatted(date: .abbreviated, time: .omitted))")
                if let sections {
                    if sections.isEmpty { EmptyStateView(symbol: "calendar.badge.clock", title: "Not drawn yet", message: "Groups and brackets appear here once Riot publishes them.").frame(minHeight: 320) }
                    if sections.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) { ForEach(sections) { s in Chip(title: s.label, isSelected: s.id == (chosen ?? sections[0].id)) { chosen = s.id } } }.padding(.horizontal, Spacing.page)
                        }
                    }
                    if let section = sections.first(where: { $0.id == chosen }) ?? sections.first {
                        if !section.rows.isEmpty { table(section) }
                        if !section.columns.isEmpty { bracket(section) }
                    }
                } else if failed {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this event", message: "Riot's site did not answer.", actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 320)
                } else { ForEach(0..<5, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 90).padding(.horizontal, Spacing.page) } }
            }
            .padding(.top, 12).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle(event.title.name).navigationBarTitleDisplayMode(.inline)
        .task { await load(); await store.loadSeason(event.title) }
    }

    private func load() async {
        failed = false
        do { sections = try await SportsEsportsClient.sections(event) } catch { if !Task.isCancelled { failed = true } }
    }

    private func table(_ section: SportsEsportsTable) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(section.rows.enumerated()), id: \.offset) { i, row in
                NavigationLink(value: SportsRoute.esportsTeam(store.filled(row.club))) {
                    HStack(spacing: 12) {
                        Text("\(row.place)").font(.system(size: 16, weight: .sportsHeavy)).monospacedDigit().foregroundStyle(Color.inkMuted).frame(width: 24)
                        SportsLogo(url: store.filled(row.club).logoURL, name: row.club.name, size: 28)
                        Text(row.club.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        Spacer()
                        Text("\(row.wins)–\(row.losses)").font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Color.inkMuted)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 50).background(store.follows(row.club) ? Color.accentSoft : .clear).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < section.rows.count - 1 { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
            }
        }
        .sportsPlainList()
    }

    private func bracket(_ section: SportsEsportsTable) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(Array(section.columns.enumerated()), id: \.offset) { _, column in
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(column.enumerated()), id: \.offset) { _, cell in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(cell.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkMuted)
                                ForEach(cell.matches) { match in
                                    let full = dated(match)
                                    NavigationLink(value: SportsRoute.esports(full)) { SportsEsportsRow(match: full).frame(width: 250).sportsCard() }.buttonStyle(.pressScale)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
        }
        .scrollClipDisabled()
    }

    /// Brackets leave out times; the season schedule has them.
    private func dated(_ match: SportsEsportsMatch) -> SportsEsportsMatch {
        var out = match
        out.stage = ""
        if let known = store.seasons[event.title]?.first(where: { $0.matchID == match.matchID }) { out.start = known.start; out.bestOf = known.bestOf; out.leagueSlug = known.leagueSlug }
        return out
    }
}

// MARK: - Add teams

struct SportsEsportsPickerView: View {
    @State var title: SportsEsportsTitle
    @State private var region: String?
    @State private var query = ""
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        // A search looks through every game.
        let clubs = typed.isEmpty ? store.clubs(title).filter { region == nil || $0.region == region }
            : SportsEsportsTitle.allCases.flatMap(store.clubs).filter { $0.name.localizedStandardContains(typed) || $0.code.caseInsensitiveCompare(typed) == .orderedSame }
        let regions = store.rankings[title]?.regions ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if typed.isEmpty {
                    SportsEsportsTitleChips(title: $title, every: true).onChange(of: title) { region = nil }
                    HStack {
                        Text(store.teams.isEmpty ? "Tap a team to follow it" : "Following \(store.teams.map(\.name).formatted(.list(type: .and)))").font(.system(size: 13.5)).foregroundStyle(Color.inkMuted)
                        Spacer()
                        if regions.count > 1 { SportsEsportsRegionMenu(regions: regions, region: $region) }
                    }
                    .padding(.leading, Spacing.page).padding(.trailing, 4)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) { ForEach(clubs.prefix(240)) { SportsEsportsFollowTile(club: $0) } }.padding(.horizontal, Spacing.page)
                if clubs.isEmpty {
                    if typed.isEmpty, !store.rankingFailed.contains(title) { ProgressView().frame(maxWidth: .infinity, minHeight: 240) }
                    else { EmptyStateView(symbol: "magnifyingglass", title: "No teams found", message: typed.isEmpty ? "The ranking did not answer. Try again in a moment." : "Try the full team name.").frame(minHeight: 280) }
                }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Esports teams").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Team name")
        .autocorrectionDisabled()
        .task(id: title) {
            store.learnLogos()
            await store.loadRanking(title)
            for other in SportsEsportsTitle.allCases { await store.loadRanking(other) }
        }
    }
}
