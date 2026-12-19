import SwiftUI

/// The picture of an episode in a list to pick one from: blurred while unwatched if asked for, marked when watched, with the progress.
struct EpisodePicture: View {
    let metaId: String
    let video: Video
    /// Shown dimmed when nobody has a picture: the show's backdrop or poster.
    var art: [URL] = []
    var width: CGFloat = 112
    /// The one playing is never hidden.
    var isCurrent = false

    var body: some View {
        let library = LibraryStore.shared
        let watched = library.isWatched(metaId: metaId, videoId: video.id)
        let fraction = library.fraction(metaId: metaId, videoId: video.id)
        Color.elevated
            .overlay {
                // Addons name a picture for every episode, also when there is none.
                RemoteImage(url: video.thumbnail.flatMap(URL.init(string:)), maxPoints: width * 1.7,
                            another: { [metaId, video] in await EpisodeStills.shared.url(metaId: metaId, video: video) }, lastResort: art)
                    .blur(radius: AppSettings.shared.blurUnwatchedEpisodes && !watched && !isCurrent && fraction < 0.02 ? 12 : 0)
            }
            .overlay { if watched, !isCurrent { Color.black.opacity(0.5) } }
            .overlay(alignment: .topLeading) {
                if watched, !isCurrent {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(Studio.on ? .white : Color.accent).padding(5)
                }
            }
            .overlay(alignment: .bottom) {
                if fraction > 0.02, !watched {
                    Group { if Studio.on { StudioProgressLine(fraction: fraction) } else { ProgressBar(fraction: fraction, height: 3) } }
                        .padding(.horizontal, 5).padding(.bottom, 5)
                }
            }
            .frame(width: width, height: (width * 9 / 16).rounded())
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}
