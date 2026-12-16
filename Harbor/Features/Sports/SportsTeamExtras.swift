import SwiftUI

/// A team's season numbers, one group open at a time. Read when the tab opens.
struct SportsTeamStatsTab: View {
    let team: SportsTeam
    @State private var groups: [SportsTeamStatGroup]?
    @State private var open: String?
    @State private var failed = false

    var body: some View {
        Group {
            if let groups, !groups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(groups) { g in Chip(title: g.name, isSelected: (open ?? groups[0].id) == g.id) { open = g.id } } }.padding(.horizontal, Spacing.page)
                }
                if let group = groups.first(where: { $0.id == open }) ?? groups.first {
                    SportsBlock(title: group.name, note: "This season") {
                        ForEach(group.rows) { row in
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.label).foregroundStyle(Color.inkMuted)
                                Spacer(minLength: 12)
                                if !row.rank.isEmpty { Text(row.rank).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.accent) }
                                Text(row.value).fontWeight(.semibold).monospacedDigit().foregroundStyle(Color.ink)
                            }
                            .font(.system(size: 14)).accessibilityElement(children: .combine)
                        }
                    }
                }
            } else if groups != nil {
                EmptyStateView(symbol: "chart.bar", title: "No team numbers", message: "This league doesn't publish season numbers for teams.").frame(minHeight: 240)
            } else if failed {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load the numbers", message: "Check your connection and try again.", actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 240)
            } else { Skeleton().frame(height: 260).padding(.horizontal, Spacing.page) }
        }
        .task { if groups == nil { await load() } }
    }

    private func load() async {
        guard let league = SportsLeagueCatalog.league(key: team.leagueKey) else { groups = []; return }
        failed = false
        do { groups = try await SportsESPNClient.shared.teamStats(teamID: team.id, league: league) } catch { if !Task.isCancelled { failed = true } }
    }
}

/// Where a team comes from, its story and its own pages.
struct SportsTeamAboutTab: View {
    let team: SportsTeam
    @State private var facts: SportsTeamFacts?
    @State private var failed = false
    @State private var all = false

    var body: some View {
        Group {
            if let facts, !facts.isEmpty {
                if !facts.facts.isEmpty {
                    SportsBlock(title: "Facts") {
                        ForEach(facts.facts) { row in
                            HStack(alignment: .top) { Text(row.label).foregroundStyle(Color.inkMuted); Spacer(minLength: 16); Text(row.value).foregroundStyle(Color.ink).multilineTextAlignment(.trailing) }
                                .font(.system(size: 14)).accessibilityElement(children: .combine)
                        }
                    }
                }
                if !facts.about.isEmpty {
                    SportsBlock(title: "History", note: "From TheSportsDB, written by its readers.") {
                        Text(facts.about).font(.system(size: 14)).foregroundStyle(Color.inkMuted).lineSpacing(3).lineLimit(all ? nil : 8)
                        Button(all ? "Show less" : "Read more") { withAnimation { all.toggle() } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accent).frame(minHeight: 44)
                    }
                }
                if !facts.links.isEmpty {
                    SportsBlock(title: "Links") {
                        ForEach(facts.links) { link in
                            Link(destination: link.url) {
                                HStack { Label(link.name, systemImage: link.symbol); Spacer(); Image(systemName: "arrow.up.right").font(.system(size: 12)).foregroundStyle(Color.inkSubtle) }
                                    .font(.system(size: 14.5)).foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if facts != nil {
                EmptyStateView(symbol: "book.closed", title: "No background yet", message: "There is no entry for this team that surely belongs to it.").frame(minHeight: 240)
            } else if failed {
                EmptyStateView(symbol: "wifi.exclamationmark", title: "Couldn't load this", message: "The service may be busy. Try again in a minute.", actionTitle: "Try again") { Task { await load() } }.frame(minHeight: 240)
            } else { Skeleton().frame(height: 260).padding(.horizontal, Spacing.page) }
        }
        .task { if facts == nil { await load() } }
    }

    private func load() async {
        guard let league = SportsLeagueCatalog.league(key: team.leagueKey) else { facts = SportsTeamFacts(); return }
        failed = false
        do { facts = try await SportsTeamFacts.load(team, league: league) } catch { if !Task.isCancelled { failed = true } }
    }
}
