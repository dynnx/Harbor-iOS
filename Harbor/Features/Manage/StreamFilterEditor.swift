import SwiftUI

/// The user's own stream filters: pick one to use, or make a new one.
struct StreamFiltersView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        List {
            Section {
                Picker("Filter in use", selection: $settings.activeStreamFilter) {
                    Text("None").tag("")
                    ForEach(settings.streamFilters) { Text($0.name).tag($0.id) }
                }
            } footer: {
                Text("Only matching streams are listed. When nothing matches, Harbor shows them all.")
            }
            .harborRows()

            Section {
                ForEach($settings.streamFilters) { $filter in
                    NavigationLink {
                        StreamFilterEditor(filter: $filter)
                    } label: {
                        SettingLabel(title: filter.name, detail: filter.summary)
                    }
                }
                .onDelete { offsets in
                    let gone = offsets.map { settings.streamFilters[$0].id }
                    settings.streamFilters.remove(atOffsets: offsets)
                    if gone.contains(settings.activeStreamFilter) { settings.activeStreamFilter = "" }
                }
                Button("Add a filter", systemImage: "plus") {
                    settings.streamFilters.append(StreamCustomFilter(name: "Filter \(settings.streamFilters.count + 1)"))
                }
                .tint(Color.accent)
            }
            .harborRows()
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
        .navigationTitle("Stream filters")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StreamFilterEditor: View {
    @Binding var filter: StreamCustomFilter

    var body: some View {
        List {
            Section { TextField("Filter name", text: $filter.name) } header: {
                SettingsHeader("Name")
            }
                .harborRows()
            group("Resolution", StreamCustomFilter.resolutions, $filter.resolution)
            group("Source", StreamCustomFilter.sources, $filter.source)
            group("Video", StreamCustomFilter.codecs, $filter.codec)
            group("Audio", StreamCustomFilter.audios, $filter.audio)
            Section {
                Toggle("HDR only", isOn: $filter.requireHDR).tint(Color.accent)
                Toggle("Cached or direct only", isOn: $filter.cachedOnly).tint(Color.accent)
                Picker("Largest file", selection: $filter.maxSizeGB) {
                    Text("Any size").tag(0.0)
                    ForEach([2.0, 5, 10, 20, 40, 60, 80, 100], id: \.self) { Text("\(Int($0)) GB").tag($0) }
                }
                Picker("Fewest seeders", selection: $filter.minSeeders) {
                    Text("Any").tag(0)
                    ForEach([1, 5, 10, 25, 50, 100], id: \.self) { Text("\($0)+").tag($0) }
                }
            } header: {
                SettingsHeader("More")
            }
            .harborRows()
        }
        .scrollContentBackground(.hidden)
        .harborBackground()
        .navigationTitle(filter.name.isEmpty ? "Filter" : filter.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func group(_ title: String, _ options: [String], _ chosen: Binding<[String]>) -> some View {
        Section {
            ForEach(options, id: \.self) { option in
                let isOn = chosen.wrappedValue.contains(option)
                Button {
                    if isOn { chosen.wrappedValue.removeAll { $0 == option } } else { chosen.wrappedValue.append(option) }
                } label: {
                    HStack {
                        Text(option).foregroundStyle(Color.ink)
                        Spacer()
                        if isOn { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                    }
                }
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        } header: {
            SettingsPlainHeader(title)
        }
        .harborRows()
    }
}
