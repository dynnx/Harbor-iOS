import SwiftUI

/// Find any team or player and follow them.
struct SportsSearchView: View {
    @State private var text = ""
    @State private var results: SportsSearchResults?
    @State private var searching = false
    @State private var failed = false
    @State private var esports = SportsEsportsStore.shared

    private var esportsClubs: [SportsEsportsClub] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count > 1 else { return [] }
        return SportsBoardStore.shared.esportsTitles.flatMap(esports.clubs).filter { $0.name.localizedStandardContains(query) }
    }

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    private var foundGames: [SportsGame] {
        query.count < 2 ? [] : Array(SportsFightCards.collapsed(SportsBoardStore.shared.all).filter { SportsScheduleView.matches($0, query) }.prefix(8))
    }
    private var foundLeagues: [SportsLeague] {
        query.count < 2 ? [] : Array(SportsLeagueCatalog.leagues.filter { $0.name.localizedStandardContains(query) }.prefix(6))
    }

    private static let ideas = [("soccer", "Arsenal"), ("soccer", "Real Madrid"), ("soccer", "Barcelona"), ("basketball", "Lakers"), ("basketball", "Celtics"), ("football", "Chiefs"), ("football", "Cowboys"),
                                ("baseball", "Yankees"), ("baseball", "Dodgers"), ("hockey", "Maple Leafs"), ("hockey", "Rangers")]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Studio.on ? 18 : 16) {
                if !esportsClubs.isEmpty {
                    Text("Esports teams").font(.sportsHeading(20)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) { ForEach(esportsClubs.prefix(30)) { SportsEsportsFollowTile(club: $0).frame(width: 108) } }.padding(.horizontal, Spacing.page)
                    }
                }
                if !text.isEmpty { SportsSearchExtras(games: foundGames, leagues: foundLeagues) }
                if let r = results, !text.isEmpty {
                    if r.isEmpty, !searching, esportsClubs.isEmpty, foundGames.isEmpty, foundLeagues.isEmpty {
                        EmptyStateView(symbol: failed ? "wifi.exclamationmark" : "magnifyingglass", title: failed ? "Search didn't answer" : "Nothing found",
                                       message: failed ? "Check your connection and try again." : "Try the full name of a team or player.").frame(minHeight: 300)
                    }
                    if !r.teams.isEmpty {
                        Text("Teams").font(.sportsHeading(20)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page)
                        VStack(spacing: 0) { ForEach(r.teams, id: \.uid) { SportsTeamRow(team: $0, note: SportsLeagueCatalog.league(key: $0.leagueKey)?.name) } }.sportsCard().padding(.horizontal, Spacing.page)
                    }
                    if !r.players.isEmpty {
                        Text("Players").font(.sportsHeading(20)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page)
                        VStack(spacing: 0) {
                            ForEach(r.players) { p in
                                NavigationLink(value: SportsRoute.player(id: p.id, name: p.name, leagueKey: p.leagueKey)) {
                                    HStack(spacing: 12) {
                                        SportsLogo(url: URL(string: p.image), name: p.name, size: 36, portrait: true)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(p.name).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.ink)
                                            Text(p.detail).font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 8).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .sportsCard().padding(.horizontal, Spacing.page)
                    }
                } else if text.isEmpty {
                    Text("Try").font(.sportsHeading(20)).foregroundStyle(Color.ink).padding(.horizontal, Spacing.page)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
                        ForEach(Self.ideas.filter { SportsFavoritesStore.shared.groups.contains($0.0) }, id: \.1) { _, idea in Chip(title: idea, isSelected: false) { text = idea } }
                    }
                    .padding(.horizontal, Spacing.page)
                    if !SportsBoardStore.shared.esportsTitles.isEmpty {
                        NavigationLink(value: SportsRoute.esportsPicker(nil)) { Label("Browse esports teams", systemImage: Studio.on ? "gamecontroller" : "gamecontroller.fill") }.buttonStyle(GlassPillStyle()).padding(.horizontal, Spacing.page)
                    }
                }
            }
            .padding(.top, 10).padding(.bottom, 40)
        }
        .harborBackground()
        .navigationTitle("Search sports")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Team, player, game or league")
        .autocorrectionDisabled()
        .task { for title in SportsBoardStore.shared.esportsTitles { await esports.loadRanking(title) } }
        .task(id: text) {
            let query = text.trimmingCharacters(in: .whitespaces)
            guard query.count > 1 else { results = nil; return }
            searching = true; defer { searching = false }
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            do {
                let found = try await SportsESPNClient.shared.search(query)
                if !Task.isCancelled { results = found; failed = false }
            } catch { if !Task.isCancelled { results = SportsSearchResults(); failed = true } }
        }
    }
}

