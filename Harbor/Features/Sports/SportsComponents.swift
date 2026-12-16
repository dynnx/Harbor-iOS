import SwiftUI

/// Text helpers shared by the Sports screens.
enum SportsFormat {
    /// "7:30 PM" today, "Sat, Dec 13 · 7:30 PM" otherwise.
    static func start(_ date: Date, now: Date = Date()) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(date, inSameDayAs: now) { return time }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow · \(time)" }
        return "\(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(time)"
    }

    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// The status line for a game: the feed's clock while live, the local start time before, the feed's result after.
    static func status(_ game: SportsGame) -> String {
        switch game.state {
        case .live: return game.detail.isEmpty ? "Live" : game.detail
        case .pre:
            if let date = game.start, !game.timeSet { return "\(day(date)) · time TBD" }
            return game.start.map { start($0) } ?? (game.detail.isEmpty ? "Scheduled" : game.detail)
        case .post: return game.detail.isEmpty ? "Final" : game.detail
        }
    }

    /// Round, draw and venue already on the scoreboard, without the feed's filler values.
    static func stage(_ game: SportsGame) -> String? {
        let filler: Set<String> = ["standard", "std", "regular season", "0"]
        var parts: [String] = []
        for raw in [game.context?.round ?? "", game.context?.draw ?? ""] {
            let value = raw.trimmingCharacters(in: .whitespaces)
            if value.isEmpty || filler.contains(value.lowercased()) || (value.count <= 2 && Int(value) != nil) || parts.contains(value) { continue }
            parts.append(value)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func broadcasts(_ game: SportsGame, limit: Int = 3) -> String? {
        var seen = Set<String>()
        let names = game.broadcasts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return names.isEmpty ? nil : names.prefix(limit).joined(separator: " · ")
    }

    static func monogram(_ name: String) -> String {
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        if words.count >= 2 { return String(words.prefix(2).compactMap(\.first)).uppercased() }
        return String(name.prefix(2)).uppercased()
    }
}

/// Where the Sports pages lead.
enum SportsRoute: Hashable {
    case hub, manage, search, choose
    case game(SportsGame)
    case team(SportsTeam)
    case player(id: String, name: String, leagueKey: String)
    case league(String)
    case esports(SportsEsportsMatch)
    case esportsHub
    case esportsTeam(SportsEsportsClub)
    case esportsRanking(SportsEsportsTitle)
    case esportsSchedule(SportsEsportsTitle)
    case esportsEvent(SportsEsportsTournament)
    case esportsPicker(SportsEsportsTitle?)
    case skating
    case playoffs
    case snow
    case schedule, events, liveAlerts
    case fightCard(SportsGame)

    @MainActor @ViewBuilder
    var destination: some View {
        switch self {
        case .hub: SportsView()
        case .manage: SportsManageView()
        case .search: SportsSearchView()
        case .choose: SportsChooseView()
        case .game(let game): SportsMatchView(game: game)
        case .team(let team): SportsTeamView(team: team)
        case .player(let id, let name, let leagueKey): SportsPlayerView(id: id, name: name, leagueKey: leagueKey)
        case .league(let key): SportsLeagueView(leagueKey: key)
        case .esports(let match): SportsEsportsMatchView(match: match)
        case .esportsHub: SportsEsportsHubView()
        case .esportsTeam(let club): SportsEsportsTeamView(club: club)
        case .esportsRanking(let title): SportsEsportsRankingView(title: title)
        case .esportsSchedule(let title): SportsEsportsScheduleView(title: title)
        case .esportsEvent(let event): SportsEsportsEventView(event: event)
        case .skating: SportsSkatingView()
        case .playoffs: SportsPlayoffsView()
        case .snow: SportsSkatingView(sport: .snow)
        case .schedule: SportsScheduleView()
        case .events: SportsEventsView()
        case .liveAlerts: SportsLiveAlertsView()
        case .fightCard(let game): SportsFightCardView(game: game)
        case .esportsPicker(let title): SportsEsportsPickerView(title: title ?? SportsBoardStore.shared.esportsTitles.first ?? .valorant)
        }
    }
}

/// A crest, portrait or league mark, with initials when the feed has no picture.
struct SportsLogo: View {
    let url: URL?
    let name: String
    var size: CGFloat = 28
    var portrait = false

    var body: some View {
        RemoteImage(url: url?.onDark ?? url, contentMode: portrait ? .fill : .fit, maxPoints: size * 1.5, fallback: url) {
            ZStack {
                Circle().fill(Color.raised)
                Text(SportsFormat.monogram(name)).font(.system(size: max(9, size * 0.36), weight: .bold)).foregroundStyle(Color.inkMuted)
            }
        }
        .frame(width: size, height: size)
        .clipShape(portrait ? AnyShape(Circle()) : AnyShape(Rectangle()))
        .accessibilityHidden(true)
    }
}

extension SportsDrawStyle {
    @MainActor static func app(_ game: SportsGame) -> SportsDrawStyle {
        SportsDrawStyle(ink: .ink, muted: .inkMuted, panel: .surface, tint: SportsTint(game))
    }
}

/// A titled card on a Sports page.
struct SportsBlock<Content: View>: View {
    var title: String?
    var note: String? = nil
    var padded = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.display(19)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    if let note { Text(note).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.horizontal, padded ? 0 : 14)
            }
            content()
        }
        .padding(.vertical, 14)
        .padding(.horizontal, padded ? 14 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .harborCard()
        .padding(.horizontal, Spacing.page)
    }
}

