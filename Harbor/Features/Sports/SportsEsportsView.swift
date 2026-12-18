import SwiftUI

// Esports: the hub, its cards, and Twitch and YouTube inside the app.

extension SportsEsportsTitle {
    var accent: Color { SportsRGB(hex: accentHex)?.color ?? .white }
    /// The game's name in a card: its own colour in the classic look, quiet grey in Studio.
    @MainActor var label: Color { Studio.on ? .inkSubtle : accent }
}

// MARK: - Hub

struct SportsEsportsHubView: View {
    /// True when it stands in for the Sports page, so the way to its settings stays.
    var isHome = false
    @State private var board = SportsBoardStore.shared
    @State private var store = SportsEsportsStore.shared
    @State private var title: SportsEsportsTitle?
    @State private var video: SportsWebVideo?

    private var titles: [SportsEsportsTitle] { title.map { [$0] } ?? board.esportsTitles }

    var body: some View {
        let live = store.live(title), upcoming = store.upcoming(title), recent = store.recent(title)
        let big = upcoming.filter(store.isBig), other = upcoming.filter { !store.isBig($0) }
        let failed = titles.filter { board.esportsFailed.contains($0) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Studio.on ? 30 : 26) {
                if Studio.on { studioTop(live: live, next: upcoming.first) } else { banner(live: live, next: upcoming.first) }
                chips
                SportsEsportsTeamsRail(title: title)
                if !live.isEmpty { SportsEsportsRail(name: "Live now", matches: live) }
                SportsTwitchRail(titles: titles) { video = .twitch($0) }
                SportsKickRow { video = $0 }
                if !big.isEmpty { SportsEsportsRail(name: "Big matches coming up", matches: Array(big.prefix(30))) }
                if !other.isEmpty { SportsEsportsRail(name: big.isEmpty ? "Coming up" : "Also coming up", matches: Array(other.prefix(30))) }
                ForEach(titles) { SportsEsportsRankCard(title: $0) }
                ForEach(titles.filter(\.isRiot)) { SportsEsportsEventRail(title: $0) }
                if !recent.isEmpty {
                    let first = recent.prefix(60)
                    SportsEsportsRail(name: "Results", matches: Array((first.filter(store.isBig) + first.filter { !store.isBig($0) }).prefix(40)))
                }
                if !board.esportsLoaded {
                    ForEach(0..<3, id: \.self) { _ in Skeleton(radius: Studio.on ? 12 : Radius.art).frame(height: 130).padding(.horizontal, Spacing.page) }
                } else if failed.count == titles.count, live.isEmpty, upcoming.isEmpty, recent.isEmpty {
                    EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load esports", message: "The schedule feeds did not answer.", actionTitle: "Try again") { Task { await board.refreshEsports() } }.frame(minHeight: 280)
                }
                Text("Schedules from \(titles.map(\.sourceName).formatted(.list(type: .and)))." + (failed.isEmpty ? "" : " No answer right now from \(failed.map(\.sourceName).formatted(.list(type: .and)))."))
                    .font(.system(size: 12)).foregroundStyle(Color.inkSubtle).padding(.horizontal, Spacing.page)
            }
            .padding(.top, Studio.on ? 4 : 0).padding(.bottom, 40)
        }
        .harborBackground()
        .sportsBarTitle(title?.name ?? "Esports").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: SportsRoute.esportsPicker(title)) { Label("Add teams", systemImage: "star") }
                if isHome { NavigationLink(value: SportsRoute.manage) { Label("Customize Sports", systemImage: "slider.horizontal.3") } }
            }
        }
        .refreshable { await board.refreshEsports(); await store.refreshChannels(force: true) }
        .task { await board.autoRefreshEsports() }
        .task(id: board.esportsTitles) { await store.keepFresh(board.esportsTitles) }
        .sportsWebPlayer($video)
        #if DEBUG
        .task { if let debug = SportsDebug.video { SportsDebug.video = nil; try? await Task.sleep(for: .seconds(1)); video = debug } }
        #endif
    }

    /// The page's name and the next thing worth knowing; a chosen game also shows its art.
    private func studioTop(live: [SportsEsportsMatch], next: SportsEsportsMatch?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioPageHeader(title: title?.name ?? "Esports", caption: line(live: live, next: next))
            if let title {
                SportsEsportsArt(title: title).frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, Spacing.page).id(title).transition(.opacity)
            }
        }
        .padding(.bottom, -14)
        .animation(.studioBase, value: title)
    }

    private func banner(live: [SportsEsportsMatch], next: SportsEsportsMatch?) -> some View {
        let game = title ?? store.teams.first?.title ?? board.esportsTitles.first ?? .valorant
        return ZStack(alignment: .bottomLeading) {
            SportsEsportsArt(title: game).frame(height: 210)
            LinearGradient(colors: [.clear, Color.canvas.opacity(0.55), Color.canvas], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(title?.name ?? "Esports").font(.display(32, weight: .semibold)).foregroundStyle(Color.ink)
                Text(line(live: live, next: next)).font(.system(size: 14.5)).foregroundStyle(Color.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.page).padding(.bottom, 4)
        }
        .frame(height: 210).padding(.bottom, -12)
    }

    /// The next thing worth knowing, in a sentence.
    private func line(live: [SportsEsportsMatch], next: SportsEsportsMatch?) -> String {
        if let mine = live.first(where: store.follows) { return "\(mine.teams.map(\.name).joined(separator: " vs ")) is live now." }
        if let club = store.teams.first(where: { title == nil || $0.title == title }), let next = store.next(for: club), let side = next.side(of: club) {
            return "\(club.name) play \(side.other.isDecided ? side.other.name : "next"): \(SportsFormat.start(next.start)), \(next.eventName)."
        }
        if !live.isEmpty { return "\(live.count) \(live.count == 1 ? "series" : "series") live now." }
        if let next { return "Next: \(next.teams.map(\.name).joined(separator: " vs ")), \(SportsFormat.start(next.start))." }
        return "Schedules, rankings, teams and official streams."
    }

    private var chips: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if board.esportsTitles.count > 1 { Chip(title: "All games", isSelected: title == nil) { title = nil } }
                    if board.esportsTitles.count > 1 { ForEach(board.esportsTitles) { t in Chip(title: t.name, isSelected: title == t) { title = t } } }
                }
                .padding(.horizontal, Spacing.page)
            }
            HStack(spacing: 10) {
                big("Schedule", "calendar", .esportsSchedule(title ?? board.esportsTitles.first ?? .valorant))
                big("Rankings", "list.number", .esportsRanking(title ?? board.esportsTitles.first ?? .valorant))
            }
            .padding(.horizontal, Spacing.page)
        }
    }

    @ViewBuilder
    private func big(_ name: String, _ symbol: String, _ route: SportsRoute) -> some View {
        if Studio.on {
            NavigationLink(value: route) { Label(name, systemImage: symbol).frame(maxWidth: .infinity) }.buttonStyle(.studio(.secondary, fill: true))
        } else {
            NavigationLink(value: route) {
                Label(name, systemImage: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: 48).sportsCard()
            }
            .buttonStyle(.pressScale)
        }
    }
}