/// Which leagues to show, kick-off alerts, hidden scores.
struct SportsManageView: View {
    @State private var favorites = SportsFavoritesStore.shared
    @State private var settings = SportsSettings.shared
    @State private var reminders = SportsReminders.shared
    @State private var query = ""

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    NavigationLink(value: SportsRoute.choose) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sports you watch")
                            Text((SportsBoardStore.shared.esportsTitles.map(\.shortName) + SportsLeagueCatalog.populatedGroups.filter { favorites.groups.contains($0.key) }.map(\.name) + favorites.watchedCalendars.map(\.title)).joined(separator: ", "))
                                .font(.footnote).foregroundStyle(Color.inkMuted)
                        }
                    }
                    Toggle("Only my teams", isOn: Binding(get: { favorites.onlyMyTeams }, set: { favorites.onlyMyTeams = $0 }))
                } footer: { Text("Only my teams leaves out every game without a team you follow.") }
                .harborRows()
                Section {
                    ForEach(SportsPageRow.allCases) { row in Toggle(row.name, isOn: Binding(get: { favorites.shows(row) }, set: { favorites.set(row, shown: $0) })) }
                } header: {
                    SettingsHeader("On the Sports page")
                }
                .harborRows()
                Section {
                    Toggle("Alerts before my teams play", isOn: Binding(get: { reminders.followsTeams }, set: { on in Task { await reminders.setFollowsTeams(on) } }))
                    Picker("Remind me", selection: Binding(get: { reminders.defaultLead }, set: { lead in Task { await reminders.setDefaultLead(lead) } })) {
                        ForEach(SportsReminderLead.allCases) { Text($0.name).tag($0) }
                    }
                    NavigationLink(value: SportsRoute.liveAlerts) { LabeledContent("Twitch live alerts", value: SportsLiveAlerts.shared.followed.isEmpty ? "Off" : "\(SportsLiveAlerts.shared.followed.count)") }
                    Toggle("Hide scores until I tap", isOn: $settings.hidesScores)
                    if !ParentalStore.shared.hasPin { 
                        Toggle("Show betting odds", isOn: $settings.showsOdds)
                        Toggle("Show prediction market odds", isOn: $settings.showsMarketOdds)
                    }
                } footer: {
                    Text(reminders.denied ? "Notifications are off for Harbor. You can allow them in the Settings app."
                         : "A single game can have its own reminder time. Harbor queues the next two weeks each time you open Sports. Prediction market odds come from Polymarket and are for information only.")
                }
                .harborRows()
                if !favorites.teams.isEmpty {
                    Section {
                        ForEach(favorites.teams, id: \.uid) { team in
                            HStack(spacing: 12) {
                                SportsLogo(url: team.logoURL, name: team.name, size: 26)
                                Text(team.name)
                                Spacer()
                                Text(SportsLeagueCatalog.league(key: team.leagueKey)?.tag ?? "").font(.footnote).foregroundStyle(Color.inkSubtle)
                            }
                            .swipeActions { Button("Unfollow", role: .destructive) { favorites.toggle(team: team) } }
                        }
                    } header: {
                        SettingsHeader("Your teams")
                    }
                    .harborRows()
                }
                Section {
                    NavigationLink(value: SportsRoute.esportsPicker(nil)) {
                        LabeledContent("Esports teams", value: SportsEsportsStore.shared.teams.isEmpty ? "Add" : "\(SportsEsportsStore.shared.teams.count) followed")
                    }
                    ForEach(SportsEsportsTitle.allCases) { title in
                        Toggle(title.name, isOn: Binding(get: { settings.esportsTitles.contains(title.rawValue) }, set: { on in
                            if on { settings.esportsTitles.append(title.rawValue) } else { settings.esportsTitles.removeAll { $0 == title.rawValue } }
                        }))
                    }
                } header: {
                    SettingsHeader("Esports")
                }
                .harborRows()
            }
            ForEach(SportsLeagueCatalog.populatedGroups) { group in
                let leagues = SportsLeagueCatalog.leagues(in: group.key).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                if !leagues.isEmpty {
                    Section(group.name) {
                        ForEach(leagues) { league in
                            let on = favorites.follows(league: league.key)
                            Button { favorites.toggle(league: league.key); Haptics.select() } label: {
                                HStack(spacing: 12) {
                                    SportsLogo(url: league.logoURL, name: league.name, size: 26)
                                    Text(league.name).foregroundStyle(Color.ink)
                                    Spacer()
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accent : Color.inkSubtle)
                                }
                            }
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .harborRows()
                }
            }
            if query.isEmpty { Button("Go back to the starter leagues") { favorites.resetLeagues() }.harborRows() }
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
        .tint(Color.accent)
        .searchable(text: $query, prompt: "Find a league")
        .navigationTitle("Customize Sports").navigationBarTitleDisplayMode(.inline)
    }
}
