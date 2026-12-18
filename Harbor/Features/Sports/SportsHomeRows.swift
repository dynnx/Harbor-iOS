import SwiftUI

// The personal rows of the Sports home: your teams, games you can watch, highlights and news.

extension SportsClip {
    /// Plays in Harbor's own player, streamed from ESPN.
    @MainActor func play() {
        SportsFavoritesStore.shared.noteOpened(leagueKey: leagueDef?.key)
        Task {
            PlayerPresenter.shared.play(PlaybackRequest(url: await quickURL(), title: headline,
                                                        subtitle: [leagueDef?.name, "Highlights from ESPN"].compactMap { $0 }.joined(separator: " · "), artwork: imageURL))
        }
    }

    /// One 720p rendition out of the list. The player opens every rendition before starting, which took eight seconds;
    /// with one it starts at once, and uses about a third of the full file's data.
    private func quickURL() async -> URL {
        guard url.pathExtension == "m3u8",
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 3)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return url }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        var best: (rate: Int, url: URL)?
        for (line, next) in zip(lines, lines.dropFirst()) where line.hasPrefix("#EXT-X-STREAM-INF:") && !next.hasPrefix("#") {
            guard let mark = line.range(of: ",BANDWIDTH="), let rate = Int(line[mark.upperBound...].prefix(while: \.isNumber)),
                  rate <= 5_000_000, rate > best?.rate ?? 0, let found = URL(string: next, relativeTo: url)?.absoluteURL else { continue }
            best = (rate, found)
        }
        return best?.url ?? url
    }
}

private struct SportsRowTitle: View {
    let title: String
    var note: String? = nil

    var body: some View {
        if Studio.on { StudioSectionTitle(title, caption: note) } else { classic }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.sportsHeading(21, weight: .medium)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            if let note { Text(note).font(.system(size: 13)).foregroundStyle(Color.inkSubtle) }
        }
        .padding(.horizontal, Spacing.page)
    }
}

/// Highlights that play right here.
struct SportsClipRail: View {
    let title: String
    let clips: [SportsClip]

    /// With scores hidden, only clips whose titles give nothing away.
    private var shown: [SportsClip] { SportsSettings.shared.hidesScores ? clips.filter { $0.headline.lowercased().contains("game highlight") } : clips }

    var body: some View {
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
                SportsRowTitle(title: title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Studio.on ? Studio.cardGap : Spacing.rail) {
                        ForEach(shown) { clip in
                            Button { clip.play() } label: {
                                if Studio.on { SportsClipCard(clip: clip) } else { VStack(alignment: .leading, spacing: 8) {
                                    RemoteImage(url: clip.imageURL, maxPoints: 260) { Color.elevated }
                                        .frame(width: 232, height: 130)
                                        .overlay { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom) }
                                        .overlay(alignment: .bottomLeading) {
                                            HStack(spacing: 5) {
                                                Image(systemName: "play.fill").font(.system(size: 12, weight: .sportsBold))
                                                Text(clip.length).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                            }
                                            .foregroundStyle(.white).padding(9)
                                        }
                                        .overlay(alignment: .topTrailing) {
                                            if let league = clip.leagueDef {
                                                SportsLogo(url: league.logoURL, name: league.name, size: 18).padding(4)
                                                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous)).padding(7)
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                    Text(clip.headline).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                }
                                .frame(width: 232) }
                            }
                            .buttonStyle(.pressScale)
                            .accessibilityLabel("Play \(clip.headline)")
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// A highlight as a wide still, its length on the picture.
private struct SportsClipCard: View {
    let clip: SportsClip

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.surface
                .overlay { RemoteImage(url: clip.imageURL, maxPoints: 420) { Color.elevated } }
                .frame(width: 270, height: 152)
                .overlay(alignment: .bottomTrailing) { StudioArtPill(text: clip.length, symbol: "play.fill").padding(8) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(clip.headline).font(.studio(Studio.labelSize, .medium)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                if let league = clip.leagueDef { Text(league.name).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1) }
            }
        }
        .frame(width: 270, alignment: .leading)
    }
}

/// A followed team at a glance: where it stands, how it has been doing, and its game now or next.
struct SportsTeamTile: View {
    let team: SportsTeam
    let card: SportsTeamCard?
    /// The scoreboard's copy of a game in progress, which has the score the schedule leaves out.
    let live: SportsGame?

    private var spoils: Bool { !SportsSettings.shared.hidesScores }
    private var tint: Color {
        [card?.color, card?.altColor].compactMap { $0.flatMap(SportsRGB.init(hex:)) }.first { $0.luminance > 0.02 }?.backdrop.color ?? Color.raised
    }

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    // MARK: Studio