/// A game's art, with the top of the picture kept: that is where the faces are.
struct SportsEsportsArt: View {
    let title: SportsEsportsTitle
    var body: some View {
        Color.clear.overlay(alignment: title == .lol ? .top : .center) {
            RemoteImage(url: title.art, contentMode: .fill, maxPoints: 700) { Color.raised }
                .aspectRatio(title == .lol ? 1215.0 / 717 : title == .valorant ? 1440.0 / 427 : 1920.0 / 620, contentMode: .fill)
        }
        .clipped().accessibilityHidden(true)
    }
}

/// On the Sports home: followed esports teams' next matches and what is live, with the way into the hub.
struct SportsEsportsHomeSection: View {
    @State private var store = SportsEsportsStore.shared
    @State private var board = SportsBoardStore.shared

    var body: some View {
        if !board.esportsTitles.isEmpty {
            let onlyMine = SportsFavoritesStore.shared.showsOnlyMine, mine = store.upcoming(nil).filter(store.follows)
            let live = store.live(nil).filter { !onlyMine || store.follows($0) }
            let soon = mine.isEmpty && !onlyMine ? store.upcoming(nil) : mine
            VStack(alignment: .leading, spacing: SportsGap.heading) {
                if Studio.on { SportsSectionTitle(title: "Esports", note: live.isEmpty ? "Teams, rankings, streams" : "\(live.count) live", route: .esportsHub) } else { NavigationLink(value: SportsRoute.esportsHub) {
                    HStack(spacing: 8) {
                        Text("Esports").font(.sportsHeading(21, weight: .medium)).foregroundStyle(Color.ink)
                        if !live.isEmpty { Text("\(live.count) LIVE").font(.system(size: 10.5, weight: .sportsHeavy)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3).background(Color.danger, in: Capsule()) }
                        Spacer()
                        Text("Teams, rankings, streams").font(.system(size: 13)).foregroundStyle(Color.inkMuted)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
                    }
                    .padding(.horizontal, Spacing.page).frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain) }
                if !live.isEmpty || !soon.isEmpty { SportsEsportsRail(name: nil, matches: Array((live + soon).prefix(16))) }
            }
        }
    }
}

