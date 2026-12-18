import SwiftUI

/// Settings → Notifications: new-episode reminders for shows in the library, and new manga chapters.
struct NotificationsSettingsView: View {
    @State private var working = false
    @Environment(\.scenePhase) private var scenePhase

    private var store: NotificationsStore { .shared }

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle(isOn: enabledBinding) {
                    SettingLabel(title: "New episode reminders",
                                 detail: "A notification when a show in your library has a new episode.")
                }
                .disabled(working)

                if store.permission == .denied {
                    VStack(alignment: .leading, spacing: 10) {
                        StatusLine(kind: .failure, text: "Notifications are switched off for Harbor in the Settings app, so reminders can't be delivered.")
                        Button("Open notification settings") { store.openSystemSettings() }
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, 2)
                }
            } footer: {
                Text("Reminders cover series you've saved or started watching, the same ones on the Library calendar. They're scheduled on this device; nothing is sent to a server.")
            }
            .harborRows()

            if !ParentalStore.shared.hidesAnime {
                Section {
                    Toggle(isOn: Binding(get: { store.mangaEnabled }, set: { on in
                        working = true
                        Task {
                            defer { working = false }
                            if await !store.setMangaEnabled(on) { Haptics.warn() }
                        }
                    })) {
                        SettingLabel(title: "New manga chapters", detail: "A notification when a manga you're reading or favourited has a new chapter.")
                    }
                    .disabled(working)
                } footer: {
                    Text("Harbor asks your sources when you open it and, when iOS allows, a few times a day in the background.")
                }
                .harborRows()
            }

            if store.isEnabled {
                Section {
                    Picker(selection: $store.leadTime) {
                        ForEach(NotificationsStore.LeadTime.allCases) { Text($0.title).tag($0) }
                    } label: {
                        SettingLabel(title: "Remind me")
                    }
                } footer: {
                    Text("Air times come from your metadata addons. Streams often appear a little after an episode airs.")
                }
                .harborRows()

                Section {
                    if store.upcoming.isEmpty {
                        Text(emptyText).font(Studio.on ? .studio(Studio.labelSize) : .subheadline).foregroundStyle(Color.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(store.upcoming) { reminder in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reminder.title).font(Studio.on ? .studio(16, .medium) : .subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                                Text(reminder.body).font(Studio.on ? .studio(Studio.metaSize) : .footnote).foregroundStyle(Color.inkMuted).lineLimit(2)
                                Text(reminder.fireDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                                    .font(Studio.on ? .studio(Studio.metaSize) : .caption).foregroundStyle(Color.inkSubtle)
                            }
                            .padding(.vertical, 2)
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    SettingsHeader("Coming up")
                } footer: {
                    if store.scheduledCount > store.upcoming.count {
                        Text("\(store.scheduledCount) reminders scheduled. The list refreshes whenever the calendar does.")
                    }
                }
                .harborRows()
            }
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.refreshPermission()
            store.refreshInBackground()
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back from the Settings app: permission may have changed.
            if phase == .active { Task { await store.refreshPermission(); store.reschedule() } }
        }
    }

    private var emptyText: String {
        if store.permission == .denied { return "Nothing scheduled while notifications are off." }
        switch CalendarModel.shared.state {
        case .idle, .loading: return "Checking your shows for upcoming episodes…"
        case .failed: return "Harbor couldn't load air dates. Reminders will be scheduled the next time the calendar loads."
        case .loaded: return "None of the shows in your library have an episode with an air date in the next \(CalendarModel.daysAhead) days."
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { store.isEnabled }, set: { on in
            working = true
            Task {
                defer { working = false }
                let ok = await store.setEnabled(on)
                if on, !ok { Haptics.warn() }
            }
        })
    }
}
