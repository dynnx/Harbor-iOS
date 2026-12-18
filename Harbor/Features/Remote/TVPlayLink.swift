import SwiftUI

/// Opens the sources of a title and starts the best one, or plays it on the TV while "Play on the TV" is on.
struct TVPlayLink<Label: View>: View {
    let route: StreamRoute
    @ViewBuilder var label: () -> Label

    var body: some View {
        if let tv = TVRemoteCasting.shared.tv {
            Button { TVRemoteCasting.shared.play(route) } label: { label() }
                .accessibilityHint("Plays on \(tv.name)")
        } else if let item = DownloadStore.shared.saved(for: route) {
            Button { OfflinePlay.start(item) } label: { label() }
                .accessibilityHint("Plays the download")
        } else {
            NavigationLink(value: route) { label() }
        }
    }
}

/// Makes every Play button in the app play on the TV.
struct TVCastSwitch: View {
    private var store: TVRemoteStore { .shared }

    var body: some View {
        @Bindable var casting = TVRemoteCasting.shared
        Toggle(isOn: $casting.isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Play on \(store.target?.name ?? "the TV")").foregroundStyle(Color.ink)
                Text(casting.can("channel") ? "Play buttons for movies, shows and channels here start on the TV."
                     : "Play buttons for movies and shows here start on the TV.")
                    .font(.footnote).foregroundStyle(Color.inkMuted)
            }
        }
        .tint(Color.accent)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Studio.on ? 12 : Radius.lg, style: .continuous))
    }
}

/// Opens the page of what the TV plays on this phone, for its other episodes and details.
struct TVTitleLink: View {
    let player: TVRemotePlayer
    @Environment(AppRouter.self) private var router

    var body: some View {
        if let id = player.metaId, let type = player.type, ["movie", "series"].contains(type) {
            Button {
                Haptics.tap()
                router.sheet = nil
                router.tab = .home
                router.homePath.append(MetaItem(id: id, type: type, name: player.title, poster: player.artwork))
            } label: {
                HStack {
                    Label(type == "series" ? "Episodes" : "About this movie", systemImage: type == "series" ? "list.bullet" : "info.circle")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.inkSubtle)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 16)
                .transformEnvironment(\.font) { if Studio.on { $0 = .studio(Studio.bodySize) } }
                .frame(minHeight: 52)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: Studio.on ? 12 : Radius.lg, style: .continuous))
            }
            .buttonStyle(.pressScale)
        }
    }
}