// MARK: - Rails

struct SportsEsportsHeading: View {
    let title: String
    var note: String? = nil
    var body: some View {
        if Studio.on { SportsSectionTitle(title: title, note: note) } else { classic }
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.sportsHeading(21, weight: .medium)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            if let note { Text(note).font(.system(size: 13)).foregroundStyle(Color.inkSubtle).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, Spacing.page)
    }
}

struct SportsEsportsRail: View {
    let name: String?
    var note: String? = nil
    let matches: [SportsEsportsMatch]

    var body: some View {
        VStack(alignment: .leading, spacing: SportsGap.heading) {
            if let name { SportsEsportsHeading(title: name, note: note) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: SportsGap.rail) {
                    ForEach(matches) { m in
                        NavigationLink(value: SportsRoute.esports(m)) { SportsEsportsRow(match: m).frame(width: Studio.on ? 290 : 278).sportsCard() }
                            .buttonStyle(.pressScale)
                            .contextMenu { SportsEsportsMenu(match: m) }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

struct SportsEsportsMenu: View {
    let match: SportsEsportsMatch
    var body: some View {
        if match.state == .upcoming, match.start > Date() {
            let on = SportsReminders.shared.isSet(match)
            Button { Task { await SportsReminders.shared.toggle(match) } } label: { Label(on ? "Cancel reminder" : "Remind me", systemImage: on ? "bell.slash" : "bell") }
        }
        ForEach(match.teams.filter(\.isDecided), id: \.name) { team in
            let club = SportsEsportsStore.shared.filled(team.club(match.title)), on = SportsEsportsStore.shared.follows(club)
            Button { SportsEsportsStore.shared.toggle(club); Haptics.success() } label: { Label(on ? "Unfollow \(team.name)" : "Follow \(team.name)", systemImage: on ? "star.slash" : "star") }
        }
    }
}

struct SportsEsportsRow: View {
    let match: SportsEsportsMatch
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        if Studio.on { studio } else { classic }
    }

    private var studio: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(match.title.shortName).foregroundStyle(Color.inkSubtle).lineLimit(1)
                Spacer(minLength: 4)
                if store.follows(match) { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color.inkMuted).accessibilityLabel("Your team") }
                if match.state == .live { SportsLivePill() }
                else if match.start > Date(timeIntervalSince1970: 0) {
                    Text(match.state == .upcoming ? SportsFormat.start(match.start) : SportsFormat.day(match.start)).monospacedDigit().foregroundStyle(Color.inkMuted).lineLimit(1)
                }
            }
            .font(.studio(Studio.metaSize))
            VStack(spacing: 10) { ForEach(Array(match.teams.enumerated()), id: \.offset) { _, team in studioSide(team) } }
            Text([match.eventName, match.stage, match.bestOf.map { "Best of \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                .font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func studioSide(_ team: SportsEsportsTeam) -> some View {
        let hidden = SportsSettings.shared.hidesScores
        let lost = team.winner == false && match.state == .recent && !hidden
        return HStack(spacing: 10) {
            SportsLogo(url: store.filled(team.club(match.title)).logoURL, name: team.name, size: 24)
            Text(team.isDecided ? team.name : "To be decided").font(.studio(Studio.bodySize, .medium)).lineLimit(1)
            Spacer(minLength: 6)
            if let score = team.score, match.state != .upcoming { Text(hidden ? "•" : "\(score)").font(.studio(16, .semibold)).monospacedDigit() }
        }
        .foregroundStyle(lost || !team.isDecided ? Color.inkMuted : Color.ink)
    }

    @ViewBuilder
    private var classic: some View {
        let hidden = SportsSettings.shared.hidesScores
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(match.title.shortName).fontWeight(.sportsBold).foregroundStyle(match.title.accent)
                if store.follows(match) { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Color.accent).accessibilityLabel("Your team") }
                Spacer()
                if match.state == .live { Text("LIVE").fontWeight(.sportsHeavy).foregroundStyle(Color.danger) }
                else if match.start > Date(timeIntervalSince1970: 0) { Text(match.state == .upcoming ? SportsFormat.start(match.start) : SportsFormat.day(match.start)) }
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.inkSubtle)
            ForEach(Array(match.teams.enumerated()), id: \.offset) { _, t in
                let lost = t.winner == false && match.state == .recent && !hidden
                HStack(spacing: 10) {
                    SportsLogo(url: store.filled(t.club(match.title)).logoURL, name: t.name, size: 24)
                    Text(t.isDecided ? t.name : "To be decided").font(.system(size: 15, weight: lost ? .medium : .semibold)).lineLimit(1)
                    Spacer()
                    if let s = t.score, match.state != .upcoming { Text(hidden ? "•" : "\(s)").font(.system(size: 16, weight: .sportsBold)).monospacedDigit() }
                }
                .foregroundStyle(lost || !t.isDecided ? Color.inkMuted : Color.ink)
            }
            Text([match.eventName, match.stage, match.bestOf.map { "Best of \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(1)
        }
        .padding(14).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Matches stacked in one card, for the schedule.
struct SportsEsportsMatchList: View {
    let matches: [SportsEsportsMatch]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(matches) { m in
                NavigationLink(value: SportsRoute.esports(m)) { SportsEsportsRow(match: m) }.buttonStyle(.plain).contextMenu { SportsEsportsMenu(match: m) }
                if m.id != matches.last?.id { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
            }
        }
        .sportsCard().padding(.horizontal, Spacing.page)
    }
}

/// Followed esports teams, or the best ranked ones to pick from.
struct SportsEsportsTeamsRail: View {
    let title: SportsEsportsTitle?
    /// Keeps the offers on screen while several teams are being picked.
    var isPicking = false
    @State private var store = SportsEsportsStore.shared
    @State private var board = SportsBoardStore.shared

    var body: some View {
        let mine = isPicking ? [] : store.teams.filter { title == nil || $0.title == title }
        let offers = mine.isEmpty ? store.suggestions(title.map { [$0] } ?? board.esportsTitles) : []
        if !mine.isEmpty || !offers.isEmpty {
            VStack(alignment: .leading, spacing: SportsGap.heading) {
                SportsEsportsHeading(title: isPicking ? "Esports teams" : mine.isEmpty ? "Follow your teams" : "Your esports teams", note: mine.isEmpty ? "Tap a team. Its matches come first from then on." : nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: SportsGap.rail) {
                        if mine.isEmpty { ForEach(offers.prefix(30)) { SportsEsportsFollowTile(club: $0).frame(width: 104) } }
                        ForEach(mine) { SportsEsportsTeamTile(club: $0) }
                        NavigationLink(value: SportsRoute.esportsPicker(title)) {
                            VStack(spacing: 8) {
                                Image(systemName: mine.isEmpty ? "magnifyingglass" : "plus").font(.system(size: Studio.on ? 18 : 22, weight: Studio.on ? .medium : .semibold))
                                Text(mine.isEmpty ? "All teams" : "Add").font(.system(size: 13, weight: .medium))
                            }
                            .foregroundStyle(Color.inkMuted).frame(width: 92, height: mine.isEmpty ? 128 : 168)
                            .background(Color.surface, in: RoundedRectangle(cornerRadius: Studio.on ? 12 : Radius.xl, style: .continuous))
                        }
                        .buttonStyle(.pressScale)
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// A crest that follows or unfollows its team when tapped.
struct SportsEsportsFollowTile: View {
    let club: SportsEsportsClub
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        let on = store.follows(club)
        Button { Haptics.select(); store.toggle(club) } label: {
            VStack(spacing: 6) {
                SportsLogo(url: club.logoURL, name: club.name, size: 48).frame(height: 56)
                Text(club.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                Text(club.title.shortName).font(.system(size: Studio.on ? Studio.microSize : 10, weight: Studio.on ? .regular : .bold)).foregroundStyle(club.title.label)
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 128)
            .background(on ? (Studio.on ? Color.elevated : Color.accentSoft) : Color.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Studio.on ? Color.clear : on ? Color.accent : Color.edgeSoft, lineWidth: on ? 1.5 : 1))
            .overlay(alignment: .topTrailing) { Image(systemName: on ? "star.fill" : "star").font(.system(size: 12)).foregroundStyle(on ? Color.accent : Color.inkSubtle).padding(9) }
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel("\(club.name), \(club.title.name)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A followed esports team: rank, form, and its match now or next.
struct SportsEsportsTeamTile: View {
    let club: SportsEsportsClub
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        let team = store.filled(club), row = store.rankings[club.title]?.row(for: club), next = store.next(for: club), results = store.results(for: club)
        let tint = SportsRGB(hex: club.title.accentHex)?.backdrop.color ?? Color.raised, hidden = SportsSettings.shared.hidesScores
        NavigationLink(value: SportsRoute.esportsTeam(club)) {
            if Studio.on { studio } else { VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 11) {
                    SportsLogo(url: team.logoURL, name: team.name, size: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(team.name).font(.system(size: 15, weight: .sportsBold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                        Text([club.title.shortName, row.map { "#\($0.rank) in the world" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if !hidden { SportsEsportsForm(club: club, results: Array(results.prefix(5))) }
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    if let next, let side = next.side(of: club) {
                        line(side.other, next.state == .live ? (hidden ? "Playing" : "\(side.mine.score ?? 0)–\(side.other.score ?? 0)") + " vs \(side.other.name)" : "vs \(side.other.isDecided ? side.other.name : "TBD")", next.state == .live ? "LIVE" : SportsFormat.start(next.start))
                    } else { Text("No match scheduled yet").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).frame(maxWidth: .infinity, alignment: .leading) }
                    if !hidden, next?.state != .live, let last = results.first, let side = last.side(of: club) {
                        line(side.other, "\(side.mine.winner == true ? "W" : "L") \(side.mine.score ?? 0)–\(side.other.score ?? 0) vs \(side.other.name)", SportsFormat.day(last.start))
                    }
                }
            }
            .padding(14).frame(width: 250, height: 168, alignment: .topLeading)
            .background { ZStack { Color(white: 0.09); LinearGradient(colors: [tint.opacity(0.75), tint.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing) } }
            .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous).strokeBorder(next?.state == .live ? Color.danger : .white.opacity(0.08), lineWidth: next?.state == .live ? 1.5 : 1))
            .accessibilityElement(children: .combine) }
        }
        .buttonStyle(.pressScale)
        .contextMenu { Button("\(store.follows(club) ? "Unfollow" : "Follow") \(club.name)", systemImage: store.follows(club) ? "star.slash" : "star") { store.toggle(club) } }
    }

    private var studio: some View {
        let team = store.filled(club), row = store.rankings[club.title]?.row(for: club), next = store.next(for: club), results = store.results(for: club)
        let hidden = SportsSettings.shared.hidesScores
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SportsLogo(url: team.logoURL, name: team.name, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(team.name).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.85)
                    Text([club.title.shortName, row.map { "#\($0.rank) in the world" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).lineLimit(1)
                }
                Spacer(minLength: 0)
                if next?.state == .live { SportsLivePill() }
            }
            if !hidden { SportsEsportsForm(club: club, results: Array(results.prefix(5))) }
            Spacer(minLength: 0)
            VStack(spacing: 7) {
                if let next, let side = next.side(of: club) {
                    let score = hidden ? "Playing" : "\(side.mine.score ?? 0)–\(side.other.score ?? 0)"
                    studioLine(side.other, next.state == .live ? "\(score) vs \(side.other.name)" : "vs \(side.other.isDecided ? side.other.name : "TBD")", next.state == .live ? "Now" : SportsFormat.start(next.start))
                } else { Text("No match scheduled yet").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle).frame(maxWidth: .infinity, alignment: .leading) }
                if !hidden, next?.state != .live, let last = results.first, let side = last.side(of: club) {
                    studioLine(side.other, "\(side.mine.winner == true ? "W" : "L") \(side.mine.score ?? 0)–\(side.other.score ?? 0) vs \(side.other.name)", SportsFormat.day(last.start))
                }
            }
        }
        .padding(14).frame(width: 270, height: 168, alignment: .topLeading)
        .studioGroup()
        .accessibilityElement(children: .combine)
    }

    private func studioLine(_ other: SportsEsportsTeam, _ text: String, _ detail: String) -> some View {
        HStack(spacing: 8) {
            SportsLogo(url: store.filled(other.club(club.title)).logoURL, name: other.name, size: 18)
            Text(text).font(.studio(Studio.metaSize, .medium)).foregroundStyle(Color.ink).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 4)
            Text(detail).font(.studio(12)).foregroundStyle(Color.inkSubtle).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func line(_ other: SportsEsportsTeam, _ text: String, _ detail: String) -> some View {
        HStack(spacing: 7) {
            SportsLogo(url: store.filled(other.club(club.title)).logoURL, name: other.name, size: 17)
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 4)
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// Last results, newest first.
struct SportsEsportsForm: View {
    let club: SportsEsportsClub
    let results: [SportsEsportsMatch]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(results) { m in
                let won = m.side(of: club)?.mine.winner == true
                if Studio.on { SportsResultMark(letter: won ? "W" : "L", won: won) } else { Text(won ? "W" : "L").font(.system(size: 10.5, weight: .sportsHeavy)).foregroundStyle(.white).frame(width: 18, height: 18)
                    .background(won ? Color(red: 0.16, green: 0.55, blue: 0.33) : Color(red: 0.72, green: 0.22, blue: 0.22), in: RoundedRectangle(cornerRadius: 5, style: .continuous)) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last results, newest first: " + results.map { $0.side(of: club)?.mine.winner == true ? "won" : "lost" }.joined(separator: ", "))
    }
}

/// Official Twitch channels on air now, with the picture Twitch is showing.
struct SportsTwitchRail: View {
    let titles: [SportsEsportsTitle]
    let watch: (SportsTwitchChannel) -> Void
    @State private var store = SportsEsportsStore.shared

    var body: some View {
        let live = SportsTwitch.channels.filter { c in store.liveChannels?.contains(c.login) == true && c.titles.contains(where: titles.contains) }
        if !live.isEmpty {
            VStack(alignment: .leading, spacing: SportsGap.heading) {
                SportsEsportsHeading(title: "On Twitch now", note: "Official channels, sometimes with reruns")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SportsGap.rail) {
                        ForEach(live) { channel in
                            Button { watch(channel) } label: {
                                if Studio.on { studioCard(channel) } else { VStack(alignment: .leading, spacing: 8) {
                                    RemoteImage(url: channel.preview(), maxPoints: 280) { Color.elevated }.frame(width: 248, height: 140)
                                        .overlay(alignment: .topLeading) {
                                            Text("ON AIR").font(.system(size: 10, weight: .sportsHeavy)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3).background(Color.danger, in: Capsule()).padding(8)
                                        }
                                        .overlay { Image(systemName: "play.fill").font(.system(size: 18)).foregroundStyle(.white).frame(width: 46, height: 46).background(.black.opacity(0.55), in: Circle()) }
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                    Text(channel.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                                }
                                .frame(width: 248) }
                            }
                            .buttonStyle(.pressScale)
                            .contextMenu { Button("Open in the Twitch app", systemImage: "arrow.up.forward.app") { openTwitchApp(channel) } }
                            .accessibilityLabel("Watch \(channel.name) on Twitch")
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
        }
    }
}

extension SportsTwitchRail {
    fileprivate func studioCard(_ channel: SportsTwitchChannel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.surface
                .overlay { RemoteImage(url: channel.preview(), maxPoints: 420) { Color.elevated } }
                .frame(width: 270, height: 152)
                .overlay(alignment: .topLeading) { SportsLivePill(text: "On air").padding(9) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(channel.name).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
        }
        .frame(width: 270, alignment: .leading)
    }
}

/// The top five of a game's ranking.
struct SportsEsportsRankCard: View {
    let title: SportsEsportsTitle
    @State private var store = SportsEsportsStore.shared
    var body: some View {
        if let ranking = store.rankings[title], !ranking.rows.isEmpty {
            VStack(alignment: .leading, spacing: SportsGap.heading) {
                if Studio.on { SportsSectionTitle(title: "\(title.name) rankings", note: ranking.source, route: .esportsRanking(title)) } else { HStack(alignment: .firstTextBaseline) {
                    SportsEsportsHeading(title: "\(title.name) rankings", note: ranking.source)
                    Spacer()
                    NavigationLink("See all", value: SportsRoute.esportsRanking(title)).font(.system(size: 14, weight: .semibold)).tint(Color.accent).padding(.trailing, Spacing.page)
                } }
                VStack(spacing: 0) {
                    ForEach(ranking.rows.prefix(5)) { row in
                        NavigationLink(value: SportsRoute.esportsTeam(store.filled(row.club))) { SportsEsportsRankRow(row: row) }.buttonStyle(.plain)
                        if row.id != ranking.rows.prefix(5).last?.id { Divider().overlay(Color.edgeSoft).padding(.leading, 14) }
                    }
                }
                .sportsPlainList()
            }
        }
    }
}

struct SportsEsportsRankRow: View {
    let row: SportsEsportsRanking.Row
    @State private var store = SportsEsportsStore.shared
    var body: some View {
        let club = store.filled(row.club), mine = store.follows(club)
        HStack(spacing: 10) {
            Text("\(row.rank)").font(.system(size: 16, weight: .sportsHeavy)).monospacedDigit().foregroundStyle(Color.ink).frame(width: 30, alignment: .trailing).minimumScaleFactor(0.7)
            Group {
                if let change = row.change, change != 0 {
                    HStack(spacing: 1) { Image(systemName: change > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 7)); Text("\(abs(change))") }
                        .foregroundStyle(change > 0 ? Color.success : Color.danger).accessibilityElement().accessibilityLabel(change > 0 ? "up \(change)" : "down \(-change)")
                } else { Text("–").foregroundStyle(Color.inkSubtle).accessibilityHidden(true) }
            }
            .font(.system(size: 11, weight: .sportsBold)).monospacedDigit().frame(width: 26)
            SportsLogo(url: club.logoURL, name: club.name, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(club.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                if !club.region.isEmpty { Text(club.region).font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(1) }
            }
            Spacer(minLength: 6)
            if mine { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Color.accent).accessibilityLabel("Following") }
            VStack(alignment: .trailing, spacing: 1) {
                Text(row.points, format: .number).font(.system(size: 14, weight: .sportsBold)).foregroundStyle(Color.ink)
                if let w = row.wins, let l = row.losses { Text("\(w)–\(l)").font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle) }
            }
            .monospacedDigit()
        }
        .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 9).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct SportsEsportsEventRail: View {
    let title: SportsEsportsTitle
    @State private var store = SportsEsportsStore.shared
    var body: some View {
        if let events = store.events[title], !events.isEmpty {
            VStack(alignment: .leading, spacing: SportsGap.heading) {
                SportsEsportsHeading(title: "\(title.shortName) events", note: "Groups and brackets")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: SportsGap.rail) {
                        ForEach(events.prefix(16)) { event in
                            NavigationLink(value: SportsRoute.esportsEvent(event)) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(event.isOn ? "On now" : event.isOver ? "Finished" : "Coming up").font(.system(size: 11.5, weight: .sportsBold)).foregroundStyle(event.isOn ? Color.danger : title.label)
                                    Text(event.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                    Text("\(event.start.formatted(.dateTime.month(.abbreviated).day())) to \(event.end.formatted(.dateTime.month(.abbreviated).day()))").font(.system(size: 12)).foregroundStyle(Color.inkMuted)
                                }
                                .padding(14).frame(width: Studio.on ? 220 : 196, alignment: .leading).sportsCard()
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
}
