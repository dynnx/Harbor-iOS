import SwiftUI

// MARK: - Christmas Day

/// On the Sports page from 1 to 25 December, for anyone who watches basketball or football.
struct SportsChristmasGamesSection: View {
    @State private var games: [SportsGame] = []
    @State private var reminders = SportsReminders.shared

    var body: some View {
        // A stack, not a Group: a Group with nothing in it never appears, so its task would never run.
        VStack(spacing: 0) {
            if !games.isEmpty {
                VStack(alignment: .leading, spacing: SportsGap.heading) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Studio.on ? "Christmas Day games" : "🎄 Christmas Day games").font(.display(19)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                            Text(note).font(.system(size: 12.5)).foregroundStyle(Color.inkSubtle)
                        }
                        Spacer()
                        let upcoming = games.filter { $0.state == .pre && $0.start.map { $0 > Date() } ?? false }
                        if !upcoming.isEmpty {
                            let allSet = upcoming.allSatisfy(reminders.isSet)
                            Button(allSet ? "Reminders on" : "Remind me", systemImage: allSet ? "bell.fill" : "bell") {
                                Task { for game in upcoming where reminders.isSet(game) == allSet { await reminders.toggle(game) } }
                            }
                            .font(.system(size: 13, weight: Studio.on ? .medium : .semibold)).frame(minHeight: Studio.on ? 44 : nil).tint(allSet ? Color.accent : Color.inkMuted)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                    SportsGameList(games: games, showsLeague: true)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                let found = await SportsSpecials.christmasGames()
                if !found.isEmpty { games = found }
                try? await Task.sleep(for: .seconds(found.contains(where: \.isLive) ? 30 : 600))
            }
        }
    }

    private var note: String {
        let nba = games.filter { $0.league == "NBA" }.count, nfl = games.filter { $0.league == "NFL" }.count
        return [nba > 0 ? "\(nba) NBA" : nil, nfl > 0 ? "\(nfl) NFL" : nil].compactMap { $0 }.joined(separator: " and ") + " games on the 25th"
    }
}

// MARK: - Playoffs

/// The way into the playoff pages, December to mid-February.
struct SportsPlayoffsCard: View {
    var body: some View {
        NavigationLink(value: SportsRoute.playoffs) {
            HStack(spacing: 12) {
                Image(systemName: "trophy.fill").font(.system(size: Studio.on ? 17 : 20)).foregroundStyle(Studio.on ? Color.inkMuted : Color.harborGold)
                    .frame(width: 40, height: 40).background(Studio.on ? Color.elevated : Color.harborGold.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Playoff picture").font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Color.ink)
                    Text("The NFL race and the College Football Playoff bracket").font(.system(size: 13)).foregroundStyle(Color.inkMuted).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.inkSubtle)
            }
            .padding(14).sportsCard()
        }
        .buttonStyle(.pressScale)
        .padding(.horizontal, Spacing.page)
    }
}

