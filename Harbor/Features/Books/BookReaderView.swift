import SwiftUI
import WebKit

/// What to open in the reader.
struct BookReading: Identifiable, Hashable {
    var book: BookToRead
    var chapter: String?
    var id: String { book.id + (chapter ?? "") }
}

extension View {
    func bookReader(_ reading: Binding<BookReading?>) -> some View {
        fullScreenCover(item: reading) { BookReaderView(reading: $0) }
    }
}

private extension Color {
    init(page hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// Reads one book: a page that scrolls, with bars that a tap shows and hides.
struct BookReaderView: View {
    @State private var model: BookReaderModel
    @State private var chrome = true
    @State private var showsContents = false
    @State private var showsLook = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private let store = BookStore.shared

    init(reading: BookReading) { _model = State(initialValue: BookReaderModel(book: reading.book, chapter: reading.chapter)) }

    private var paper: BookLook.Paper { store.look.paper }
    private var page: Color { Color(page: paper.page) }
    private var text: Color { Color(page: paper.text) }
    private var showsBars: Bool { chrome || model.text == nil || model.error != nil }

    var body: some View {
        ZStack {
            page.ignoresSafeArea()
            BookWeb(model: model)
                .ignoresSafeArea()
                .opacity(model.isLoading || model.error != nil ? 0 : 1)
            if let error = model.error { failure(error) } else if model.isLoading { loading }
            VStack(spacing: 0) {
                if showsBars { top }
                Spacer(minLength: 0)
                if showsBars, model.text != nil { bottom }
            }
        }
        .animation(.harbor(0.25), value: showsBars)
        .foregroundStyle(text)
        .tint(Studio.on ? text : Color(page: paper.link))
        .statusBarHidden(!showsBars)
        .persistentSystemOverlays(showsBars ? .automatic : .hidden)
        .environment(\.colorScheme, paper.isDark ? .dark : .light)
        .preferredColorScheme(paper.isDark ? .dark : .light)
        .task {
            model.tappedPage = { chrome.toggle() }
            await model.start()
        }
        .onChange(of: store.look) { model.redraw() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            PlayerOrientation.readerOpened(rotates: true)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            PlayerOrientation.readerClosed()
            model.close()
        }
        .onChange(of: phase) { if phase == .background { model.close() } }
        .sheet(isPresented: $showsContents) { contents }
        .sheet(isPresented: $showsLook) { BookLookSheet().presentationDetents([.medium]) }
    }

    private var loading: some View {
        VStack(spacing: 14) {
            ProgressView()
            if model.text == nil { Text(store.isDownloaded(model.book.id) ? "Opening…" : "Getting the book…").font(.callout).opacity(0.7) }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "book.closed").font(.system(size: 32)).accessibilityHidden(true)
            Text(message).font(.callout).multilineTextAlignment(.center)
            Button("Try again") { model.retry() }.buttonStyle(.bordered)
        }
        .padding(32)
    }

    private var top: some View {
        HStack(spacing: 4) {
            button("xmark", "Close") { dismiss() }
            VStack(spacing: 1) {
                Text(model.book.title).font(.system(size: 15, weight: .semibold, design: Studio.on ? .default : .serif)).lineLimit(1)
                if let chapter = model.entry?.title, chapter != model.book.title { Text(chapter).font(.caption).opacity(0.7).lineLimit(1) }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            button("textformat.size", "Text size and colours") { showsLook = true }
            button("list.bullet", "Contents") { showsContents = true }.disabled(model.text == nil)
        }
        .padding(.horizontal, 8)
        .background { page.opacity(0.94).ignoresSafeArea(edges: .top) }
        .overlay(alignment: .bottom) { text.opacity(Studio.on ? 0 : 0.1).frame(height: 1) }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var bottom: some View {
        HStack(spacing: 4) {
            button("chevron.left", "Previous chapter") { model.previous() }.disabled(model.part == 0)
            VStack(spacing: 6) {
                if Studio.on { place } else { ProgressBar(fraction: model.overall, track: text.opacity(0.15)) }
                Text("\(Int((model.overall * 100).rounded()))%").font(.caption.monospacedDigit()).opacity(0.7)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Read \(Int((model.overall * 100).rounded())) percent")
            button("chevron.right", "Next chapter") { model.next() }.disabled(model.part + 1 >= model.parts)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background { page.opacity(0.94).ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { text.opacity(Studio.on ? 0 : 0.1).frame(height: 1) }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// A thin line in the page's own ink, so it shows on white paper too.
    private var place: some View {
        Capsule().fill(text.opacity(0.18)).frame(height: 3)
            .overlay(alignment: .leading) {
                GeometryReader { geo in Capsule().fill(text).frame(width: max(3, geo.size.width * min(1, max(0, model.overall)))) }
            }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var contents: some View {
        NavigationStack {
            ScrollViewReader { list in
                List(model.text?.contents ?? []) { entry in
                    Button {
                        Haptics.tap()
                        showsContents = false
                        model.show(entry.part, anchor: entry.anchor)
                    } label: {
                        HStack {
                            Text(entry.title).foregroundStyle(entry.id == model.entry?.id ? Color.accent : Studio.on ? Color.inkMuted : Color.ink)
                                .fontWeight(Studio.on && entry.id == model.entry?.id ? .semibold : nil)
                                .padding(.leading, CGFloat(min(entry.level, 4)) * 16)
                            Spacer(minLength: 8)
                            if entry.id == model.entry?.id { Image(systemName: "checkmark").foregroundStyle(Color.accent).accessibilityLabel("You are here") }
                        }
                    }
                    .harborRows()
                }
                .harborList()
                .onAppear { if let id = model.entry?.id { list.scrollTo(id, anchor: .center) } }
            }
            .overlay { if model.text?.contents.isEmpty == true { ContentUnavailableView("No contents", systemImage: "list.bullet", description: Text("This book has no list of chapters.")) } }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showsContents = false } } }
        }
        .presentationBackground(Color.canvas)
        .environment(\.colorScheme, .dark)
    }
}

/// Size, font and colours of the page.
private struct BookLookSheet: View {
    var body: some View {
        @Bindable var store = BookStore.shared
        Form {
            if Studio.on {
                Section {
                    HarborSegments("Colours", selection: $store.look.paper, options: BookLook.Paper.allCases.map { ($0, $0.name) })
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } header: { SettingsHeader("Theme") }
                Section {
                    HarborSegments("Font", selection: $store.look.serif, options: [(true, "Book"), (false, "Plain")])
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } header: { SettingsHeader("Font") }
            }
            Section {
                if !Studio.on {
                    HarborSegments("Colours", selection: $store.look.paper, options: BookLook.Paper.allCases.map { ($0, $0.name) })
                }
                Stepper(value: $store.look.size, in: BookLook.sizes, step: 10) { LabeledContent("Text size", value: "\(store.look.size)%") }
                Stepper(value: $store.look.spacing, in: 12...24, step: 2) { LabeledContent("Line spacing", value: (Double(store.look.spacing) / 10).formatted()) }
                if !Studio.on {
                    HarborSegments("Font", selection: $store.look.serif, options: [(true, "Book"), (false, "Plain")])
                }
            }
            .harborRows()
        }
        .formStyle(.grouped)
        .harborList()
        .onChange(of: store.look) { Haptics.select() }
        .presentationBackground(Color.canvas)
        .presentationDragIndicator(.visible)
        .environment(\.colorScheme, .dark)
    }
}

private struct BookWeb: UIViewRepresentable {
    let model: BookReaderModel

    func makeUIView(context: Context) -> WKWebView {
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        model.web.addGestureRecognizer(tap)
        return model.web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let model: BookReaderModel
        init(model: BookReaderModel) { self.model = model }
        @objc func tapped() { model.pageTapped() }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
