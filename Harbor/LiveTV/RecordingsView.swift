import SwiftUI

/// Recordings made from the player's More panel. Push it inside a `NavigationStack`.
struct RecordingsView: View {
    @State private var recorder = LiveRecorder.shared
    @State private var pendingDelete: LiveRecorder.Recording?
    @State private var showDeleteAll = false

    var body: some View {
        List {
            if recorder.isRecording {
                Section {
                    activeRow
                        .listRowBackground(Color.surface)
                }
            }
            if !recorder.recordings.isEmpty {
                Section {
                    ForEach(recorder.recordings) { recording in
                        row(recording)
                            .listRowBackground(Color.surface)
                    }
                } footer: {
                    Text(footer)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
        .navigationTitle("Recordings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !recorder.recordings.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Delete all recordings", systemImage: "trash", role: .destructive) { showDeleteAll = true }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .overlay {
            if recorder.recordings.isEmpty, !recorder.isRecording {
                ContentUnavailableView("No recordings", systemImage: "record.circle",
                                       description: Text("While watching a live channel, open More and choose Record."))
            }
        }
        .onAppear { recorder.refresh() }
        .confirmationDialog("Delete this recording?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { recording in
            Button("Delete", role: .destructive) {
                Haptics.tap()
                recorder.delete(recording)
            }
        } message: { recording in
            Text("\u{201C}\(recording.title)\u{201D} will be removed from this device.")
        }
        .confirmationDialog("Delete all recordings?", isPresented: $showDeleteAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { recorder.deleteAll() }
        } message: {
            Text("This frees \(recorder.totalBytes.formatted(.byteCount(style: .file))) and can't be undone.")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var footer: String {
        var text = "\(recorder.recordings.count) \(recorder.recordings.count == 1 ? "recording" : "recordings"), "
            + recorder.totalBytes.formatted(.byteCount(style: .file)) + "."
        if let free = LiveRecorder.freeSpace { text += " \(free.formatted(.byteCount(style: .file))) free." }
        return text + " Recordings stay on this device and are not backed up."
    }

    // MARK: Rows

    private var activeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "record.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.danger)
                .symbolEffect(.pulse)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(recorder.activeTitle ?? "Recording")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                Text("Recording · \(recorder.elapsed.clockString) · \(recorder.bytesWritten.formatted(.byteCount(style: .file)))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.inkMuted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button("Stop") {
                Haptics.tap()
                recorder.stop()
            }
            .buttonStyle(.bordered)
            .tint(Color.danger)
        }
    }

    private func row(_ recording: LiveRecorder.Recording) -> some View {
        Button {
            play(recording)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(recording.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    if let subtitle = recording.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Color.inkMuted)
                            .lineLimit(1)
                    }
                    Text(detail(recording))
                        .font(.footnote)
                        .foregroundStyle(Color.inkSubtle)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Plays the recording")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = recording }
            ShareLink(item: recording.url) { Label("Share", systemImage: "square.and.arrow.up") }
                .tint(Color.accent)
        }
        .contextMenu {
            Button("Play", systemImage: "play") { play(recording) }
            ShareLink(item: recording.url) { Label("Share", systemImage: "square.and.arrow.up") }
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = recording }
        }
    }

    private func detail(_ recording: LiveRecorder.Recording) -> String {
        var parts = [recording.startedAt.formatted(date: .abbreviated, time: .shortened)]
        if recording.duration >= 1 { parts.append(recording.duration.clockString) }
        parts.append(recording.bytes.formatted(.byteCount(style: .file)))
        return parts.joined(separator: " · ")
    }

    private func play(_ recording: LiveRecorder.Recording) {
        guard FileManager.default.fileExists(atPath: recording.url.path) else {
            recorder.refresh()
            return
        }
        Haptics.tap()
        PlayerPresenter.shared.play(PlaybackRequest(
            url: recording.url,
            title: recording.title,
            subtitle: recording.subtitle ?? recording.startedAt.formatted(date: .abbreviated, time: .shortened),
            isLive: false))
    }
}

/// Recording options and a link to the recordings, for a settings `Form`.
struct RecordingSettingsSection: View {
    @State private var recorder = LiveRecorder.shared

    var body: some View {
        Section {
            NavigationLink {
                RecordingsView()
            } label: {
                LabeledContent {
                    Text(recorder.recordings.isEmpty ? "None" : recorder.totalBytes.formatted(.byteCount(style: .file)))
                } label: {
                    Label("Recordings", systemImage: "record.circle")
                }
            }
            Picker(selection: Binding(get: { recorder.format }, set: { recorder.format = $0 })) {
                ForEach(LiveRecorder.Format.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("File format", systemImage: "doc")
            }
        } header: {
            Text("Recording")
        } footer: {
            Text("Record a live channel from the player's More menu. Recording runs only while the player is open.")
        }
        .onAppear { recorder.refresh() }
    }
}
