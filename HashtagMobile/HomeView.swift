import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    private let navigator = Navigator.shared
    @State private var picking: Picking?
    @State private var typingAddress = false
    @State private var showingSettings = false
    @State private var naming = false
    @State private var newName = ""
    /// A new file, made and named, waiting for the user to choose where it goes.
    @State private var placing: URL?
    private let library = Library.shared

    private enum Picking { case file, folder }

    var body: some View {
        @Bindable var navigator = navigator
        NavigationStack(path: $navigator.path) {
            list
                .navigationTitle("Hashtag")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") { showingSettings = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Open", systemImage: "plus") { openButtons }
                    }
                }
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .folder(let url): FolderView(url: url)
                    case .document(let place): ReaderView(place: place)
                    }
                }
        }
        .fileImporter(isPresented: Binding { picking != nil } set: { if !$0 { picking = nil } },
                      allowedContentTypes: picking == .folder ? [.folder] : Self.documentTypes) { result in
            switch result {
            case .success(let url): navigator.open(picked: url)
            case .failure(let error): navigator.message = error.localizedDescription
            }
        }
        .fileMover(isPresented: Binding { placing != nil } set: { if !$0 { placing = nil } }, file: placing) { result in
            switch result {
            case .success(let url):
                newName = ""
                navigator.open(picked: url, editing: true)
            case .failure(let error): navigator.message = error.localizedDescription
            }
        }
        .alert("New File", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Next") { create() }.disabled(MarkdownEdit.isBlank(newName))
            Button("Cancel", role: .cancel) {}
        } message: { Text("Next, choose where to keep it.") }
        .sheet(isPresented: $typingAddress) { AddressView() }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .overlay { if let host = navigator.fetching { FetchingView(host: host) } }
        .alert("Hashtag", isPresented: Binding { navigator.message != nil } set: { if !$0 { navigator.message = nil } }) {
            Button("OK", role: .cancel) {}
        } message: { Text(navigator.message ?? "") }
        .alert("Open this address?", isPresented: Binding { navigator.asked != nil } set: { if !$0 { navigator.asked = nil } },
               presenting: navigator.asked) { address in
            Button("Open") { navigator.fetch(address) }
            Button("Cancel", role: .cancel) {}
        } message: { address in
            Text("Another app or a web page asked Hashtag to download:\n\(address.absoluteString)")
        }
    }

    /// Markdown, and plain text.
    static let documentTypes: [UTType] = [UTType(importedAs: "net.daringfireball.markdown"),
                                          UTType(exportedAs: "com.danleach.hashtag.markdown"), .plainText]

    @ViewBuilder private var openButtons: some View {
        Button("New File", systemImage: "square.and.pencil") { naming = true }
        Button("Open File", systemImage: "doc.text") { picking = .file }
        Button("Open Folder", systemImage: "folder") { picking = .folder }
        Button("Open Web Address", systemImage: "link") { typingAddress = true }
    }

    private func create() {
        guard let name = MarkdownEdit.fileName(newName) else { navigator.message = MarkdownEdit.badName; return }
        do { placing = try Writing.blank(name) } catch { navigator.message = error.localizedDescription }
    }

    private var list: some View {
        List {
            if library.entries.isEmpty {
                Section { openButtons } footer: {
                    Text("Read and write Markdown in iCloud Drive, On My iPhone, any app in Files, or the web. A folder gives you search, links between files and pictures.")
                }
            }
            if !library.folders.isEmpty {
                Section("Folders") { ForEach(library.folders) { row($0) } }
            }
            if !library.files.isEmpty {
                Section("Recent") { ForEach(library.files) { row($0) } }
            }
            Section("Learn") {
                Button { navigator.open(DocumentPlace(url: Documents.guide, anchor: "open-md-files-with-hashtag")) } label: {
                    EntryLabel(title: "Open .md files with Hashtag", detail: "Make it the default, once", symbol: "checkmark.seal")
                }
                Button { navigator.open(DocumentPlace(url: Documents.guide)) } label: {
                    EntryLabel(title: "Guide", detail: nil, symbol: "book")
                }
            }
            .tint(.primary)
        }
    }

    private func row(_ entry: Library.Entry) -> some View {
        Button { navigator.open(entry) } label: {
            EntryLabel(title: entry.name, detail: entry.place, symbol: entry.isFolder ? "folder" : entry.remote == nil ? "doc.text" : "globe")
        }
        .tint(.primary)
        .swipeActions { Button("Remove", role: .destructive) { library.remove(entry) } }
    }
}

struct EntryLabel: View {
    let title: String
    let detail: String?
    let symbol: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                if let detail, !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
        } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
    }
}

private struct FetchingView: View {
    private let navigator = Navigator.shared
    let host: String

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Opening from \(host)…").font(.subheadline)
            Button("Cancel") { navigator.cancelFetch() }
        }
        .padding(24)
        .glassEffect(in: .rect(cornerRadius: 24))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.15))
        .ignoresSafeArea()
    }
}

private struct AddressView: View {
    private let navigator = Navigator.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("github.com/owner/repo", text: $text)
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go).focused($focused).onSubmit(open)
                    PasteButton(payloadType: String.self) { texts in
                        if let first = texts.first { text = first.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                } footer: {
                    Text("A GitHub repository or file, a gist, or any address of a Markdown file. It’s kept on this iPhone to read offline.")
                }
            }
            .navigationTitle("Open Web Address").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open", systemImage: "checkmark", action: open).disabled(Navigator.address(text) == nil)
                }
            }
            .onAppear {
                text = navigator.failedAddress ?? ""
                focused = true
            }
        }
        .presentationDetents([.medium])
    }

    private func open() {
        guard let address = Navigator.address(text) else { return }
        dismiss()
        navigator.fetch(address)
    }
}
