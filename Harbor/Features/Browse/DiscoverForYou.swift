import SwiftUI

/// Today's picks for this person and the streaming services, opened from Discover.
struct DiscoverForYou: View {
    @State private var model = BrowseRailsModel()
    @State private var builtFor = ""

    private var key: String { "\(AppSettings.shared.hasTMDB)|\(BrowseSeed.daily())|\(HomeRailsStore.shared.signature)" }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.section) {
                if AppSettings.shared.hasTMDB { ServicesRail() } else { BrowseKeyNotice() }
                BrowseRailsList(model: model)
            }
            .padding(.top, 10).padding(.bottom, 28)
        }
        .harborBackground()
        .navigationTitle("For you")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: key) {
            guard builtFor != key else { return }
            let affinity = await BrowseTasteStore.shared.current()
            model.onShown = { BrowseDailyRails.record($0) }
            model.show(BrowseDailyRails.rails(affinity: affinity), affinity: affinity)
            builtFor = key
        }
    }
}

struct PlaceLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Color.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.edgeSoft, lineWidth: 1))
    }
}

private struct ServicesRail: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Studio.on ? Studio.headerGap : 10) {
            SectionHeader(title: "Streaming services", subtitle: Studio.on ? String(StreamingService.all.count) : nil)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(StreamingService.all) { service in
                        NavigationLink(value: BrowseRoute.service(service.id)) { ServiceTile(service: service) }.buttonStyle(.pressScale)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .scrollClipDisabled()
        }
    }
}

private struct ServiceTile: View {
    let service: StreamingService

    var body: some View {
        if Studio.on {
            Text(service.name).font(.studio(Studio.bodySize, .semibold)).foregroundStyle(Color.ink)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75).padding(10)
                .frame(width: 138, height: 72)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else { classic }
    }

    private var classic: some View {
        let tint = RGBA(hex: service.tint) ?? .black
        return Text(service.name).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75).padding(10)
            .frame(width: 138, height: 78)
            // Darkened so white names read on the bright brands too.
            .background(LinearGradient(colors: [tint.mixed(with: .black, 0.35).color, tint.mixed(with: .black, 0.62).color], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityLabel(service.name)
    }
}
