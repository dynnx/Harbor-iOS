import SwiftUI

/// A racing season: what is next, then every race with its winner. A finished race opens its result.
struct SportsRacingSeasonView: View {
    let leagueTag: String
    let season: SportsRacingSeason
    @State private var opened: SportsRace?

    var body: some View {
        let now = Date().addingTimeInterval(-4 * 3600)
        let coming = season.races.filter { $0.winner.isEmpty && ($0.start ?? .distantPast) > now }
        let done = season.races.filter { !$0.winner.isEmpty }.reversed()
        VStack(spacing: Studio.on ? 26 : 16) {
            if !coming.isEmpty { block("Coming up", Array(coming)) }
            if !done.isEmpty { block("\(String(season.year)) results", Array(done)) }
        }
        .sheet(item: $opened) { race in
            NavigationStack { SportsRaceResultView(race: race, leagueTag: leagueTag, year: season.year) }
        }
    }

    private func block(_ title: String, _ races: [SportsRace]) -> some View {
        SportsBlock(title: title, padded: false) {
            VStack(spacing: 0) {
                ForEach(races) { race in
                    if race.winner.isEmpty { row(race) } else { Button { opened = race } label: { row(race) }.buttonStyle(.plain) }
                    if Studio.on, race.id != races.last?.id { SportsLine().padding(.horizontal, 12) }
                }
            }
        }
    }

    private func row(_ race: SportsRace) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(race.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                Text(race.place).font(.system(size: 12)).foregroundStyle(Color.inkSubtle).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if !race.winner.isEmpty { Text(race.winner).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink).lineLimit(1) }
                if let start = race.start {
                    Text(race.winner.isEmpty ? start.formatted(.dateTime.month().day().hour().minute()) : start.formatted(.dateTime.month().day()))
                        .font(.system(size: 12)).foregroundStyle(Color.inkSubtle)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, Studio.on ? 11 : 8)
        .contentShape(Rectangle())
    }
}

struct SportsRaceResultView: View {
    let race: SportsRace
    let leagueTag: String
    let year: Int
    @State private var table: SportsStandingsTable?
    @State private var loaded = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            if let table { SportsTableView(table: table).padding(.vertical, 12) }
            else if loaded { EmptyStateView(symbol: "flag.checkered", title: "No result yet", message: "The full result isn't out, or it couldn't be loaded.").frame(minHeight: 260) }
            else { ProgressView().padding(60) }
        }
        .harborBackground()
        .navigationTitle(race.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done") { dismiss() } }
        .task {
            table = await SportsRacing.result(race, leagueTag: leagueTag, year: year)
            loaded = true
        }
    }
}