    private var studio: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SportsLogo(url: team.logoURL, name: team.name, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(team.name).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.85)
                    if let line = card?.standing.nilIfEmpty ?? card?.record.nilIfEmpty {
                        Text(line).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if spoils, let form = card?.form, !form.isEmpty {
                HStack(spacing: 4) {
                    ForEach(form) { game in
                        SportsResultMark(letter: game.result.rawValue, won: game.result == .win ? true : game.result == .loss ? false : nil)
                    }
                }
            }
            Spacer(minLength: 0)
            studioFooter
        }
        .padding(14)
        .frame(width: 270, height: 168, alignment: .topLeading)
        .studioGroup()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var studioFooter: some View {
        if let live {
            let other = live.opponent(of: team), mine = other.id == live.away.id ? live.home : live.away
            HStack(spacing: 8) {
                Text(SportsSettings.shared.shows(live) ? "\(mine.score)–\(other.score)" : "•–•").font(.studio(18, .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                    .contentTransition(.numericText()).layoutPriority(1)
                SportsLogo(url: other.logoURL, name: other.name, size: 18)
                Text(other.shortName).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkMuted).lineLimit(1)
                Spacer(minLength: 4)
                SportsStatusText(game: live).layoutPriority(1)
            }
        } else {
            VStack(spacing: 7) {
                if let game = card?.next() {
                    studioRow(game.opponent(of: team), "\(game.home.id == team.id ? "vs" : "at") \(game.opponent(of: team).shortName)", SportsFormat.status(game))
                }
                if spoils, let game = card?.last, let r = game.result(for: team) {
                    studioRow(r.opponent, "\(r.letter) \(r.score) \(game.home.id == team.id ? "vs" : "at") \(r.opponent.shortName)", game.start.map { SportsFormat.day($0) } ?? "")
                }
            }
        }
    }

    private func studioRow(_ side: SportsSide, _ text: String, _ detail: String) -> some View {
        HStack(spacing: 8) {
            SportsLogo(url: side.logoURL, name: side.name, size: 18)
            Text(text).font(.studio(Studio.metaSize, .medium)).foregroundStyle(Color.ink).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 4)
            Text(detail).font(.studio(12)).foregroundStyle(Color.inkSubtle).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    // MARK: Classic

    private var classic: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                SportsLogo(url: team.logoURL, name: team.name, size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(team.name).font(.system(size: 15, weight: .sportsBold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    if let line = card?.standing.nilIfEmpty ?? card?.record.nilIfEmpty { Text(line).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            if spoils, let form = card?.form, !form.isEmpty {
                HStack(spacing: 4) {
                    ForEach(form) { game in
                        Text(game.result.rawValue).font(.system(size: 10.5, weight: .sportsHeavy)).foregroundStyle(.white).frame(width: 18, height: 18)
                            .background(game.result == .win ? Color(red: 0.16, green: 0.55, blue: 0.33) : game.result == .loss ? Color(red: 0.72, green: 0.22, blue: 0.22) : Color(white: 0.38),
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(14)
        .frame(width: 250, height: 168, alignment: .topLeading)
        .background {
            ZStack {
                Color(white: 0.09)
                LinearGradient(colors: [tint.opacity(0.75), tint.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(live != nil ? Color.danger : .white.opacity(0.08), lineWidth: live != nil ? 1.5 : 1))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var footer: some View {
        if let live {
            let other = live.opponent(of: team), mine = other.id == live.away.id ? live.home : live.away
            HStack(spacing: 7) {
                Text(SportsSettings.shared.shows(live) ? "\(mine.score)–\(other.score)" : "•–•").font(.system(size: 19, weight: .sportsHeavy)).monospacedDigit()
                SportsLogo(url: other.logoURL, name: other.name, size: 18)
                Text(other.shortName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(SportsFormat.status(live)).font(.system(size: 11, weight: .sportsBold)).monospacedDigit().lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Color.danger, in: Capsule())
            }
            .foregroundStyle(.white)
        } else {
            VStack(spacing: 6) {
                if let game = card?.next() {
                    row(game.opponent(of: team), "\(game.home.id == team.id ? "vs" : "at") \(game.opponent(of: team).shortName)", SportsFormat.status(game))
                }
                if spoils, let game = card?.last, let r = game.result(for: team) {
                    row(r.opponent, "\(r.letter) \(r.score) \(game.home.id == team.id ? "vs" : "at") \(r.opponent.shortName)", game.start.map { SportsFormat.day($0) } ?? "")
                }
            }
        }
    }

    private func row(_ side: SportsSide, _ text: String, _ detail: String) -> some View {
        HStack(spacing: 7) {
            SportsLogo(url: side.logoURL, name: side.name, size: 17)
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 4)
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct SportsTeamsRail: View {
    @State private var favorites = SportsFavoritesStore.shared
    @State private var board = SportsBoardStore.shared
    @State private var home = SportsHomeStore.shared
    @State private var esports = SportsEsportsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
            SportsRowTitle(title: "Your teams")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Studio.on ? Studio.cardGap : Spacing.rail) {
                    ForEach(favorites.teams, id: \.uid) { team in
                        NavigationLink(value: SportsRoute.team(team)) {
                            SportsTeamTile(team: team, card: home.cards[team.uid], live: board.live.first { favorites.followedTeam(in: $0)?.uid == team.uid })
                        }
                        .buttonStyle(.pressScale)
                        .contextMenu { Button("Unfollow \(team.name)", systemImage: "star.slash", role: .destructive) { favorites.toggle(team: team) } }
                    }
                    ForEach(esports.teams) { SportsEsportsTeamTile(club: $0) }
                    NavigationLink(value: SportsRoute.search) {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: Studio.on ? 18 : 22, weight: Studio.on ? .medium : .semibold))
                            Text("Add").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Color.inkMuted).frame(width: 92, height: 168)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: Studio.on ? 12 : Radius.xl, style: .continuous))
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel("Add teams")
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

/// Shown until teams are picked: the ones playing around now, one tap each.
struct SportsTeamStarter: View {
    @State private var favorites = SportsFavoritesStore.shared
    @State private var board = SportsBoardStore.shared
    /// Kept while picking, so bubbles stay put.
    @State private var offered: [SportsTeam] = []
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Make this page yours").font(Studio.on ? .studio(Studio.sectionSize, .semibold) : .display(21, weight: .medium)).foregroundStyle(Color.ink)
                Text(favorites.teams.isEmpty && SportsEsportsStore.shared.teams.isEmpty ? "Tap the teams you care about. Their games and highlights come first."
                     : "Following \((favorites.teams.map(\.name) + SportsEsportsStore.shared.teams.map(\.name)).formatted(.list(type: .and))).")
                    .font(.system(size: 13.5)).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(92)), GridItem(.fixed(92))], spacing: 10) {
                    ForEach(offered, id: \.uid) { team in
                        let on = favorites.follows(teamID: team.id, leagueKey: team.leagueKey)
                        Button { Haptics.select(); favorites.toggle(team: team) } label: {
                            VStack(spacing: 5) {
                                SportsLogo(url: team.logoURL, name: team.name, size: 38).frame(width: 62, height: 62)
                                    .background(Studio.on ? Color.elevated : on ? Color.accentSoft : Color.raised, in: Circle())
                                    .overlay(Circle().strokeBorder(on && !Studio.on ? Color.accent : .clear, lineWidth: 2))
                                    .overlay(alignment: .topTrailing) { if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.onAccent, Color.accent) } }
                                Text(team.name).font(.system(size: 11, weight: .medium)).foregroundStyle(on ? Color.ink : Color.inkMuted).lineLimit(1).frame(width: 78)
                            }
                        }
                        .buttonStyle(.pressScale)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14)
            }
            HStack(spacing: 10) {
                if !favorites.teams.isEmpty || !SportsEsportsStore.shared.teams.isEmpty { Button("Done", action: onDone).buttonStyle(PrimaryPillStyle()) }
                NavigationLink(value: SportsRoute.search) { Label("Find a team", systemImage: "magnifyingglass") }.buttonStyle(GlassPillStyle())
            }
            .padding(.horizontal, 14)
        }
        .padding(.vertical, 16)
        .sportsCard()
        .padding(.horizontal, Spacing.page)
        .onChange(of: board.all.count, initial: true) { if offered.count < 20 { offered = SportsHomeStore.suggestedTeams(board) } }
    }
}

/// Live games the viewer's own channels should be showing. Tapping one starts it.
struct SportsWatchRail: View {
    let items: [SportsWatchable]

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
            SportsRowTitle(title: "Watch now", note: "On your Live TV channels")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Studio.on ? Studio.cardGap : Spacing.rail) {
                    ForEach(items) { item in
                        Button {
                            SportsFavoritesStore.shared.noteOpened(leagueKey: item.game.leagueDef?.key)
                            SportsWatchHooks.playChannel(item.match.channel, item.game)
                        } label: {
                            if Studio.on { SportsMatchCard(game: item.game, watch: item.isCertain ? "Watch on \(item.match.label)" : "Probably on \(item.match.label)") } else { VStack(alignment: .leading, spacing: 0) {
                                SportsGameRow(game: item.game, showsLeague: true)
                                Divider().overlay(Color.edgeSoft)
                                Label(item.isCertain ? "Watch on \(item.match.label)" : "Probably on \(item.match.label)", systemImage: "play.fill")
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accent).lineLimit(1).padding(.horizontal, 14).padding(.vertical, 10)
                            }
                            .frame(width: 300).sportsCard() }
                        }
                        .buttonStyle(.pressScale)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

/// Says plainly what live games need. Harbor has no channels of its own.
struct SportsChannelsPrompt: View {
    var body: some View {
        NavigationLink { LiveTVPlaylistsView() } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.tv").font(.system(size: Studio.on ? 20 : 24)).foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Watch live games here").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                    Text("Add your TV provider's playlist or a free channel list, and games on your channels get a Watch button. Free lists rarely carry the big leagues.")
                        .font(.system(size: 12.5)).foregroundStyle(Color.inkMuted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
            }
            .padding(14).sportsCard().padding(.horizontal, Spacing.page)
        }
        .buttonStyle(.pressScale)
    }
}
