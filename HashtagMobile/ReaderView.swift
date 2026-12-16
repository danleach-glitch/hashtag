import QuickLook
import SwiftUI
import WebKit

struct ReaderView: View {
    private let navigator = Navigator.shared
    @Environment(\.scenePhase) private var phase
    @State private var model: ReaderModel
    @State private var sheet: Sheet?
    @State private var pickingFolder = false
    @State private var finding: Bool
    @State private var words: String
    @State private var preview: URL?
    @State private var blockedLink: DocumentPlace?
    @State private var choosing = false
    @FocusState private var findFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    /// How much larger or smaller than usual the user has text set in iOS.
    @ScaledMetric(relativeTo: .body) private var textScale = 100
    private let settings = AppSettings.shared

    private enum Sheet: Identifiable { case outline, settings; var id: Self { self } }

    init(place: DocumentPlace) {
        _model = State(initialValue: ReaderModel(place))
        _words = State(initialValue: place.search ?? "")
        _finding = State(initialValue: place.search != nil)
    }

    var body: some View {
        PageView(webView: model.webView)
            .ignoresSafeArea()
            .accessibilityHidden(model.editing)
            .background(Color.page)
            .overlay { placeholder }
            .overlay {
                if model.editing { EditorView(model: model, fontSize: ReaderModel.scaled(settings.fontSize, by: textScale / 100)).ignoresSafeArea(.container).background(Color.page) }
            }
            .safeAreaInset(edge: .top) {
                if model.problem != nil { problemBanner }
                else if let folder = model.blockedFolder, !model.picturesDeclined, !finding, !model.viewingPicture, !model.editing { pictureBanner(folder) }
            }
            .safeAreaInset(edge: .bottom) { if finding { findBar } }
            .overlay(alignment: .bottom) { noticeView }
            .navigationTitle(model.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbarVisibility(model.viewingPicture ? .hidden : .automatic, for: .navigationBar)
            .toolbarVisibility(model.viewingPicture || finding || model.editing ? .hidden : .automatic, for: .bottomBar)
            .task { await model.load() }
            .onAppear {
                model.onLink = follow
                model.appeared()
            }
            .onDisappear {
                // `follow` holds this view, and the view holds the model: let go, or the document
                // and its page stay in memory until the app quits.
                model.onLink = nil
                model.disappeared()
            }
            .onChange(of: phase) {
                if phase == .active {
                    model.reloadIfLost()
                    Task { await model.reread() }
                } else {
                    ScrollMemory.save()
                    Task { await model.save() }
                }
            }
            .onChange(of: textScale, initial: true) { model.textScale = textScale / 100 }
            .onChange(of: settings.webAppearance) { model.applyAppearance() }
            .onChange(of: model.problem?.kind) { _, kind in
                // Nothing more goes into the file until the user chooses, so it can't only be seen.
                guard kind != nil else { return }
                var words = AttributedString("\(problemTitle). Use the Choose button above the text.")
                words.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(words).post()
            }
            .onChange(of: settings.loadRemoteImages) { model.remoteImagesChanged() }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .outline: OutlineView(model: model)
                case .settings: SettingsView()
                }
            }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                allowed(try? result.get().first)
            } onCancellation: { blockedLink = nil }
            .quickLookPreview($preview)
            .alert("Allow the folder to follow this link", isPresented: Binding { blockedLink != nil && !pickingFolder } set: { _ in },
                   presenting: blockedLink) { _ in
                Button("Choose Folder") { pickingFolder = true }
                Button("Cancel", role: .cancel) { blockedLink = nil }
            } message: { place in
                Text("“\(place.url.lastPathComponent)” is beside this file, and iOS only let Hashtag read the file you opened. Choose the folder that holds both.")
            }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.editing { editingToolbar } else { readingToolbar }
    }

    @ToolbarContentBuilder private var editingToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Undo", systemImage: "arrow.uturn.backward") { model.editor?.undo() }.disabled(!model.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { model.editor?.redo() }.disabled(!model.canRedo)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done", systemImage: "checkmark") { model.finishEditing() }.buttonStyle(.glassProminent)
        }
    }

    @ToolbarContentBuilder private var readingToolbar: some ToolbarContent {
        if model.canEdit {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit", systemImage: "square.and.pencil") {
                    finding = false
                    model.clearSearch()
                    model.edit()
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("More", systemImage: "ellipsis") {
                if let page = model.webPage {
                    ShareLink(item: page) { Label("Share Link", systemImage: "square.and.arrow.up") }
                    Button("Open in Browser", systemImage: "safari") { UIApplication.shared.open(page) }
                    Button("Get Latest Version", systemImage: "arrow.clockwise") { Task { await model.fetchLatest() } }
                } else {
                    ShareLink(item: model.url)
                }
                Button("Copy Markdown", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = model.text
                    model.notice = "Copied"
                }
                Divider()
                Button("Fold All Sections", systemImage: "chevron.down.circle") { model.setAllFolds(true) }
                Button("Unfold All Sections", systemImage: "chevron.up.circle") { model.setAllFolds(false) }
            }
            .disabled(model.text == nil)
        }
        ToolbarItem(placement: .bottomBar) {
            Button("Contents", systemImage: "list.bullet") { sheet = .outline }.disabled(model.headings.isEmpty)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Find", systemImage: "magnifyingglass") { finding = true; findFocused = true }.disabled(model.text == nil)
            Button("Text and Appearance", systemImage: "textformat.size") { sheet = .settings }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if let failure = model.failure {
            ContentUnavailableView {
                Label("Couldn’t open “\(model.name)”", systemImage: "doc.questionmark")
            } description: { Text(failure) } actions: {
                if Access.covers(model.url) {
                    Button("Try Again") { Task { await model.load() } }
                } else {
                    Button("Choose Folder") { pickingFolder = true }
                }
            }
        } else if model.pageFailed {
            ContentUnavailableView {
                Label("Too large to show", systemImage: "doc.text.magnifyingglass")
            } description: { Text("iOS stopped “\(model.name)” because the page needs more memory than this iPhone can give it.") } actions: {
                Button("Try Again") { model.retryPage() }
                if model.canEdit { Button("Edit the Markdown") { model.edit() } }
            }
            .background(Color.page)
        } else if model.text == nil {
            ProgressView()
        }
    }

    private var problemBanner: some View {
        banner {
            Label(problemTitle, systemImage: "exclamationmark.triangle").font(.footnote)
        } actions: {
            Button { choosing = true } label: {
                Text("Choose…").font(.footnote.weight(.semibold)).frame(minHeight: 44).contentShape(.rect)
            }
            .padding(.trailing, 14)
        }
        .alert(problemTitle, isPresented: $choosing) {
            switch model.problem {
            case .changed:
                Button("Keep My Version") { model.keepMine() }
                Button("Use the Other Version", role: .destructive) { model.useOther() }
            case .missing: Button("Save It Again") { Task { await model.save(over: true) } }
            case .failed: Button("Try Again") { Task { await model.save() } }
            case nil: EmptyView()
            }
            Button("Copy My Version") {
                UIPasteboard.general.string = model.text
                model.notice = "Copied"
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            switch model.problem {
            case .changed: Text("“\(model.name)” was changed somewhere else while you were editing it. Your edits are kept on this iPhone, and won’t go into the file until you choose.")
            case .missing: Text("“\(model.name)” was moved or deleted while you were editing it.")
            case .failed(let why): Text("\(why)\n\nYour edits are kept on this iPhone.")
            case nil: EmptyView()
            }
        }
    }

    private var problemTitle: String {
        switch model.problem {
        case .changed: "This file changed elsewhere"
        case .missing: "This file has gone"
        case .failed, nil: "Your edits aren’t saved"
        }
    }

    private func pictureBanner(_ folder: String) -> some View {
        banner {
            Text("This shows pictures from the folder “\(folder)”, which Hashtag can’t read yet.").font(.footnote)
        } actions: {
            Button { pickingFolder = true } label: {
                Text("Allow…").font(.footnote.weight(.semibold)).frame(minHeight: 44).contentShape(.rect)
            }
            Button { model.picturesDeclined = true } label: {
                Label("Not Now", systemImage: "xmark").labelStyle(.iconOnly).font(.footnote.weight(.semibold))
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .tint(.secondary)
        }
    }

    /// Words with their buttons beside them, or below at the accessibility sizes. It lies over the
    /// page, so its text stops growing before it would cover all of it.
    private func banner(@ViewBuilder _ words: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        let tall = typeSize.isAccessibilitySize
        let layout = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            words().frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, tall ? 10 : 8)
            HStack(spacing: 8) { actions() }
        }
        .padding(.leading, 16).padding(.trailing, 2)
        .glassEffect(in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var findBar: some View {
        // At the accessibility sizes the words get a row to themselves.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            TextField("Find in document", text: $words)
                .focused($findFocused).autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search).onSubmit { model.findNext() }
                .frame(minHeight: 44)
            HStack(spacing: 0) { findControls }
        }
        .padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 3)
        .glassEffect(in: .rect(cornerRadius: 25))
        .padding(.horizontal, 12).padding(.bottom, 8)
        .onChange(of: words) { if finding { model.search(words) } }
    }

    @ViewBuilder private var findControls: some View {
        if !words.isEmpty {
            Text(model.findCount == 0 ? "None" : model.findIndex < 0 ? "\(model.findCount) found" : "\(model.findIndex + 1) of \(model.findCount)")
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                .padding(.trailing, 4)
        }
        if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
        Group {
            findButton("Previous", "chevron.up") { model.findPrevious() }
            findButton("Next", "chevron.down") { model.findNext() }
        }
        .disabled(model.findCount == 0)
        findButton("Done", "xmark") { finding = false; words = ""; model.clearSearch() }
    }

    /// Room for a finger: the symbol alone is about a third of it.
    private func findButton(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly).imageScale(.large)
                .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
    }

    @ViewBuilder private var noticeView: some View {
        if let notice = model.notice {
            Text(notice).font(.subheadline).padding(.horizontal, 18).padding(.vertical, 12)
                .glassEffect().padding(.bottom, 24).padding(.horizontal, 24)
                .task(id: notice) {
                    AccessibilityNotification.Announcement(notice).post()
                    try? await Task.sleep(for: .seconds(2.5))
                    if !Task.isCancelled { model.notice = nil }
                }
        }
    }

    // MARK: Links

    private func follow(_ link: URL) {
        switch link.scheme?.lowercased() {
        case LocalSchemeHandler.fileScheme:
            followFile(URL(filePath: link.path(percentEncoded: false)), anchor: link.fragment(percentEncoded: false))
        case "http", "https", "mailto", "tel":
            UIApplication.shared.open(link)
        default:
            break
        }
    }

    private func followFile(_ url: URL, anchor: String?) {
        if Paths.key(url) == Paths.key(model.url) {
            if let anchor { model.scroll(to: anchor) }
            return
        }
        let place = DocumentPlace(url: url, anchor: anchor)
        if let remote = RemoteDocs.remoteURL(forLocal: url) {
            // A downloaded document's neighbour: Markdown is fetched, anything else is for the browser.
            if Markdown.isMarkdown(url) || url.pathExtension.isEmpty { navigator.open(place) } else { UIApplication.shared.open(RemoteDocs.pageURL(for: remote)) }
            return
        }
        guard Access.covers(url) else { blockedLink = place; return }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            model.notice = "“\(url.lastPathComponent)” doesn’t exist"
            return
        }
        if isFolder.boolValue { navigator.path.append(.folder(url)) }
        else if Markdown.isMarkdown(url) { navigator.open(place) }
        else { preview = url }   // Quick Look shows it without running anything.
    }

    private func allowed(_ folder: URL?) {
        let link = blockedLink
        blockedLink = nil
        guard let folder else { return }
        Access.start(folder)
        Library.shared.add(folder, isFolder: true)
        if link == nil, model.text != nil {
            // For the pictures, which needn't be beside the document.
            guard model.blockedPictures.contains(where: Access.covers) else {
                model.notice = model.blockedFolder.map { "The pictures are in “\($0)”. Choose that folder." }
                return
            }
        } else if !Access.covers(link?.url ?? model.url.deletingLastPathComponent()) {
            model.notice = "That folder doesn’t hold this file"
            return
        }
        Task { await model.folderAllowed() }
        if let link { followFile(link.url, anchor: link.anchor) }
    }
}

private struct PageView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

private struct OutlineView: View {
    @Environment(\.dismiss) private var dismiss
    let model: ReaderModel

    var body: some View {
        let top = model.headings.map(\.level).min() ?? 1
        NavigationStack {
            ScrollViewReader { scroller in
                List(Array(model.headings.enumerated()), id: \.offset) { index, heading in
                    let current = heading.id == model.activeHeading
                    Button {
                        dismiss()
                        model.scroll(to: heading.id)
                    } label: {
                        Text(heading.text)
                            .fontWeight(heading.level == top ? .semibold : .regular)
                            .foregroundStyle(current ? Color.accentColor : Color.primary)
                            .padding(.leading, CGFloat(heading.level - top) * 16)
                    }
                    .accessibilityAddTraits(current ? .isSelected : [])
                    .id(index)
                }
                .onAppear {
                    if let index = model.headings.firstIndex(where: { $0.id == model.activeHeading }) { scroller.scrollTo(index, anchor: .center) }
                }
            }
            .navigationTitle("Contents").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
