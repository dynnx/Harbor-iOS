import SwiftUI

// The pieces the stream picker uses to offer downloads: a long-press menu on each stream row
// and a small notice that reports what happened.

struct StreamDownloadNotice: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var isWorking = false
    var isFailure = false
}

private struct StreamDownloadMenu: ViewModifier {
    let stream: ScoredStream
    let route: StreamRoute
    var play: () -> Void
    var download: () -> Void

    func body(content: Content) -> some View {
        let existing = DownloadStore.shared.item(
            metaId: route.meta.id, videoId: PlaybackBuilder.mediaRef(meta: route.meta, video: route.video).videoId)
        content.contextMenu {
            Button(action: play) { Label("Play", systemImage: "play.fill") }
            if DownloadStore.isEligible(stream.stream) {
                switch existing?.state {
                case .completed:
                    Label("Downloaded", systemImage: "checkmark.circle")
                case .downloading, .paused:
                    Label("Already downloading", systemImage: "arrow.down.circle.dotted")
                case .failed, nil:
                    Button(action: download) {
                        Label(stream.parsed.size.map { "Download (\($0.byteString))" } ?? "Download",
                              systemImage: "arrow.down.circle")
                    }
                }
            }
        }
    }
}

private struct StreamDownloadNoticeModifier: ViewModifier {
    @Binding var notice: StreamDownloadNotice?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let notice {
                    HStack(spacing: 10) {
                        if notice.isWorking {
                            ProgressView().controlSize(.small).tint(.ink)
                        } else {
                            Image(systemName: notice.isFailure ? "exclamationmark.triangle.fill" : Studio.on ? "checkmark" : "arrow.down.circle.fill")
                                .foregroundStyle(notice.isFailure ? Color.danger : Studio.on ? Color.ink : Color.accent)
                                .accessibilityHidden(true)
                        }
                        Text(notice.text)
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Studio.on ? .clear : Color.edge, lineWidth: 1))
                    .shadow(color: .black.opacity(Studio.on ? 0 : 0.35), radius: 14, y: 6)
                    .padding(.horizontal, Spacing.page)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { self.notice = nil }
                    .accessibilityAddTraits(.isStaticText)
                }
            }
            .animation(.harbor(0.3), value: notice)
            .task(id: notice?.id) {
                guard let shown = notice, !shown.isWorking else { return }
                try? await Task.sleep(for: .seconds(shown.isFailure ? 5 : 3))
                if !Task.isCancelled, notice?.id == shown.id { notice = nil }
            }
            .onChange(of: notice) { _, new in
                if let new, !new.isWorking { UIAccessibility.post(notification: .announcement, argument: new.text) }
            }
    }
}

extension View {
    /// Long-press menu for a stream row: Play, plus Download when the stream is a direct file.
    func streamDownloadMenu(_ stream: ScoredStream, media route: StreamRoute,
                            play: @escaping () -> Void, download: @escaping () -> Void) -> some View {
        modifier(StreamDownloadMenu(stream: stream, route: route, play: play, download: download))
    }

    func streamDownloadNotice(_ notice: Binding<StreamDownloadNotice?>) -> some View {
        modifier(StreamDownloadNoticeModifier(notice: notice))
    }
}
