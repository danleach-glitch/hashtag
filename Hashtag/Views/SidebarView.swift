import SwiftUI

struct SidebarView: View {
    @Bindable var workspace: Workspace

    var body: some View {
        // The picker sits on top; every tab's content fills the rest from the top, so nothing moves.
        VStack(spacing: 0) {
            SidebarTabs(selection: $workspace.sidebarTab)
                .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Group {
                switch workspace.sidebarTab {
                case .files: FilesList(workspace: workspace)
                case .contents: ContentsList(workspace: workspace)
                case .tags: TagsList(workspace: workspace)
                case .links: LinkCheckList(workspace: workspace)
                case .search: FolderSearchView(workspace: workspace)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Files · Contents · Search: equal-width buttons with full-size icons (a segmented control keeps
/// them tiny and won't stretch).
private struct SidebarTabs: View {
    @Binding var selection: SidebarTab
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SidebarTab.allCases) { tab in
                let selected = tab == selection
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { selection = tab }
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 16, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.18))
                                    .matchedGeometryEffect(id: "tab", in: highlight)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help("\(tab.label) (⌥⌘\((SidebarTab.allCases.firstIndex(of: tab) ?? 0) + 1))")
                .accessibilityLabel(tab.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.quaternary.opacity(0.5), in: .capsule)
    }
}

/// Empty states sit a third of the way down, the same in every tab.
private struct SidebarEmpty<Actions: View>: View {
    let title: String
    let symbol: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            actions
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension SidebarEmpty where Actions == EmptyView {
    init(title: String, symbol: String, message: String) {
        self.init(title: title, symbol: symbol, message: message) { EmptyView() }
    }
}

private struct NeedsFolder: View {
    let workspace: Workspace
    let message: String

    var body: some View {
        SidebarEmpty(title: "No Folder", symbol: "folder.badge.plus", message: message) {
            // Not for the guide and licences: their folder is inside the app.
            if let dir = workspace.fileURL?.deletingLastPathComponent(), !workspace.isReadOnly {
                Button("Open “\(dir.lastPathComponent)”") { AppController.shared.openEnclosingFolder(of: workspace) }
            }
            Button("Open Folder…") { AppController.shared.showOpenPanel(folders: true) }
        }
    }
}

private struct FilesList: View {
    let workspace: Workspace

    var body: some View {
        if workspace.root == nil {
            NeedsFolder(workspace: workspace, message: "Open a folder to browse its Markdown files.")
        } else if workspace.tree.isEmpty {
            SidebarEmpty(title: "No Markdown Files", symbol: "text.document",
                         message: "Files ending in .md will appear here as soon as they’re added.")
        } else {
            List(selection: Binding(
                get: { workspace.fileURL },
                set: { url in
                    if let url, Markdown.isMarkdown(url) { workspace.open(url) }
                }
            )) {
                if !workspace.favourites.isEmpty {
                    Section("Favourites") {
                        ForEach(workspace.favourites, id: \.self) { url in
                            FileRow(workspace: workspace, url: url, symbol: "text.document")
                        }
                    }
                }
                // Recent files that aren't already favourites, so the two lists never repeat. The order
                // is fixed and the open file stays listed, so rows don't move when you click one.
                let recent = workspace.recentInFolder.filter { !workspace.isFavourite($0) }.prefix(6)
                if !recent.isEmpty {
                    Section("Recent") {
                        // Rows here behave like every other row: arrow keys reach them, and the open file is
                        // highlighted (as it is under Favourites and in the tree).
                        ForEach(Array(recent), id: \.path) { url in
                            FileRow(workspace: workspace, url: url, symbol: "clock")
                        }
                    }
                }
                Section(workspace.root?.lastPathComponent ?? "Files") {
                    OutlineGroup(workspace.tree, children: \.children) { node in
                        if node.isFolder {
                            Label(node.name, systemImage: "folder")
                                .lineLimit(1)
                                .tag(node.url)
                                .contextMenu { PathMenu(url: node.url) }
                        } else {
                            FileRow(workspace: workspace, url: node.url, symbol: "text.document")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay(alignment: .bottom) {
                if workspace.treeTruncated {
                    Text("Showing the first files only — this folder is very large.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
            }
        }
    }
}

/// A file in the sidebar: its file name, with a star that shows on hover (or always, once starred).
/// The star always has its place, so names don't shift as the pointer crosses rows.
private struct FileRow: View {
    let workspace: Workspace
    let url: URL
    let symbol: String
    @State private var hovering = false

    var body: some View {
        let favourite = workspace.isFavourite(url)
        let action = favourite ? "Remove from Favourites" : "Add to Favourites"
        HStack(spacing: 4) {
            Label(url.deletingPathExtension().lastPathComponent, systemImage: symbol)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action, systemImage: favourite ? "star.fill" : "star") { workspace.toggleFavourite(url) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(favourite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
                .help(action)
                .opacity(hovering || favourite ? 1 : 0)
                // VoiceOver and the keyboard get the same thing as a row action instead.
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .tag(url)
        // Looked up only for the row under the pointer, so drawing a row never waits on the index.
        .help(hovering ? tooltip : "")
        .accessibilityAction(named: Text(action)) { workspace.toggleFavourite(url) }
        .accessibilityValue(favourite ? "Favourite" : "")
        .contextMenu {
            Button(action, systemImage: favourite ? "star.slash" : "star") { workspace.toggleFavourite(url) }
            Divider()
            PathMenu(url: url)
        }
    }

    private var tooltip: String {
        let name = url.deletingPathExtension().lastPathComponent
        let title = workspace.index?.file(plainPath: url)?.title
        return (title.map { $0 == name ? "" : "“\($0)” · " } ?? "") + url.path.replacingOccurrences(of: Paths.home, with: "~")
    }
}

private struct PathMenu: View {
    let url: URL
    var body: some View {
        if !Workspace.isBundled(url) {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
    }
}

/// Front-matter tags across the folder, each opening to the files that carry it.
private struct TagsList: View {
    let workspace: Workspace
    @State private var expanded: Set<String> = []

    var body: some View {
        if workspace.root == nil {
            NeedsFolder(workspace: workspace, message: "Open a folder to group its files by tag.")
        } else if let index = workspace.index {
            let groups = index.tags
            if groups.isEmpty {
                SidebarEmpty(title: "No Tags", symbol: "tag",
                             message: "Add tags to a file’s front matter, like tags: [ideas, draft].")
            } else {
                List(selection: Binding(get: { workspace.fileURL }, set: { url in if let url { workspace.open(url) } })) {
                    ForEach(groups, id: \.tag) { group in
                        DisclosureGroup(isExpanded: Binding(
                            get: { expanded.contains(group.tag) },
                            set: { if $0 { expanded.insert(group.tag) } else { expanded.remove(group.tag) } }
                        )) {
                            ForEach(group.files) { file in
                                Label(file.title, systemImage: "text.document")
                                    .lineLimit(1)
                                    .tag(file.url)
                                    .help(file.url.lastPathComponent)
                                    .accessibilityLabel("\(file.title), \(file.url.lastPathComponent)")
                            }
                        } label: {
                            HStack {
                                Label("#\(group.tag)", systemImage: "number")
                                    .lineLimit(1)
                                Spacer()
                                Text("\(group.files.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .onAppear {
                    // Open the tags of the file being read.
                    if let current = workspace.fileURL.flatMap({ index.file($0) }) {
                        expanded.formUnion(groups.map(\.tag).filter { tag in
                            current.tags.contains { $0.lowercased() == tag.lowercased() } })
                    }
                }
            }
        } else {
            ProgressView().controlSize(.small).padding(.top, 40).frame(maxWidth: .infinity)
        }
    }
}

/// Dead links, missing images and anchors that go nowhere, grouped by file.
private struct LinkCheckList: View {
    let workspace: Workspace

    var body: some View {
        if workspace.root == nil {
            NeedsFolder(workspace: workspace, message: "Open a folder to check the links between its files.")
        } else if let problems = workspace.linkProblems {
            let skipped = workspace.index?.skipped ?? 0
            let partial = skipped > 0 || workspace.treeTruncated
            VStack(spacing: 0) {
                HStack {
                    Text(problems.isEmpty ? (partial ? "No broken links found" : "All links work")
                         : "\(problems.count) broken \(problems.count == 1 ? "link" : "links")")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(problems.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    Spacer()
                    if workspace.checkingLinks { ProgressView().controlSize(.small) }
                    Button("Check Again", systemImage: "arrow.clockwise") { workspace.checkLinks() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Check links again")
                        .disabled(workspace.checkingLinks)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                if partial {
                    Text("Only part of this folder was checked: Hashtag reads the first \(FolderIndex.fileLimit.formatted()) files and skips any over 2 MB\(skipped > 0 ? " (\(skipped.formatted()) left out)" : "").")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }
                if problems.isEmpty {
                    SidebarEmpty(title: "No Broken Links", symbol: "checkmark.circle",
                                 message: partial ? "Every local link, image and #heading in the files checked points somewhere."
                                     : "Every local link, image and #heading in this folder points somewhere.")
                } else {
                    let byFile = Dictionary(grouping: problems, by: \.file)
                        .sorted { $0.key.path.localizedStandardCompare($1.key.path) == .orderedAscending }
                    List(selection: Binding<String?>(get: { nil }, set: { id in
                        guard let id, let p = problems.first(where: { $0.id == id }) else { return }
                        workspace.jump(to: p.file, line: p.line)
                    })) {
                        ForEach(byFile, id: \.key) { file, items in
                            Section(relative(file)) {
                                ForEach(items) { p in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Label(p.target, systemImage: p.isImage ? "photo" : "link")
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text("Line \(p.line) · \(p.reason)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    .tag(p.id)
                                }
                            }
                        }
                    }
                    .listStyle(.sidebar)
                }
            }
        } else {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Checking links…").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.top, 40)
            .frame(maxWidth: .infinity)
            .onAppear { if workspace.index != nil { workspace.checkLinks() } }
        }
    }

    private func relative(_ url: URL) -> String {
        guard let root = workspace.root else { return url.lastPathComponent }
        return url.path.replacingOccurrences(of: root.path + "/", with: "")
    }
}

private struct ContentsList: View {
    let workspace: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if workspace.toc.isEmpty {
            SidebarEmpty(title: "No Headings", symbol: "list.bullet.rectangle.portrait",
                         message: workspace.fileURL == nil ? "Open a document to see its outline." : "This document has no headings.")
        } else {
            let minLevel = workspace.toc.map(\.level).min() ?? 1
            ScrollViewReader { proxy in
                List(selection: Binding(
                    get: { workspace.activeHeading },
                    set: { id in if let id { workspace.renderer.scrollToHeading(id) } }
                )) {
                    ForEach(workspace.toc) { item in
                        Text(item.text)
                            .lineLimit(2)
                            .font(item.level == minLevel ? .body.weight(.medium) : .body)
                            .foregroundStyle(item.level == minLevel ? .primary : .secondary)
                            .padding(.leading, CGFloat(item.level - minLevel) * 12)
                            .tag(item.id)
                            .id(item.id)
                            .accessibilityValue("Heading level \(item.level)")
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: workspace.activeHeading) { _, id in
                    if let id { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id) } }
                }
            }
        }
    }
}

private struct FolderSearchView: View {
    @Bindable var workspace: Workspace
    @FocusState private var focused: Bool

    var body: some View {
        if workspace.root == nil {
            NeedsFolder(workspace: workspace, message: "Open a folder to search across its files.")
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search folder", text: $workspace.folderQuery)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit { workspace.runFolderSearch(immediately: true) }
                    // Space is always reserved so the field doesn't shift while searching.
                    ProgressView()
                        .controlSize(.small)
                        .opacity(workspace.folderSearching ? 1 : 0)
                        .accessibilityHidden(!workspace.folderSearching)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .onAppear { focused = true }
                .onChange(of: workspace.folderQuery) { workspace.runFolderSearch() }

                if workspace.folderResults.isEmpty {
                    if workspace.folderQuery.isEmpty {
                        SidebarEmpty(title: "Search", symbol: "text.page.badge.magnifyingglass",
                                     message: "Find text in every file in this folder.")
                    } else if !workspace.folderSearching {
                        SidebarEmpty(title: "No Results", symbol: "text.page.badge.magnifyingglass",
                                     message: "Nothing matches “\(workspace.folderQuery)”.")
                    } else {
                        Spacer()
                    }
                } else {
                    List(selection: Binding<String?>(
                        get: { nil },
                        set: { tag in
                            guard let tag, let hash = tag.lastIndex(of: "#") else { return }
                            let path = String(tag[..<hash])
                            let line = Int(tag[tag.index(after: hash)...])
                            workspace.openSearchResult(URL(filePath: path), line: line == 0 ? nil : line)
                        }
                    )) {
                        ForEach(workspace.folderResults) { result in
                            Section {
                                ForEach(result.hits) { hit in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("\(hit.line)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                            .frame(minWidth: 22, alignment: .trailing)
                                        Text(highlighted(hit.text, workspace.folderQuery))
                                            .font(.callout)
                                            .lineLimit(2)
                                    }
                                    .tag("\(result.url.path)#\(hit.line)")
                                    .accessibilityLabel("Line \(hit.line): \(hit.text)")
                                }
                            } header: {
                                Label(relativeName(result.url), systemImage: "text.document")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .contentShape(.rect)
                                    .onTapGesture { workspace.openSearchResult(result.url, line: result.hits.first?.line) }
                            }
                        }
                    }
                    .listStyle(.sidebar)
                }
            }
        }
    }

    private func relativeName(_ url: URL) -> String {
        guard let root = workspace.root else { return url.lastPathComponent }
        return url.path.replacingOccurrences(of: root.path + "/", with: "")
    }

    private func highlighted(_ text: String, _ query: String) -> AttributedString {
        var s = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return s }
        var start = s.startIndex
        while start < s.endIndex, let r = s[start...].range(of: q, options: .caseInsensitive) {
            s[r].font = .callout.weight(.semibold)
            s[r].foregroundColor = .accentColor
            start = r.upperBound
        }
        return s
    }
}
