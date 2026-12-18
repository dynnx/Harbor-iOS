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
                .toggleStyle(.automatic)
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
    /// Studio: the covers give way to a plain list that can be dragged into order.
    @State private var arranging = false

    // MARK: Studio

    private var studio: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Button { startCreating() } label: { Label("New list", systemImage: "plus") }
                        .buttonStyle(.studio(.primary))
                    Spacer(minLength: 0)
                    StudioIconButton(symbol: "arrow.up.arrow.down", label: "Reorder or delete lists", size: 36) {
                        withAnimation(.studioBase) { arranging = true }
                    }
                }
                .padding(.leading, Spacing.page).padding(.trailing, Spacing.page - 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 14, alignment: .top)], spacing: 24) {
                    ForEach(Array(ListsStore.shared.lists.enumerated()), id: \.element.id) { index, list in
                        NavigationLink { UserListDetailView(listId: list.id) } label: {
                            VStack(alignment: .leading, spacing: 9) {
                                LibraryMosaic(metas: list.items.prefix(4).map(\.meta))
                                StudioCardText(title: list.name, detail: list.items.isEmpty ? "Empty" : list.items.count == 1 ? "1 title" : "\(list.items.count) titles")
                            }
                        }
                        .buttonStyle(.pressScale)
                        .contextMenu { listMenu(list) }
                        .accessibilityElement(children: .combine)
                        .studioRise(index)
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
            .padding(.top, 12).padding(.bottom, 28)
        }
        .libraryScroll()
    }

    private var arrangeList: some View {
        let store = ListsStore.shared
        return List {
            HStack {
                Text("Drag to reorder").font(.studio(Studio.metaSize)).foregroundStyle(Color.inkSubtle)
                Spacer()
                Button("Done") { withAnimation(.studioBase) { arranging = false } }.buttonStyle(.studio(.primary, size: .small))
            }
            .plainRow(insets: EdgeInsets(top: 12, leading: Spacing.page, bottom: 6, trailing: Spacing.page))
            ForEach(store.lists) { list in
                StudioRow(title: list.name, detail: list.items.isEmpty ? "Empty" : list.items.count == 1 ? "1 title" : "\(list.items.count) titles") {
                    LibraryMosaic(metas: list.items.prefix(4).map(\.meta)).frame(width: 48)
                }
                .plainRow(insets: EdgeInsets(top: 0, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
                .contextMenu { listMenu(list) }
            }
            .onDelete { offsets in
                if let i = offsets.first, store.lists.indices.contains(i) { deleting = store.lists[i] }
            }
            .onMove { store.moveLists(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .libraryScroll()
    }

    @ViewBuilder private func listMenu(_ list: UserList) -> some View {
        Button {
            name = list.name
            renaming = list
        } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) { deleting = list } label: { Label("Delete List", systemImage: "trash") }
    }

    var body: some View {
        let store = ListsStore.shared
        Group {
            if Studio.library, !store.lists.isEmpty {
                if arranging { arrangeList } else { studio }
            } else if store.lists.isEmpty {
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
                            .harborRows()
                            .contextMenu { listMenu(list) }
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
        .onChange(of: store.lists.isEmpty) { if store.lists.isEmpty { arranging = false } }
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
    @State private var arranging = false
    @Environment(\.dismiss) private var dismiss

    // MARK: Studio

    private func studio(_ list: UserList) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LibraryListHeader(name: list.name, line: list.items.count == 1 ? "1 title" : "\(list.items.count) titles",
                                  metas: list.items.prefix(4).map(\.meta))
                    .overlay(alignment: .bottomTrailing) { LibraryRowsButton().padding(.trailing, Spacing.page - 4) }
                LibraryTitles(metas: list.items.map(\.meta)) { meta in
                    NavigationLink(value: meta) { LibraryTitleLabel(meta: meta) }
                        .contextMenu { itemMenu(meta) }
                        .accessibilityLabel(meta.name)
                        .accessibilityHint("Opens details. Long press for options.")
                }
                .animation(.studioBase, value: list.items.map(\.id))
            }
            .padding(.top, 8).padding(.bottom, 28)
        }
        .studioBarTitle(list.name, after: 90)
    }

    /// The titles as plain rows to drag into order or take out.
    private func arrangeList(_ list: UserList) -> some View {
        List {
            ForEach(list.items) { item in
                StudioRow(title: item.name, detail: item.meta.libraryLine) { LibraryThumb(meta: item.meta, width: 44) }
                    .plainRow(insets: EdgeInsets(top: 0, leading: Spacing.page, bottom: 0, trailing: Spacing.page))
                    .contextMenu { itemMenu(item.meta) }
            }
            .onDelete { ListsStore.shared.removeItems(at: $0, from: listId) }
            .onMove { ListsStore.shared.moveItems(in: listId, from: $0, to: $1) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func itemMenu(_ meta: MetaItem) -> some View {
        Button {
            LibraryStore.shared.toggleWatchlist(meta)
        } label: {
            let inList = LibraryStore.shared.isInWatchlist(meta.id)
            Label(inList ? "Remove from Watchlist" : "Add to Watchlist", systemImage: inList ? "bookmark.slash" : "bookmark")
        }
        Button(role: .destructive) {
            withAnimation(.harbor()) { ListsStore.shared.remove(meta.id, from: listId) }
        } label: { Label("Remove from List", systemImage: "minus.circle") }
    }

    var body: some View {
        let store = ListsStore.shared
        let list = store.list(listId)
        Group {
            if Studio.library, let list, !list.items.isEmpty {
                if arranging { arrangeList(list) } else { studio(list) }
            } else if let list, !list.items.isEmpty {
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
                        .harborRows()
                        .contextMenu { itemMenu(item.meta) }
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
                if Studio.library {
                    if arranging, list?.items.isEmpty == false { Button("Done") { withAnimation(.studioBase) { arranging = false } } }
                } else if let list, list.items.count > 1 { EditButton() }
                Menu {
                    if Studio.library, !arranging, list?.items.isEmpty == false {
                        Button { withAnimation(.studioBase) { arranging = true } } label: { Label("Edit titles", systemImage: "arrow.up.arrow.down") }
                    }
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