struct SportsPlayoffsView: View {
    enum Tab: String, CaseIterable { case nfl = "NFL", college = "College" }
    @State private var tab: Tab = .nfl
    @State private var race: [SportsPlayoffConference]?
    @State private var bracket: [SportsBracketRound]?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Studio.on ? 24 : 18) {
                if Studio.on { StudioTabs(options: Tab.allCases.map { ($0, $0.rawValue) }, selection: $tab) } else {
                    HarborSegments("League", selection: $tab, options: Tab.allCases.map { ($0, $0.rawValue) })
                        .padding(.horizontal, Spacing.page)
                }
                if tab == .nfl { nfl } else { college }
            }
            .padding(.top, 8).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Playoff picture").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        async let r = try? SportsSpecials.nflRace()
        async let b = try? SportsSpecials.collegePlayoff()
        let (race, bracket) = await (r, b)
        self.race = race ?? self.race ?? []
        self.bracket = bracket ?? self.bracket ?? []
        failed = race == nil && bracket == nil
    }

    // MARK: NFL

    @ViewBuilder
    private var nfl: some View {
        if let race {
            if race.isEmpty { empty } else {
                Text("Seeds 1 to 7 in each conference make the playoffs; only the 1 seed skips the first round.")
                    .font(.system(size: 13)).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page).fixedSize(horizontal: false, vertical: true)
                ForEach(race) { conference in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(conference.name).font(.display(19)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(conference.inToday) { row($0); if Studio.on, $0.id != conference.inToday.last?.id { SportsLine().padding(.horizontal, 8) } }
                            if !conference.hunting.isEmpty {
                                Text("In the hunt").font(.system(size: 12, weight: .semibold)).textCase(Studio.on ? nil : .uppercase).foregroundStyle(Color.inkSubtle)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Studio.on ? 8 : 12).padding(.top, 12).padding(.bottom, 4)
                                ForEach(conference.hunting) { row($0); if Studio.on, $0.id != conference.hunting.last?.id { SportsLine().padding(.horizontal, 8) } }
                            }
                        }
                        .sportsCard(fill: Studio.on ? .clear : .surface).padding(.horizontal, Studio.on ? -8 : 0)
                    }
                    .padding(.horizontal, Spacing.page)
                }
            }
        } else { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
    }

    private func row(_ team: SportsPlayoffTeam) -> some View {
        let mine = SportsFavoritesStore.shared.teams.contains { $0.leagueKey == "NFL" && $0.id == team.id }
        return HStack(spacing: 10) {
            Text(team.seed <= 7 ? "\(team.seed)" : "–").font(.system(size: 14, weight: .sportsBold, design: .sportsRounded)).foregroundStyle(team.seed == 1 ? (Studio.on ? Color.ink : Color.harborGold) : Color.inkMuted).frame(width: 20)
            SportsLogo(url: URL(string: team.logo), name: team.name, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(team.name).font(.system(size: 14.5, weight: mine ? .sportsBold : .medium)).foregroundStyle(Color.ink).lineLimit(1)
                if let clinch = team.clinch { Text(clinch).font(.system(size: 11.5)).foregroundStyle(Color.success).lineLimit(1) }
            }
            Spacer(minLength: 4)
            Text(team.record).font(.system(size: 14).monospacedDigit()).foregroundStyle(Color.inkMuted)
        }
        .padding(.horizontal, Studio.on ? 8 : 12).padding(.vertical, Studio.on ? 10 : 8)
        .background(mine ? (Studio.on ? Color.surface : Color.accentSoft) : .clear, in: RoundedRectangle(cornerRadius: Studio.on ? 10 : 0, style: .continuous))
    }

    // MARK: College

    @ViewBuilder
    private var college: some View {
        if let bracket {
            if bracket.isEmpty { empty } else {
                Text("Twelve teams. The first round is played at the higher seed's stadium, then the bowls take over.")
                    .font(.system(size: 13)).foregroundStyle(Color.inkMuted).padding(.horizontal, Spacing.page).fixedSize(horizontal: false, vertical: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(bracket) { round in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(round.name).font(.system(size: 13, weight: .semibold)).textCase(Studio.on ? nil : .uppercase).foregroundStyle(Color.inkSubtle)
                                ForEach(round.games, id: \.uid) { game in
                                    NavigationLink(value: SportsRoute.game(game)) { SportsBracketCard(game: game) }.buttonStyle(.pressScale)
                                }
                            }
                            .frame(width: 230)
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .scrollClipDisabled()
            }
        } else { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
    }

    private var empty: some View {
        EmptyStateView(symbol: failed ? "wifi.exclamationmark" : "trophy", title: failed ? "No answer from the scores service" : "Nothing yet",
                       message: failed ? "Pull down to try again." : "This fills in once the season reaches the playoffs.")
            .frame(minHeight: 260)
    }
}

/// One playoff game: both teams, the score once it starts, and the bowl.
struct SportsBracketCard: View {
    let game: SportsGame
    private var spoils: Bool { !SportsSettings.shared.hidesScores }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            side(game.away)
            side(game.home)
            HStack(spacing: 4) {
                if game.isLive, Studio.on { SportsLivePill() } else if game.isLive { Text("LIVE").font(.system(size: 10, weight: .sportsHeavy)).foregroundStyle(Color.danger) }
                Text(when).font(.system(size: 11.5)).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
            if let bowl = game.context?.name, !bowl.isEmpty {
                Text(bowl).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Studio.on ? Color.inkMuted : Color.harborGold).lineLimit(1)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).sportsCard()
    }

    private var when: String {
        if game.state == .pre, let start = game.start { return start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()) }
        return game.detail
    }

    private func side(_ s: SportsSide) -> some View {
        HStack(spacing: 8) {
            SportsLogo(url: URL(string: s.logo), name: s.name.isEmpty ? "TBD" : s.name, size: 20)
            if let rank = s.rank { Text("\(rank)").font(.system(size: 11, weight: .sportsBold)).foregroundStyle(Color.inkSubtle) }
            Text(s.name.isEmpty || s.name == "TBD" ? "To be decided" : s.name).font(.system(size: 13.5, weight: s.winner ? .sportsBold : .medium))
                .foregroundStyle(s.name.isEmpty || s.name == "TBD" ? Color.inkSubtle : Color.ink).lineLimit(1)
            Spacer(minLength: 2)
            if game.state != .pre, spoils { Text(s.score).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(s.winner ? Color.ink : Color.inkMuted) }
        }
    }
}

// MARK: - Skating results

/// The four podiums of a finished figure skating event.
struct SportsSkatingPodiumView: View {
    let event: SportsSkatingEvent
    let podiums: [SportsSkatingPodium]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(Studio.on ? "\(event.city), \(event.dates)" : "\(event.flag) \(event.city) · \(event.dates)").font(.system(size: 14)).foregroundStyle(Color.inkMuted)
                    if SportsSettings.shared.hidesScores {
                        Text("Results are hidden while \"Hide scores\" is on.").font(.system(size: 14)).foregroundStyle(Color.inkMuted)
                    } else {
                        ForEach(podiums, id: \.category) { podium in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(podium.category).font(.display(18)).foregroundStyle(Color.ink)
                                ForEach(Array(podium.places.enumerated()), id: \.offset) { index, place in
                                    HStack(spacing: 10) {
                                        if Studio.on { Text("\(index + 1)").font(.studio(Studio.bodySize, .semibold)).monospacedDigit().foregroundStyle(index == 0 ? Color.ink : Color.inkSubtle).frame(width: 18, alignment: .leading) }
                                        else { Text(["🥇", "🥈", "🥉"][index]).font(.system(size: 20)) }
                                        Text(place.name).font(.system(size: 15, weight: index == 0 ? .semibold : .regular)).foregroundStyle(Color.ink)
                                        Spacer(minLength: 4)
                                        Text(place.nation).font(Studio.on ? .studio(Studio.metaSize) : .system(size: 12.5, weight: .semibold).monospaced()).foregroundStyle(Color.inkMuted)
                                    }
                                }
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading).sportsCard()
                        }
                    }
                    Link("Results from Wikipedia (CC BY-SA)", destination: SportsSkatingResults.pageURL).font(.system(size: 12.5)).tint(Color.inkSubtle)
                }
                .padding(Spacing.page)
            }
            .harborBackground()
            .navigationTitle(event.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.canvas)
    }
}
