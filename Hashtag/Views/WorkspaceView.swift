import SwiftUI
import WebKit

struct WorkspaceView: View {
    @Bindable var workspace: Workspace
    @Environment(AppSettings.self) private var settings
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var columnsBeforeFocus: NavigationSplitViewVisibility = .all
    @State private var showFocusHint = false
    @State private var palette: PalettePanel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(workspace: workspace)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 420)
        } detail: {
            DetailView(workspace: workspace)
                // Over the page it is about, not centred on the whole window.
                .overlay(alignment: .bottom) { toast }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: workspace.toast)
        }
        .navigationTitle(workspace.title)
        .navigationSubtitle(workspace.subtitle)
        .toolbar { toolbar }
        .toolbar(workspace.focusMode ? .hidden : .automatic, for: .windowToolbar)
        .frame(minWidth: 560, minHeight: 420)
        .onChange(of: settings.webAppearance, initial: true) { applyAppearance() }
        .onChange(of: settings.loadRemoteImages) { _, on in
            // WebKit's block follows the setting at once, even while only the editor is showing
            // and the page isn't drawn again until the preview returns.
            workspace.rendererIfLoaded?.applyRemoteSetting(on)
            workspace.render(preserveScroll: true)
            // A downloaded document opened while this was off went without its pictures.
            if on { workspace.fetchMissingPictures() }
        }
        .onChange(of: workspace.focusMode) { _, focus in
            if focus {
                columnsBeforeFocus = columns
                columns = .detailOnly
            } else {
                columns = columnsBeforeFocus
            }
            applyAppearance()
        }
        .onChange(of: workspace.mode) { _, mode in
            if mode == .edit, workspace.findVisible { workspace.hideFind() }
            workspace.updateWindow()
        }
        .onExitCommand { _ = workspace.handleEscape() }
        .onChange(of: workspace.paletteVisible) { _, visible in
            if visible, let window = workspace.window {
                // A fresh panel each time, so the query starts empty.
                palette = PalettePanel(workspace: workspace)
                palette?.show(over: window)
            } else {
                palette?.hide()
                palette = nil
            }
        }
        .overlay(alignment: .top) {
            if showFocusHint {
                Text("Focus Mode · press Esc or ⇧⌘D to leave")
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 14)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: workspace.focusMode) { _, focus in
            withAnimation { showFocusHint = focus }
            guard focus else { return }
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation(.easeOut(duration: 0.4)) { showFocusHint = false }
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if let message = workspace.toast {
            Label(message, systemImage: workspace.toastFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.callout)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .frame(maxWidth: 420)
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)   // already announced
        }
    }

    private func applyAppearance() {
        // A renderer that doesn't exist yet picks the appearance up when its page loads.
        workspace.rendererIfLoaded?.setAppearance(settings.webAppearance, focus: workspace.focusMode)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { workspace.goBack() }
                .disabled(workspace.backStack.isEmpty)
                .help("Back")
            Button("Forward", systemImage: "chevron.right") { workspace.goForward() }
                .disabled(workspace.forwardStack.isEmpty)
                .help("Forward")
        }

        ToolbarItem(placement: .primaryAction) {
            Picker("Mode", selection: $workspace.mode) {
                ForEach(ViewMode.allCases) { mode in
                    Label(mode.label, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help(workspace.isReadOnly ? "This document comes with Hashtag and is for reading only" : "Preview, split or edit (⌘1, ⌘2, ⌘3)")
            .disabled(workspace.fileURL == nil || workspace.isReadOnly)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button("Find", systemImage: "magnifyingglass") { Actions.find(workspace) }
                .help("Find in document (⌘F)")
                .disabled(workspace.fileURL == nil)
            Menu("Share", systemImage: "square.and.arrow.up") {
                Button("Export as PDF…") { Actions.exportPDF(workspace) }
                Button("Export as HTML…") { Actions.exportHTML(workspace) }
                Button("Print…") { Actions.print(workspace) }
                Divider()
                Menu("Copy As") {
                    Button("Rich Text") { workspace.copyRichText() }
                    Button("Plain Text") { workspace.copyPlainText() }
                    Button("Markdown") { workspace.copyMarkdown() }
                }
                Button("Copy Link to This Section") { workspace.copySectionLink() }
                Divider()
                Button("Reveal in Finder") { workspace.revealInFinder() }
                    .disabled(workspace.isReadOnly)
                if let url = workspace.fileURL {
                    Divider()
                    ShareLink("Share File…", item: url)
                }
            }
            .help("Export and share")
            .disabled(workspace.fileURL == nil)
        }
    }
}

struct DetailView: View {
    @Bindable var workspace: Workspace
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(spacing: 0) {
            if let notice = workspace.notice {
                Banner(symbol: "info.circle", text: notice) {
                    Button("Dismiss") { workspace.notice = nil }
                }
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        if workspace.fileURL == nil {
            if let root = workspace.root {
                ContentUnavailableView {
                    Label(root.lastPathComponent, systemImage: "folder")
                        .symbolRenderingMode(.hierarchical)
                } description: {
                    Text(workspace.tree.isEmpty ? "No Markdown files in this folder yet." : "Choose a file from the sidebar.")
                }
            } else {
                WelcomeView()
            }
        } else {
            VStack(spacing: 0) {
                if workspace.changedOnDisk {
                    Banner(symbol: "arrow.trianglehead.2.clockwise.rotate.90", text: "This file changed on disk while you were editing.") {
                        Button("Keep My Edits") { workspace.keepMyEdits() }
                        Button("Discard My Edits and Reload") { workspace.reloadFromDisk() }
                    }
                }
                if workspace.fileMissing {
                    Banner(symbol: "questionmark.folder", text: "This file was moved or deleted.") {
                        Button("Save As…") { workspace.saveAs() }
                        Button("Save Again") { workspace.save() }
                        Button("Close") { workspace.window?.performClose(nil) }
                    }
                }
                if let folder = workspace.blockedFolder, !workspace.folderAccessDeclined {
                    Banner(symbol: "folder.badge.questionmark",
                           text: folder == workspace.fileURL?.deletingLastPathComponent()
                               ? "Pictures and links next to this file need permission to read its folder."
                               : "Pictures in “\(folder.lastPathComponent)” need permission to read that folder.") {
                        Button("Not Now") { workspace.folderAccessDeclined = true }
                        Button("Allow Folder…") { workspace.allowFolderAccess() }
                    }
                }
                DocumentPane(workspace: workspace)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

/// Editor and preview in one stable layout. The preview is always the last child, so its web view
/// never moves between hosts when the mode changes; the editor slides in or takes the full width.
struct DocumentPane: View {
    @Bindable var workspace: Workspace
    @Environment(AppSettings.self) private var settings
    @State private var split = 0.5
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let editorWidth = workspace.mode == .edit ? width : max(260, min(width - 260, width * split))
            HStack(spacing: 0) {
                if workspace.mode != .preview {
                    EditorView(workspace: workspace, fontSize: settings.editorFontSize)
                        .frame(width: editorWidth)
                    if workspace.mode == .split {
                        SplitHandle()
                            .gesture(DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let start = dragStart ?? split
                                    dragStart = start
                                    split = min(max(start + value.translation.width / max(width, 1), 0.2), 0.8)
                                }
                                .onEnded { _ in dragStart = nil })
                    }
                }
                VStack(spacing: 0) {
                    if workspace.findVisible && workspace.mode != .edit {
                        FindBar(workspace: workspace)
                    }
                    PreviewView(renderer: workspace.renderer)
                }
                .frame(maxWidth: .infinity)
                .opacity(workspace.mode == .edit ? 0 : 1)
                .accessibilityHidden(workspace.mode == .edit)
            }
        }
    }
}

private struct SplitHandle: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(.rect)
            .onHover { inside in
                if inside { NSCursor.columnResize.push() } else { NSCursor.pop() }
            }
            .accessibilityLabel("Resize editor and preview")
    }
}

/// Hosts the workspace's single long-lived web view. DocumentPane keeps one instance alive,
/// so the web view is attached once and only re-attached if something detached it.
struct PreviewView: NSViewRepresentable {
    let renderer: Renderer

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if renderer.webView.superview == nil { attach(to: container) }
    }

    private func attach(to container: NSView) {
        let web = renderer.webView
        web.removeFromSuperview()
        web.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            web.topAnchor.constraint(equalTo: container.topAnchor),
            web.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}

struct Banner<Actions: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).font(.callout)
            Spacer()
            actions.controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct FindBar: View {
    @Bindable var workspace: Workspace
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find in document", text: $workspace.findQuery)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { workspace.renderer.searchNext() }
                .onChange(of: workspace.findQuery) { _, q in workspace.renderer.search(q) }
            if !workspace.findQuery.isEmpty {
                Text(workspace.findCount == 0 ? "No matches" : "\(workspace.findIndex + 1) of \(workspace.findCount)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ControlGroup {
                Button("Previous", systemImage: "chevron.up") { workspace.renderer.searchPrevious() }
                Button("Next", systemImage: "chevron.down") { workspace.renderer.searchNext() }
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .disabled(workspace.findCount == 0)
            Button("Done") { workspace.hideFind() }
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .onAppear { focused = true }
        .onChange(of: workspace.findFocusToken) { focused = true }
        .onExitCommand { workspace.hideFind() }
    }
}

struct WelcomeView: View {
    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
                Text("Hashtag").font(.title.weight(.semibold))
                Text("A quiet place to read Markdown.")
                    .foregroundStyle(.secondary)
            }
            // The ways in, together: open your own, or learn with the guide and the Sample Folder.
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Button("Open File…") { AppController.shared.showOpenPanel(folders: false) }
                        .buttonStyle(.borderedProminent)
                    Button("Open Folder…") { AppController.shared.showOpenPanel(folders: true) }
                    Button("New File…") { AppController.shared.newFile() }
                }
                .controlSize(.large)
                HStack(spacing: 16) {
                    if ProjectLinks.bundled(.guide) != nil {
                        Button("Read the Guide") { ProjectLinks.show(.guide) }
                    }
                    if ProjectLinks.sampleFolder != nil {
                        Button("Try the Sample Folder") { ProjectLinks.showSampleFolder() }
                    }
                }
                .buttonStyle(.link)
            }

            let recents = Recents.shared.urls
            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ForEach(recents.prefix(6), id: \.self) { url in
                        RecentRow(url: url)
                    }
                }
                .frame(width: 340)
            }
            Text("Or drop a file or folder here.")
                .font(.callout)
                .foregroundStyle(.tertiary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            AppController.shared.open(urls)
            return true
        }
    }
}

private struct RecentRow: View {
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button {
            AppController.shared.open(url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: url.hasDirectoryPath || !Markdown.isMarkdown(url) ? "folder" : "text.document")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).lineLimit(1)
                    // A downloaded document shows where it came from, not the cache folder it sits in.
                    Text(RemoteDocs.place(ofLocal: url) ?? url.deletingLastPathComponent().path.replacingOccurrences(of: Paths.home, with: "~"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(hovering ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