/// "67'" in red while live, a start time before, the result's label after.
struct SportsStatusText: View {
    let game: SportsGame
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 4) {
            if game.isLive { Circle().fill(Color.danger).frame(width: size * 0.5, height: size * 0.5) }
            Text(SportsFormat.status(game)).lineLimit(1)
        }
        .font(.system(size: size, weight: game.isLive ? .bold : .medium)).monospacedDigit()
        .foregroundStyle(game.isLive ? Color.danger : Color.inkMuted)
    }
}

/// One game in a list: both sides, score, and what is going on.
struct SportsGameRow: View {
    let game: SportsGame
    var showsLeague = false

    private var settings: SportsSettings { .shared }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                if showsLeague, let league = game.leagueDef {
                    Text(league.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                }
                if game.isFieldEvent || game.away.name.isEmpty {
                    Text(game.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2)
                    if let first = game.field.first, settings.shows(game) {
                        Text("1. \(first.name)").font(.system(size: 13)).foregroundStyle(Color.inkMuted)
                    }
                } else {
                    line(game.home, loses: game.state == .post && game.away.winner)
                    line(game.away, loses: game.state == .post && game.home.winner)
                }
                if let moment = game.moment, settings.shows(game) {
                    Text(moment).font(.system(size: 12)).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
            }
            Rectangle().fill(Color.edgeSoft).frame(width: 1)
            VStack(spacing: 5) {
                SportsStatusText(game: game)
                    .multilineTextAlignment(.center)
                if SportsFavoritesStore.shared.involvesFollowedTeam(game) {
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color.accent).accessibilityLabel("Your team")
                }
            }
            .frame(width: 86)
        }
        .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func line(_ side: SportsSide, loses: Bool) -> some View {
        HStack(spacing: 10) {
            SportsLogo(url: side.logoURL, name: side.name, size: 24, portrait: side.isAthlete)
            if let rank = side.rank { Text("\(rank)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.inkSubtle) }
            Text(side.name).font(.system(size: 15, weight: .medium)).lineLimit(1)
            Spacer(minLength: 6)
            if game.state != .pre {
                Text(settings.shows(game) ? SportsCricket.short(side.score) : "•").font(.system(size: 16, weight: .bold)).monospacedDigit()
            } else if let record = side.record {
                Text(record).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.inkSubtle)
            }
        }
        .foregroundStyle(loses && settings.shows(game) ? Color.inkMuted : Color.ink)
    }
}

/// A card of games under one heading.
struct SportsGameList: View {
    let games: [SportsGame]
    var showsLeague = false

    var body: some View {
        VStack(spacing: 0) {
            // A night of fights is one row that opens the card.
            let rows = SportsFightCards.grouped(games)
            ForEach(rows, id: \.first?.uid) { bouts in
                if bouts.count > 1 {
                    NavigationLink(value: SportsRoute.fightCard(bouts[0])) { SportsFightNightRow(bouts: bouts, showsLeague: showsLeague) }.buttonStyle(.plain)
                } else if let game = bouts.first {
                    NavigationLink(value: SportsRoute.game(game)) { SportsGameRow(game: game, showsLeague: showsLeague) }
                        .buttonStyle(.plain)
                        .contextMenu { SportsGameMenu(game: game) }
                }
                if bouts.first?.uid != rows.last?.first?.uid { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
            }
        }
        .harborCard()
        .padding(.horizontal, Spacing.page)
    }
}

struct SportsGameMenu: View {
    let game: SportsGame

