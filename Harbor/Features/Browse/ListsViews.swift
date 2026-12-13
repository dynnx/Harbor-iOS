import SwiftUI

// MARK: - Add to list

/// "Add to List" menu for a title: tick the lists it belongs to, or start a new one.
/// Drop it anywhere a button fits; pass a label to restyle it.
struct AddToListMenu<MenuLabel: View>: View {
    let meta: MetaItem
    @ViewBuilder var label: () -> MenuLabel
    @State private var namingNew = false
    @State private var newName = ""

    init(meta: MetaItem, @ViewBuilder label: @escaping () -> MenuLabel) {
        self.meta = meta
        self.label = label
    }

    var body: some View {
        let store = ListsStore.shared
        Menu {
            ForEach(store.lists) { list in
                Toggle(isOn: Binding(get: { list.contains(meta.id) }, set: { _ in
                    let added = store.toggle(meta, in: list.id)
                    if added { Haptics.success() } else { Haptics.tap() }
                })) {
                    Text(list.name)
                    Text(list.items.count == 1 ? "1 title" : "\(list.items.count) titles")
                }
            }
            if !store.lists.isEmpty { Divider() }
            Button {
                newName = ""
                namingNew = true
            } label: {
                Label("New List…", systemImage: "plus")
            }
        } label: {
            label()
        }
        .accessibilityLabel("Add to List")
        .alert("New List", isPresented: $namingNew) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                store.create(name: newName, adding: meta)
                Haptics.success()
            }
        } message: {
            Text("\(meta.name.isEmpty ? "This title" : meta.name) will be added to it.")
        }
    }
}

extension AddToListMenu where MenuLabel == Label<Text, Image> {
    /// Default look: a "list" label that turns into a checkmark once the title is in any list.
    init(meta: MetaItem) {
        self.init(meta: meta) {
            Label("Add to List",
                  systemImage: ListsStore.shared.lists(containing: meta.id).isEmpty ? "text.badge.plus" : "text.badge.checkmark")
        }
    }
}

// MARK: - Library pane

/// Library → Lists: every custom list, with create, rename, delete and reorder.
struct LibraryListsView: View {
    @State private var creating = false
    @State private var renaming: UserList?
    @State private var deleting: UserList?
    @State private var name = ""

    var body: some View {
        let store = ListsStore.shared
        Group {
            if store.lists.isEmpty {
                ScrollView {
                    EmptyStateView(symbol: "list.bullet.rectangle", title: "No lists yet",
                                   message: "Group titles any way you like: weekend movies, comfort shows, things to watch together.",
                                   actionTitle: "New List") { startCreating() }
                        .frame(minHeight: 460)
                }
            } else {
                List {
                    Section {
                        ForEach(store.lists) { list in
                            NavigationLink {
                                UserListDetailView(listId: list.id)
                            } label: {
                                ListRow(list: list)
                            }
                            .listRowBackground(Color.surface)
                            .contextMenu {
                                Button {
                                    name = list.name
                                    renaming = list
                                } label: { Label("Rename", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = list } label: { Label("Delete List", systemImage: "trash") }
                            }
                        }
                        .onDelete { offsets in
                            // Deleting a list is not undoable, so confirm first.
                            if let i = offsets.first, store.lists.indices.contains(i) { deleting = store.lists[i] }
                        }
                        .onMove { store.moveLists(from: $0, to: $1) }
                    } header: {
                        HStack {
                            Text(store.lists.count == 1 ? "1 list" : "\(store.lists.count) lists")
                            Spacer()
                            EditButton().font(.subheadline.weight(.medium)).textCase(nil)
                            Button { startCreating() } label: {
                                Label("New List", systemImage: "plus").labelStyle(.iconOnly)
                                    .font(.system(size: 16, weight: .semibold))
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .alert("New List", isPresented: $creating) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { store.create(name: name); Haptics.success() }
        }
        .alert("Rename List", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let renaming { store.rename(renaming.id, to: name) } }
        }
        .confirmationDialog(deleting.map { "Delete “\($0.name)”?" } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete List", role: .destructive) {
                if let deleting { withAnimation(.harbor()) { store.delete(deleting.id) } }
            }
        } message: {
            Text("The titles stay in your library. This can't be undone.")
        }
    }

    private func startCreating() {
        name = ""
        creating = true
    }
}

private struct ListRow: View {
    let list: UserList

    var body: some View {
        HStack(spacing: 12) {
            // Up to three fanned posters as the list's cover.
            ZStack(alignment: .leading) {
                if list.items.isEmpty {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(Color.elevated)
                        .frame(width: 44, height: 66)
                        .overlay(Image(systemName: "list.bullet").foregroundStyle(Color.inkSubtle))
                }
                ForEach(Array(list.items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                    LibraryThumb(meta: item.meta, width: 44)
                        .offset(x: CGFloat(index) * 14)
                        .scaleEffect(1 - CGFloat(index) * 0.07, anchor: .leading)
                }
            }
            .frame(width: 44 + 28, height: 66, alignment: .leading)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(list.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text(list.items.isEmpty ? "Empty" : (list.items.count == 1 ? "1 title" : "\(list.items.count) titles"))
                    .font(.subheadline)
                    .foregroundStyle(Color.inkSubtle)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One list

/// A single list: ordered titles with swipe-to-remove and drag-to-reorder.
struct UserListDetailView: View {
    let listId: String
    @State private var renaming = false
    @State private var confirmingDelete = false
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let store = ListsStore.shared
        let list = store.list(listId)
        Group {
            if let list, !list.items.isEmpty {
                List {
                    ForEach(list.items) { item in
                        NavigationLink(value: item.meta) {
                            HStack(spacing: 12) {
                                LibraryThumb(meta: item.meta, width: 46)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(Color.ink)
                                        .lineLimit(2)
                                    Text(MediaTypes.singular(item.type))
                                        .font(.subheadline)
                                        .foregroundStyle(Color.inkSubtle)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(Color.surface)
                        .contextMenu {
                            Button {
                                LibraryStore.shared.toggleWatchlist(item.meta)
                            } label: {
                                let inList = LibraryStore.shared.isInWatchlist(item.id)
                                Label(inList ? "Remove from Watchlist" : "Add to Watchlist", systemImage: inList ? "bookmark.slash" : "bookmark")
                            }
                            Button(role: .destructive) {
                                withAnimation(.harbor()) { store.remove(item.id, from: listId) }
                            } label: { Label("Remove from List", systemImage: "minus.circle") }
                        }
                    }
                    .onDelete { store.removeItems(at: $0, from: listId) }
                    .onMove { store.moveItems(in: listId, from: $0, to: $1) }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            } else {
                ScrollView {
                    EmptyStateView(symbol: "text.badge.plus", title: "Nothing here yet",
                                   message: "Open any movie or series and choose Add to List to put it here.")
                        .frame(minHeight: 460)
                }
            }
        }
        .harborBackground()
        .navigationTitle(list?.name ?? "List")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let list, list.items.count > 1 { EditButton() }
                Menu {
                    Button {
                        name = list?.name ?? ""
                        renaming = true
                    } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete List", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("List options")
            }
        }
        .alert("Rename List", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.rename(listId, to: name) }
        }
        .confirmationDialog("Delete “\(list?.name ?? "this list")”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete List", role: .destructive) {
                store.delete(listId)
                dismiss()
            }
        } message: {
            Text("The titles stay in your library. This can't be undone.")
        }
    }
}
