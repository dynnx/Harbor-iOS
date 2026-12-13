import SwiftUI

struct AnimeGridRoute: Hashable {
    var rail: AnimeRail
}

/// "See all" for a MyAnimeList or AniList rail.
struct AnimeGridView: View {
    let route: AnimeGridRoute
    /// Pages vary in length once repeats are dropped, so the next page is counted rather than derived from the offset.
    @State private var pager = Pager()

    private final class Pager { var page = 0 }

    var body: some View {
        ScrollView {
            MetaGrid(reloadKey: route.rail.id) { skip in
                if skip == 0 { pager.page = 0 }
                let next = pager.page + 1
                guard next == 1 || (route.rail.isPaged && next <= AnimeCatalog.maxPages) else { return [] }
                let items = try await AnimeCatalog.load(route.rail, page: next)
                pager.page = next
                return items
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .harborBackground()
        .navigationTitle(route.rail.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