    var body: some View {
        if game.state == .pre, game.start != nil, game.timeSet {
            let on = SportsReminders.shared.isSet(game)
            Menu { SportsReminderChoices(game: game) } label: { Label(on ? "Reminder on" : "Remind me", systemImage: on ? "bell.fill" : "bell") }
        }
        if let group = SportsLeagueCatalog.group(game.group) {
            Button { withAnimation { SportsFavoritesStore.shared.choose(groups: SportsFavoritesStore.shared.groups.subtracting([group.key])) } } label: { Label("Stop showing \(group.name.lowercased())", systemImage: "eye.slash") }
        }
        ForEach([game.home, game.away].compactMap { SportsFavoritesStore.team(from: $0, in: game) }, id: \.uid) { team in
            let on = SportsFavoritesStore.shared.follows(teamID: team.id, leagueKey: team.leagueKey)
            Button { SportsFavoritesStore.shared.toggle(team: team); Haptics.success() } label: {
                Label(on ? "Unfollow \(team.name)" : "Follow \(team.name)", systemImage: on ? "star.slash" : "star")
            }
        }
    }
}

/// Articles, opening on the publisher's site.
struct SportsNewsList: View {
    let articles: [SportsArticle]

    var body: some View {
        VStack(spacing: 14) {
            ForEach(articles) { article in
                if let url = article.url {
                    Link(destination: url) {
                        HStack(alignment: .top, spacing: 12) {
                            if !article.image.isEmpty {
                                RemoteImage(url: URL(string: article.image), maxPoints: 130) { Color.elevated }
                                    .frame(width: 104, height: 62)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay { if article.isVideo { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white) } }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(article.headline).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(3).multilineTextAlignment(.leading)
                                if let date = article.published {
                                    Text(date.formatted(.relative(presentation: .named))).font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// A league table; the rows for `marked` teams stand out.
struct SportsTableView: View {
    let table: SportsStandingsTable
    var marked: Set<String> = []
    /// Only the groups holding a marked team.
    var onlyMarked = false

    private var groups: [SportsStandingsGroup] {
        guard onlyMarked else { return table.groups }
        let hit = table.groups.filter { $0.rows.contains { marked.contains($0.teamID) } }
        return hit.isEmpty ? table.groups : hit
    }

    var body: some View {
        let columns = SportsStandingsParser.compactColumns(table, limit: 6)
        let league = SportsLeagueCatalog.league(tag: table.leagueTag)
        VStack(spacing: 16) {
            ForEach(groups) { group in
                SportsBlock(title: group.name, padded: false) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Spacer()
                            ForEach(columns) { Text($0.abbr).frame(width: width($0)) }
                        }
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.inkSubtle).padding(.horizontal, 12).padding(.bottom, 4)
                        ForEach(group.rows) { row in
                            let isMarked = marked.contains(row.teamID)
                            let content = HStack(spacing: 0) {
                                Text("\(row.rank)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkSubtle).frame(width: 24, alignment: .leading)
                                SportsLogo(url: row.logoURL, name: row.name, size: 20).padding(.trailing, 8)
                                Text(row.shortName).font(.system(size: 14, weight: isMarked ? .bold : .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                Spacer(minLength: 4)
                                ForEach(columns) { column in
                                    Text(row.display(column.name)).frame(width: width(column)).lineLimit(1).minimumScaleFactor(0.7)
                                        .fontWeight(column.name.lowercased().contains("points") ? .bold : .regular)
                                }
                                .font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.inkMuted)
                            }
                            .padding(.horizontal, 12).frame(minHeight: 40)
                            .background(isMarked ? Color.accentSoft : .clear)
                            .contentShape(Rectangle())
                            if let league, !row.teamID.isEmpty, !SportsLeagueCatalog.fieldGroups.contains(league.group), league.group != "tennis" {
                                NavigationLink(value: SportsRoute.team(SportsTeam(id: row.teamID, leagueKey: league.key, group: league.group, name: row.name, abbr: row.abbr, logo: row.logo))) { content }
                                    .buttonStyle(.plain)
                            } else { content }
                        }
                    }
                }
            }
        }
    }

    private func width(_ c: SportsStandingsColumn) -> CGFloat { c.name == "winPercent" || c.name.lowercased().contains("diff") ? 38 : 30 }
}
