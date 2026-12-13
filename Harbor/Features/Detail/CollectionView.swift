import SwiftUI

/// Every film in a TMDB collection, in release order.
struct CollectionView: View {
    let route: CollectionRoute
    @State private var collection: TMDBCollection?
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let collection {
                    if !collection.overview.isEmpty {
                        Text(collection.overview)
                            .font(.system(size: 15.5))
                            .foregroundStyle(Color.ink.opacity(0.86))
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Spacing.page)
                    }
                    Text("\(collection.parts.count) film\(collection.parts.count == 1 ? "" : "s")")
                        .font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color.inkSubtle)
                        .padding(.horizontal, Spacing.page)
                    StaticMetaGrid(metas: collection.parts)
                } else if loading {
                    MetaGridSkeleton()
                } else {
                    EmptyStateView(symbol: "square.stack", title: "Couldn't load this collection",
                                   message: "Check your connection and TMDB key, then try again.",
                                   actionTitle: "Try again") { Task { await load() } }
                        .frame(minHeight: 360)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .harborBackground()
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if collection == nil { await load() } }
    }

    private func load() async {
        loading = true
        let result = await TMDB.collection(id: route.id)
        guard !Task.isCancelled else { return }
        withAnimation(.harbor()) { collection = result }
        loading = false
    }
}
