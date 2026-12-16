import SwiftUI

/// The Markdown in a folder, with search through all of it.
struct FolderView: View {
    private let navigator = Navigator.shared
    @Environment(\.scenePhase) private var phase
    let url: URL
    @State private var nodes: [FileNode]?
    @State private var truncated = false
    @State private var query = ""
    @State private var results: [SearchFileResult]?
    @State private var searching = false
    /// What `results` are for, and whether they are all of them: coming back from a document starts the search task again.
    @State private var searched = ""
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty { files } else { found }
        }
        .overlay { placeholder }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !Documents.isBundled(url) {
                ToolbarItem(placement: .topBarTrailing) { Button("New File", systemImage: "square.and.pencil") { naming = true } }
            }
        }
        .alert("New File", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") { create() }.disabled(MarkdownEdit.isBlank(newName))
            Button("Cancel", role: .cancel) {}
        } message: { Text("A Markdown file in “\(url.lastPathComponent)”.") }
        .searchable(text: $query, prompt: "Search names and text")
        .autocorrectionDisabled()
        .refreshable { await scan() }
        .task { await scan() }
        .task(id: query) { await search() }
        .onChange(of: phase) { if phase == .active { Task { await scan() } } }
    }

    @ViewBuilder private var files: some View {
        Section {
            ForEach(nodes ?? []) { node in
                Button {
                    if node.isFolder { navigator.path.append(.folder(node.url)) } else { navigator.open(DocumentPlace(url: node.url)) }
                } label: {
                    HStack {
                        EntryLabel(title: node.name, detail: nil, symbol: node.isFolder ? "folder" : "doc.text")
                        if node.isFolder {
                            Spacer()
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                    }
                }
                .tint(.primary)
            }
        } footer: {
            if truncated { Text("This folder is very large: only part of it is listed.") }
        }
    }

    @ViewBuilder private var found: some View {
        ForEach(results ?? []) { file in
            Section {
                Button { navigator.open(DocumentPlace(url: file.url)) } label: {
                    EntryLabel(title: file.url.lastPathComponent, detail: nil, symbol: "doc.text").fontWeight(.medium)
                }
                ForEach(file.hits.prefix(5)) { hit in
                    Button { navigator.open(DocumentPlace(url: file.url, search: words, line: hit.line - 1)) } label: {
                        Text(hit.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .tint(.primary)
        }
        if searching, results != nil {
            HStack(spacing: 10) { ProgressView(); Text("Still searching…").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if nodes == nil || (!words.isEmpty && results == nil) {
            ProgressView()
        } else if !words.isEmpty, results?.isEmpty == true {
            ContentUnavailableView.search(text: words)
        } else if words.isEmpty, nodes?.isEmpty == true {
            ContentUnavailableView("No Markdown here", systemImage: "folder",
                                   description: Text("This folder has no Markdown files, or it has been moved and needs opening again."))
        }
    }

    private var words: String { query.trimmingCharacters(in: .whitespaces) }

    private func create() {
        guard let name = MarkdownEdit.fileName(newName) else {
            navigator.message = MarkdownEdit.badName
            return
        }
        guard Markdown.isMarkdown(path: name) else {
            navigator.message = "Folders here list only Markdown, so “\(name)” wouldn’t show. Leave off the ending, or use .md."
            return
        }
        Task {
            do {
                let made = try await Writing.create(name, in: url)
                newName = ""
                navigator.open(DocumentPlace(url: made, editing: true))
            }
            catch CocoaError.fileWriteFileExists { navigator.message = "“\(name)” is already in this folder." }
            catch { navigator.message = error.localizedDescription }
        }
    }

    private func scan() async {
        let scan = await Reading.folder(url)
        guard !Task.isCancelled else { return }
        // The README is what a folder is usually opened for.
        let isReadme = { (node: FileNode) in !node.isFolder && node.url.deletingPathExtension().lastPathComponent.lowercased() == "readme" }
        let ordered = scan.nodes.filter(isReadme) + scan.nodes.filter { !isReadme($0) }
        if nodes != ordered { nodes = ordered; searched = "" }
        truncated = scan.truncated
    }

    private func search() async {
        if words == searched, results != nil, !searching { return }
        if words != searched { results = nil }
        searched = words
        searching = false
        guard !words.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(250))
        while nodes == nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        guard !Task.isCancelled else { return }
        searching = true
        let words = words
        let hits = await FolderSearch.run(words, in: FileNode.flatten(nodes ?? [])) { some in
            if !some.isEmpty, words == self.words { results = some }
        }
        if !Task.isCancelled { results = hits; searching = false }
    }
}
