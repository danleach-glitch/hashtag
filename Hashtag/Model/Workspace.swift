import AppKit
import UniformTypeIdentifiers
import Observation

enum ViewMode: String, CaseIterable, Identifiable {
    case preview, split, edit
    var id: Self { self }
    var label: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .preview: "richtext.page"
        case .split: "square.split.2x1"
        case .edit: "square.and.pencil"
        }
    }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case files, contents, tags, links, search
    var id: Self { self }
    var symbol: String {
        switch self {
        case .files: "folder"
        case .contents: "list.bullet.rectangle.portrait"
        case .tags: "tag"
        case .links: "link"
        case .search: "text.page.badge.magnifyingglass"
        }
    }
    var label: String {
        switch self {
        case .links: "Link Check"
        default: rawValue.capitalized
        }
    }
}

struct TOCItem: Identifiable, Hashable {
    let id: String
    let level: Int
    let text: String
}

/// One window's state: an optional folder, the open file, its text, and everything the UI shows about it.
@Observable
final class Workspace {
    private(set) var root: URL? { didSet { refreshFolderAccess() } }
    private(set) var fileURL: URL? { didSet { fileKey = fileURL.map(Paths.key); refreshFolderAccess() } }

    /// Under the sandbox, a folder this document needs but Hashtag may not read: the folder of
    /// a file opened on its own (its pictures and links), or one a picture in it lives in.
    private(set) var blockedFolder: URL?
    /// "Not Now" for this window.
    var folderAccessDeclined = false

    private func refreshFolderAccess() {
        guard Access.sandboxed, let file = fileURL, !Self.isBundled(file), !RemoteDocs.isRemoteCopy(file) else {
            blockedFolder = nil
            return
        }
        let folder = file.deletingLastPathComponent()
        blockedFolder = Access.covers(folder) ? nil : folder
    }

    /// A picture in the page couldn't be read because Hashtag may not read its folder.
    func pictureBlocked(_ url: URL) {
        guard blockedFolder == nil else { return }
        // (A picture that is a link needs the folder it leads to.)
        blockedFolder = url.resolvingSymlinksInPath().deletingLastPathComponent()
    }

    func allowFolderAccess() {
        guard let dir = blockedFolder else { return }
        if Access.ensure(dir, reason: "To show the pictures and links in “\(dir.lastPathComponent)”, Hashtag needs to read that folder.") {
            refreshFolderAccess()
            render(preserveScroll: true)
        }
    }
    /// `Paths.key(fileURL)`, kept so comparing against the open file doesn't touch the disk each time.
    private(set) var fileKey: String?

    /// The editor buffer. Only `userEdited` and loads change it.
    private(set) var text = "" { didSet { updateDirty() } }
    private(set) var diskText = "" { didSet { updateDirty() } }
    /// Encoding the file was read in; saves keep it.
    @ObservationIgnored private var fileEncoding: String.Encoding = .utf8
    /// Modification date when the file was last read or written, to catch writes we didn't see.
    @ObservationIgnored private var diskDate: Date?
    /// A short message shown in a banner (a link that goes nowhere, a file that can't be read…).
    var notice: String?
    /// A brief confirmation ("Copied as rich text") shown over the document for a moment.
    private(set) var toast: String?
    /// The toast reports something that didn't work.
    private(set) var toastFailed = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// Stored, so menus and the window's edited dot don't compare whole documents on every redraw.
    private(set) var isDirty = false

    private func updateDirty() {
        let dirty = fileURL != nil && text != diskText
        if dirty != isDirty { isDirty = dirty }
    }
    var changedOnDisk = false
    var fileMissing = false

    var mode: ViewMode = .preview {
        didSet {
            // Help and About documents live inside the app: they are for reading only.
            if isReadOnly, mode != .preview { mode = .preview; return }
            if mode != .edit, previewStale { render(preserveScroll: true) }
        }
    }
    /// The open file, or with none open the folder, is one of the documents bundled with the app (the
    /// guide, release notes, licences, the Sample Folder).
    var isReadOnly: Bool {
        if let fileKey { return fileKey.hasPrefix(Self.bundlePrefix) }
        return root.map(Self.isBundled) ?? false
    }
    /// Where Save As and Export start: beside the file, but never inside the app (a copy saved there
    /// would break its signature, or simply fail), so Documents for the bundled documents.
    var saveFolder: URL? {
        isReadOnly ? URL(filePath: Paths.home).appending(path: "Documents", directoryHint: .isDirectory)
            : fileURL?.deletingLastPathComponent()
    }
    /// Where a new file would usually go: beside the open one, or in the open folder.
    var newFileFolder: URL? {
        let folder = fileURL.map { $0.deletingLastPathComponent() } ?? root
        guard let folder, !Self.isBundled(folder), fileURL.map(RemoteDocs.isRemoteCopy) != true else { return nil }
        return folder
    }
    /// Judged by where the path really leads: a symlink elsewhere that points into the app is
    /// still one of the app's documents, and must not become a way to edit them.
    static func isBundled(_ url: URL) -> Bool { Paths.key(url).hasPrefix(bundlePrefix) }
    private static let bundlePrefix = Paths.key(Bundle.main.bundleURL) + "/"
    /// The preview is hidden in Edit mode, so renders wait until it shows again.
    @ObservationIgnored private var previewStale = false
    @ObservationIgnored private var staleResetsScroll = false
    @ObservationIgnored private var staleAnchor: String?
    var sidebarTab: SidebarTab {
        didSet { if sidebarTab == .links, sidebarTab != oldValue, linksStale || linkProblems == nil { checkLinks() } }
    }
    var focusMode = false
    /// The ⌘K palette is showing.
    var paletteVisible = false

    var toc: [TOCItem] = []
    var activeHeading: String?
    var tree: [FileNode] = [] {
        didSet { treePathsCache = nil }
    }
    @ObservationIgnored private var treePathsCache: Set<String>?
    var treeTruncated = false

    var findVisible = false
    var findQuery = ""
    var findCount = 0
    var findIndex = -1
    var findFocusToken = 0

    var folderQuery = ""
    var folderResults: [SearchFileResult] = []
    var folderSearching = false

    private(set) var backStack: [URL] = []
    private(set) var forwardStack: [URL] = []

    /// Created the first time something needs the preview, so blank and Welcome windows don't
    /// start a web view.
    @ObservationIgnored private var loadedRenderer: Renderer?
    var renderer: Renderer {
        if let loadedRenderer { return loadedRenderer }
        let renderer = Renderer()
        renderer.workspace = self
        loadedRenderer = renderer
        return renderer
    }
    var rendererIfLoaded: Renderer? { loadedRenderer }
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored weak var editor: EditorController?
    @ObservationIgnored private var folderWatcher: FolderWatcher?
    @ObservationIgnored private var fileWatcher: FileWatcher?
    @ObservationIgnored private var diskCheckTask: Task<Void, Never>?
    @ObservationIgnored private var firstPendingChange: Date?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var treeTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    // MARK: Folder index (tags, graph, link check, palette)

    /// Titles, tags, headings and links of every file in the folder; nil until the first build.
    private(set) var index: FolderIndex?
    /// Broken links from the last check; nil when not checked yet.
    private(set) var linkProblems: [LinkProblem]?
    private(set) var checkingLinks = false
    /// True while the first index of a folder is being built.
    var indexing: Bool { root != nil && index == nil }
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private var indexStale = false
    @ObservationIgnored private var indexRun = 0
    @ObservationIgnored private var linkTask: Task<Void, Never>?
    @ObservationIgnored private var linkDelay: Task<Void, Never>?
    /// The index (or the folder's other files) changed since the last link check.
    @ObservationIgnored private var linksStale = false
    @ObservationIgnored private var firstPendingScan: Date?
    /// A change arrived while an overdue scan was left to finish: scan once more when it does.
    @ObservationIgnored private var rescanPending = false
    /// Folders the last scan left out as generated (relative paths), so their events are ignored too.
    @ObservationIgnored private var generatedFolders: Set<String> = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// The "Fetching…" line that `refreshTask` put in the banner, so cancelling can take it down.
    @ObservationIgnored private var fetchNotice: String?

    private(set) var favourites: [URL] = [] { didSet { favouritePaths = Set(favourites.flatMap { [$0.path, Paths.key($0)] }) } }
    /// Favourites by path (as written and resolved), so a sidebar row can ask without touching the disk.
    private var favouritePaths: Set<String> = []
    private(set) var recentInFolder: [URL] = []

    var isEmpty: Bool { root == nil && fileURL == nil }
    var title: String { fileURL?.lastPathComponent ?? root?.lastPathComponent ?? "Hashtag" }
    var allFiles: [URL] { FileNode.flatten(tree) }

    init(root: URL?, file: URL?) {
        sidebarTab = root == nil ? .contents : .files
        if let root { setRoot(root) }
        if let file { open(file) }
    }

    // MARK: Opening

    func setRoot(_ url: URL) {
        root = url
        generatedFolders = []
        sidebarTab = .files
        indexTask?.cancel()
        indexTask = nil
        linkTask?.cancel()
        linkTask = nil
        linkDelay?.cancel()
        linkDelay = nil
        linksStale = false
        checkingLinks = false
        index = nil
        linkProblems = nil
        loadFolderPrefs()
        startWatching()
        refreshTree(initial: fileURL == nil)
        updateWindow()
    }

    func contains(_ url: URL) -> Bool {
        guard let root else { return false }
        // Either as written (a symlink in the folder that points elsewhere still belongs) or resolved.
        return url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/")
            || Paths.key(url).hasPrefix(Paths.key(root) + "/")
    }

    func isShowing(_ url: URL) -> Bool { fileKey != nil && fileKey == Paths.key(url) }

    @discardableResult
    func open(_ url: URL, anchor: String? = nil, recordHistory: Bool = true) -> Bool {
        let url = url.standardizedFileURL
        if isShowing(url) {
            if let anchor { renderer.scrollToHeading(anchor) }
            return true
        }
        guard resolveUnsavedChanges() else { return false }
        // A file in an allowed folder can be a link to one elsewhere (CLAUDE.md → ../AGENTS.md):
        // that one's folder needs allowing too.
        let target = url.resolvingSymlinksInPath()
        if target != url, !Access.covers(target),
           !Access.ensure(target, reason: "“\(url.lastPathComponent)” is a link to “\(target.lastPathComponent)”, in a folder Hashtag hasn’t been allowed to read.") {
            notice = "“\(url.lastPathComponent)” is a link to a file in a folder Hashtag isn’t allowed to read."
            return false
        }
        let loaded: LoadedFile
        do {
            loaded = try LoadedFile.read(url)
        } catch {
            notice = error.localizedDescription
            return false
        }
        if recordHistory, let current = fileURL {
            backStack.append(current)
            forwardStack.removeAll()
        }
        // Another document is opening: a download started from a link in the last one must not
        // bring the window back to it when it lands.
        cancelRefresh()
        notice = nil
        fileURL = url
        if isReadOnly, mode != .preview { mode = .preview }
        noteRecent(url)
        if RemoteDocs.isRemoteCopy(url) {
            RemoteDocs.noteOpened(url)
            // Pictures that were cleared out of the cache since (they go before the document does).
            // With "Load remote images" off, only for a copy downloaded just now (its server was
            // asked for it a moment ago): reading a saved copy later must not tell the server.
            if AppSettings.shared.loadRemoteImages || (RemoteDocs.age(ofLocal: url) ?? .infinity) < 60 {
                fetchMissingPictures()
            }
        }
        fileEncoding = loaded.encoding
        diskDate = loaded.modified
        text = loaded.text
        diskText = loaded.text
        changedOnDisk = false
        fileMissing = false
        toc = []
        activeHeading = nil
        watchFile()
        render(preserveScroll: false, anchor: anchor)
        keepOtherVersions()
        if !findQuery.isEmpty && findVisible {
            renderer.afterNextRender { [weak self] in self?.renderer.search(self?.findQuery ?? "") }
        }
        updateWindow()
        return true
    }

    /// History only changes once the open has actually happened.
    func goBack() {
        guard let url = backStack.last else { return }
        let current = fileURL
        guard open(url, recordHistory: false) else { return }
        backStack.removeLast()
        if let current { forwardStack.append(current) }
    }

    func goForward() {
        guard let url = forwardStack.last else { return }
        let current = fileURL
        guard open(url, recordHistory: false) else { return }
        forwardStack.removeLast()
        if let current { backStack.append(current) }
    }

    /// A link clicked in the preview, already resolved to a local file.
    func followLink(_ url: URL, anchor: String?) {
        var url = url
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), RemoteDocs.isRemoteCopy(url), url.pathExtension.isEmpty {
            // A web link with no extension is cached as "<name>.md": use that copy if it is there.
            let cached = url.appendingPathExtension("md")
            if FileManager.default.fileExists(atPath: cached.path) { url = cached }
        }
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            // A link inside a downloaded document: fetch its neighbour from the same place.
            if let remote = RemoteDocs.remoteURL(forLocal: url) {
                guard Markdown.isMarkdown(url) || url.pathExtension.isEmpty else {
                    // Anything else (a zip, a web page) belongs in the browser, not in the cache.
                    NSWorkspace.shared.open(remote)
                    return
                }
                let name = url.lastPathComponent
                cancelRefresh()
                let fetching = "Fetching “\(name)”…"
                notice = fetching
                fetchNotice = fetching
                refreshTask = Task { [weak self] in
                    do {
                        let fetched = try await RemoteDocs.fetch(remote)
                        // Opened or clicked something else meanwhile: the copy is cached, but don't pull the window back.
                        guard let self, !Task.isCancelled else { return }
                        self.cancelRefresh()
                        self.open(fetched.local, anchor: anchor)
                    } catch {
                        guard let self, !Task.isCancelled else { return }
                        self.cancelRefresh()
                        self.notice = "Couldn’t fetch “\(name)”: \(error.localizedDescription)"
                    }
                }
                return
            }
            notice = "The link points to “\(url.lastPathComponent)”, which doesn’t exist."
            return
        }
        guard Access.ensure(url, reason: "This link goes to “\(url.lastPathComponent)”, outside the folders Hashtag may read.") else { return }
        Access.used(url)
        cancelRefresh()
        // Inside the download cache only Markdown opens (images are shown in the page); a cached
        // .html or .svg is someone else's file and is never handed to another app.
        if RemoteDocs.isRemoteCopy(url), !isDir.boolValue, !Markdown.isMarkdown(url) {
            if let remote = RemoteDocs.remoteURL(forLocal: url) { NSWorkspace.shared.open(remote) }
            return
        }
        if isDir.boolValue {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if Markdown.isMarkdown(url) {
            open(url, anchor: anchor)
            refreshIfOld(url)
        } else if let file = Self.fileToOpen(forLink: url) {
            NSWorkspace.shared.open(file)
        } else if let text = Self.textFileToOpen(forLink: url) {
            // Source and other text files go to the text editor by name, never to "whatever opens
            // this kind": for a script that could be a program that runs it.
            let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) ?? URL(filePath: "/System/Applications/TextEdit.app")
            NSWorkspace.shared.open([text], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            // A link in a document must never launch a program, install a profile or mount a server
            // by itself: only plain documents (pictures, PDFs, text, audio, video) open directly.
            let alert = NSAlert()
            alert.messageText = "Hashtag doesn’t open “\(url.lastPathComponent)” from a link"
            alert.informativeText = "Links open pictures, PDFs, documents and text files directly. For anything else, you can show it in Finder and decide there.\n\n\(url.path)"
            alert.addButton(withTitle: "Show in Finder")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }

    /// Stops a download started from a link or a background refresh, and takes its "Fetching…"
    /// line down with it (but not a line that something else has put up since).
    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        if let fetchNotice, notice == fetchNotice { notice = nil }
        fetchNotice = nil
    }

    /// A downloaded document last checked more than a day ago is shown at once from the cache and
    /// fetched again behind it; the page reloads if it is still showing and you haven't edited it.
    /// Not with "Load remote images" off: reading a saved copy must not tell the server.
    private func refreshIfOld(_ url: URL) {
        guard AppSettings.shared.loadRemoteImages, isShowing(url), let remote = RemoteDocs.remoteURL(forLocal: url), (RemoteDocs.age(ofLocal: url) ?? 0) > 86_400 else { return }
        cancelRefresh()
        refreshTask = Task { [weak self] in
            guard let fetched = try? await RemoteDocs.fetch(remote), !fetched.keptEdits, let self, !Task.isCancelled,
                  self.isShowing(url), !self.isDirty else { return }
            self.reloadFromDisk()
        }
    }

    private static let plainDocumentExtensions: Set<String> = ["txt", "text", "csv", "tsv", "json", "yaml", "yml", "toml", "log", "rtf",
                                                               "docx", "xlsx", "pptx", "odt", "ods", "odp", "epub"]

    /// Files a link may hand to their own app: pictures, PDFs, audio, video and plain documents that
    /// aren't executable. Everything else (programs, scripts, web pages, archives, shortcuts to
    /// servers, configuration profiles…) is only ever shown in Finder.
    /// The file a link may hand to its own app, or nil when it may not. The link's name proves
    /// nothing: "photo.png" can be a symlink or a Finder alias to a program or a server shortcut,
    /// and the system opens what it points to. So symlinks are followed first, the check is made on
    /// the file found there, and that file (never the link) is what gets opened. Finder aliases
    /// and bundles are refused outright.
    static func fileToOpen(forLink url: URL) -> URL? {
        let target = url.resolvingSymlinksInPath()
        guard let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isAliasFileKey, .isPackageKey]),
              values.isRegularFile == true, values.isAliasFile != true, values.isPackage != true else { return nil }
        return opensFromLink(target) ? target : nil
    }

    /// A link to a text file that has no app of its own on the list above (source code, a script,
    /// LICENSE, a Makefile), to be shown in the text editor. Web pages are left out: people expect
    /// those to open in a browser, which a link in a document must not do with a local file.
    static func textFileToOpen(forLink url: URL) -> URL? {
        let target = url.resolvingSymlinksInPath()
        guard let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isAliasFileKey, .isPackageKey]),
              values.isRegularFile == true, values.isAliasFile != true, values.isPackage != true else { return nil }
        if let type = UTType(filenameExtension: target.pathExtension.lowercased()), !type.isDynamic {
            return type.conforms(to: .text) && !type.conforms(to: .html) ? target : nil
        }
        // No extension, or one the system doesn't know: text if the start of the file has no zero bytes.
        guard let handle = try? FileHandle(forReadingFrom: target) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8192) else { return target }
        return head.contains(0) ? nil : target
    }

    /// The check by name and permissions alone, on a path with no symlinks left in it: use
    /// `fileToOpen(forLink:)` to decide about a link.
    static func opensFromLink(_ url: URL) -> Bool {
        if FileManager.default.isExecutableFile(atPath: url.path) { return false }
        let ext = url.pathExtension.lowercased()
        if plainDocumentExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext), !type.conforms(to: .svg) else { return false }
        return [UTType.image, .pdf, .audio, .movie].contains { type.conforms(to: $0) }
    }

    // MARK: Editing & saving

    func userEdited(_ newText: String) {
        guard newText != text else { return }
        text = newText
        updateWindow()
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            self?.render(preserveScroll: true)
        }
    }

    @discardableResult
    func save() -> Bool {
        guard let fileURL, !isReadOnly else { return false }
        // Write through symlinks (CLAUDE.md → AGENTS.md) instead of replacing the link.
        let target = fileURL.resolvingSymlinksInPath()
        // Someone else wrote the file since we read it and we didn't hear about it: ask first.
        if let onDisk = LoadedFile.modificationDate(target), let diskDate, onDisk > diskDate.addingTimeInterval(0.5),
           let current = try? LoadedFile.read(target), current.text != diskText {
            let alert = NSAlert()
            alert.messageText = "“\(fileURL.lastPathComponent)” changed on disk"
            alert.informativeText = "Another app changed this file after you opened it. Saving replaces those changes with yours."
            alert.addButton(withTitle: "Save Anyway")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
        }
        do {
            do {
                try text.write(to: target, atomically: true, encoding: fileEncoding)
            } catch where fileEncoding != .utf8 {
                // The edit added characters the old encoding can't hold.
                try text.write(to: target, atomically: true, encoding: .utf8)
                fileEncoding = .utf8
            }
            diskText = text
            diskDate = LoadedFile.modificationDate(target)
            changedOnDisk = false
            fileMissing = false
            updateWindow()
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    /// Save the current text to a new place (for a file that was moved or deleted) and switch to it.
    func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(importedAs: "net.daringfireball.markdown")]
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? "Untitled.md"
        panel.directoryURL = saveFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            // The save panel handed over this file for now; keep it, so it reopens next time.
            Access.remember(url)
            Recents.add(url)
            diskText = text
            fileMissing = false
            if let fileURL, fileURL != url { backStack.append(fileURL) }
            fileURL = url.standardizedFileURL
            fileEncoding = .utf8
            diskDate = LoadedFile.modificationDate(url)
            watchFile()
            updateWindow()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Ask what to do with unsaved edits. Returns false if the user cancelled.
    func resolveUnsavedChanges() -> Bool {
        guard isDirty, let fileURL else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(fileURL.lastPathComponent)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn:
            text = diskText
            return true
        default: return false
        }
    }

    /// File → Revert to Saved. With unsaved changes it asks first, since they can't be brought
    /// back; with none it reads the file again and says so.
    func revertToSaved() {
        guard let fileURL else { return }
        // Nothing to go back to: say so before asking whether to throw the changes away.
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            flash("The file is no longer on disk, so there is nothing to revert to. Save to write it again.", failed: true)
            return
        }
        if isDirty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Discard your changes to “\(title)”?"
            alert.informativeText = "The document goes back to what is saved on disk. This can’t be undone."
            alert.addButton(withTitle: "Revert").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let hadChanges = isDirty
        if reloadFromDisk() {
            flash(hadChanges ? "Reverted to the saved document" : "Read again from disk")
        } else {
            flash("Couldn’t read the file. It may have been moved, or you may not have permission to read it.", failed: true)
        }
    }

    /// For a downloaded document: fetch the pictures beside it that aren't saved yet, and show
    /// them. Asked when it opens and when "Load remote images" is switched on while it is open.
    func fetchMissingPictures() {
        guard let url = fileURL, RemoteDocs.isRemoteCopy(url) else { return }
        Task { [weak self] in
            if await RemoteDocs.fetchImages(for: url), let self, self.isShowing(url) { self.render(preserveScroll: true) }
        }
    }

    @discardableResult
    func reloadFromDisk() -> Bool {
        guard let fileURL, let loaded = try? LoadedFile.read(fileURL) else { return false }
        fileEncoding = loaded.encoding
        diskDate = loaded.modified
        diskText = loaded.text
        text = loaded.text
        changedOnDisk = false
        render(preserveScroll: true)
        updateWindow()
        return true
    }

    func keepMyEdits() { changedOnDisk = false }

    // MARK: Live reload

    /// The open file has its own lightweight watch wherever it lives (inside the folder or not);
    /// a folder window also watches its tree for files being added, removed or renamed.
    private func startWatching() {
        folderWatcher?.stop()
        folderWatcher = root.map { dir in
            FolderWatcher(url: dir) { [weak self] events in self?.folderChanged(events) }
        }
    }

    private func watchFile() {
        fileWatcher?.stop()
        fileWatcher = fileURL.map { url in
            FileWatcher(url: url) { [weak self] in self?.scheduleDiskCheck() }
        }
    }

    private func folderChanged(_ events: [FolderWatcher.Event]) {
        guard let root else { return }
        let change = Self.classify(events, rootPath: Self.canonical(Paths.key(root)), generated: generatedFolders,
                                   known: { self.treePaths },
                                   exists: { FileManager.default.fileExists(atPath: $0) })
        // A file written in place changes the index but not the tree: no need to scan the folder again.
        if change.rescan { refreshTree() } else if change.reindex { rebuildIndex() }
        // A picture or other file arriving or going can mend or break a link.
        if change.other { linksMayHaveChanged() }
    }

    /// Files other than Markdown changed. With the Link Check tab showing, check again, but at
    /// most once every two seconds however fast the changes come (the first change starts the
    /// clock, so a steady stream can't put the check off for ever). Otherwise the next time the
    /// tab is shown.
    private func linksMayHaveChanged() {
        guard sidebarTab == .links else { linksStale = true; return }
        guard linkDelay == nil else { return }
        let root = root
        linkDelay = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.linkDelay = nil
            if self.root == root { self.checkLinks() }
        }
    }

    /// What a batch of folder events calls for: scanning the tree again, reading changed Markdown
    /// again, or (for other files) checking links again.
    nonisolated struct FolderChange: Equatable {
        var rescan = false, reindex = false, other = false
    }

    /// `known` gives the Markdown files already in the tree, as paths relative to the folder. It is
    /// only asked when needed. A file that is in the tree and still exists has changed its contents,
    /// however the change is reported: an atomic save (a new file renamed over the old one) looks
    /// like a rename, and must not cost a scan of the whole folder each time.
    /// `generated` gives the folders the last scan left out because of a marker (`FileNode.generatedMarkers`).
    nonisolated static func classify(_ events: [FolderWatcher.Event], rootPath: String, generated: Set<String> = [],
                                     known: () -> Set<String>, exists: (String) -> Bool) -> FolderChange {
        var change = FolderChange()
        var knownPaths: Set<String>?
        for event in events {
            let path = canonical(event.path)
            guard path.hasPrefix(rootPath + "/") || path == rootPath else { continue }
            // Ignore anything under hidden or generated folders (.git, node_modules, build…).
            let relative = String(path.dropFirst(rootPath.count).drop { $0 == "/" })
            let parts = relative.split(separator: "/")
            if parts.contains(where: { $0.hasPrefix(".") || FileNode.skipped.contains(String($0)) }) { continue }
            if !generated.isEmpty, parts.indices.contains(where: { generated.contains(parts[...$0].joined(separator: "/")) }) { continue }
            // Only Markdown files and folders change what the tree shows.
            if event.isDirectory {
                change.rescan = true
                // A folder of pictures renamed or thrown away breaks the links into it, though
                // no Markdown file changed.
                if event.structural { change.other = true }
            } else if Markdown.isMarkdown(path: path) {
                change.reindex = true
                guard event.structural, !change.rescan else { continue }
                if knownPaths == nil { knownPaths = known() }
                if knownPaths?.contains(relative) != true || !exists(path) { change.rescan = true }
            } else if event.structural {
                // Another kind of file appearing, going or moving can mend or break a link to
                // it. One that is only written to (a log, a database) can't.
                change.other = true
            }
        }
        return change
    }

    /// The tree's files as paths relative to the folder ("docs/a.md"), for `classify`.
    private var treePaths: Set<String> {
        if let treePathsCache { return treePathsCache }
        let prefix = (root?.path ?? "") + "/"
        let paths = Set(allFiles.compactMap { $0.path.hasPrefix(prefix) ? String($0.path.dropFirst(prefix.count)) : nil })
        treePathsCache = paths
        return paths
    }

    /// FSEvents reports /private/tmp while Foundation standardizes to /tmp; compare one spelling.
    nonisolated private static func canonical(_ path: String) -> String {
        for prefix in ["/private/tmp/", "/private/var/", "/private/etc/"] where path.hasPrefix(prefix) {
            return String(path.dropFirst("/private".count))
        }
        return path
    }

    /// Debounced, so an agent writing the file many times a second costs one reload per burst
    /// (at most every 150 ms, and never more than 1 s late). The read happens off the main thread.
    private func scheduleDiskCheck() {
        let now = Date()
        if diskCheckTask == nil { firstPendingChange = now }
        diskCheckTask?.cancel()
        let overdue = now.timeIntervalSince(firstPendingChange ?? now) > 1
        diskCheckTask = Task { [weak self] in
            if !overdue { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled, let self, let url = self.fileURL else { return }
            self.diskCheckTask = nil
            self.firstPendingChange = nil
            let result = await Task.detached(priority: .userInitiated) { Result { try LoadedFile.read(url) } }.value
            guard self.fileURL == url else { return }
            self.diskChanged(result)
        }
    }

    /// The file was also saved on another device, and iCloud set one version aside: keep it beside
    /// the text shared from other apps, and say where it is.
    private func keepOtherVersions() {
        guard let url = fileURL, !isReadOnly, !RemoteDocs.isRemoteCopy(url) else { return }
        Task { [weak self] in
            let name = url.lastPathComponent
            let kept = await OtherVersions.take(url) { text, device in
                let file = try RemoteDocs.saveShared(text, title: (OtherVersions.name(name, from: device) as NSString).deletingPathExtension)
                Task { @MainActor in Recents.add(file) }
            }
            guard kept > 0, let self, self.isShowing(url) else { return }
            self.notice = "“\(name)” was saved on two devices at once, and iCloud chose one version. The other is in File → Open Recent."
        }
    }

    private func diskChanged(_ result: Result<LoadedFile, Error>) {
        guard let fileURL else { return }
        defer { keepOtherVersions() }
        guard case .success(let loaded) = result else {
            fileMissing = !FileManager.default.fileExists(atPath: fileURL.path)
            return
        }
        fileMissing = false
        guard loaded.text != diskText else {
            diskDate = loaded.modified
            return
        }
        if isDirty {
            changedOnDisk = true
        } else {
            fileEncoding = loaded.encoding
            diskDate = loaded.modified
            diskText = loaded.text
            text = loaded.text
            render(preserveScroll: true)
        }
    }

    func refreshTree(initial: Bool = false) {
        guard let root else { return }
        // Debounced like the open file's reload: a burst costs one scan, but never more than 1.5 s late,
        // and a scan that has waited that long is left to finish rather than restarted.
        let now = Date()
        if treeTask == nil || firstPendingScan == nil { firstPendingScan = now }
        let overdue = !initial && now.timeIntervalSince(firstPendingScan ?? now) > 1.5
        if overdue, treeTask != nil { rescanPending = true; return }
        rescanPending = false
        treeTask?.cancel()
        treeTask = Task { [weak self] in
            if !initial { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let scan = Task.detached(priority: .userInitiated) { FileNode.scan(root) }
            let result = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.treeTask = nil
            self.firstPendingScan = nil
            if self.tree != result.nodes { self.tree = result.nodes }
            if self.treeTruncated != result.truncated { self.treeTruncated = result.truncated }
            self.generatedFolders = result.generated
            self.rebuildIndex()
            if initial && self.fileURL == nil { self.openDefaultFile() }
            if self.rescanPending { self.refreshTree() }
        }
    }

    private func openDefaultFile() {
        guard let root else { return }
        let names = ["README.md", "readme.md", "Readme.md", "index.md", "INDEX.md"]
        if let name = names.first(where: { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }) {
            open(root.appending(path: name), recordHistory: false)
        }
    }

    // MARK: Folder index

    /// Brought up to date after every tree scan and save. Only files whose size or date changed are
    /// read again, and a build in flight always finishes (a steady stream of changes can't starve it):
    /// changes that arrive meanwhile start one more pass afterwards.
    func rebuildIndex() {
        guard let root else { return }
        guard indexTask == nil else { indexStale = true; return }
        indexRun += 1
        let run = indexRun
        indexTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            while let self, !Task.isCancelled, self.root == root {
                self.indexStale = false
                let previous = self.index
                let built = await FolderIndex.build(self.allFiles, previous: previous)
                guard !Task.isCancelled, self.root == root else { return }
                if built.generation != previous?.generation {
                    self.index = built
                    self.checkLinks()
                }
                if !self.indexStale { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            // Only if a newer run hasn't taken over (after a change of folder).
            if let self, self.indexRun == run { self.indexTask = nil }
        }
    }

    /// One check at a time, and only while the Link Check tab is showing. A check that is running
    /// finishes (so a steady stream of changes can't keep it from ever reporting); one more runs
    /// afterwards if anything changed meanwhile.
    func checkLinks() {
        guard let index, let root else { return }
        guard sidebarTab == .links, linkTask == nil else { linksStale = true; return }
        linksStale = false
        checkingLinks = true
        linkTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { index.problems() }
            let problems = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, self.root == root else { return }
            self.linkProblems = problems
            self.checkingLinks = false
            self.linkTask = nil
            if self.linksStale { self.checkLinks() }
        }
    }

    /// Open `url` and bring `line` (1-based) or a heading into view.
    func jump(to url: URL, line: Int? = nil, heading: String? = nil) {
        if let heading {
            open(url, anchor: heading)
            return
        }
        guard let line else { open(url); return }
        if mode == .edit {
            // The preview isn't rendering in Edit mode, so there is no render to wait for.
            guard open(url) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isShowing(url), let editor = self.editor else { return }
                // The editor may not have been given the new document yet: its line table would
                // still be the last one's. Hand it the text first.
                editor.sync(to: self.text)
                editor.reveal(line: line - 1, matching: "")
            }
            return
        }
        if isShowing(url) { renderer.scrollToLine(line - 1) } else if open(url) {
            renderer.afterNextRender { [weak self] in
                guard let self, self.isShowing(url) else { return }
                self.renderer.scrollToLine(line - 1)
            }
        }
    }

    // MARK: Favourites and recent files (per folder)

    /// A folder inside the app (the Sample Folder) is keyed by its place in the bundle, not on disk:
    /// the app can move (or a Debug build sit in a scratch folder) and its settings shouldn't be left
    /// behind under a path that no longer exists.
    private var folderPrefsKey: String? {
        guard let root else { return nil }
        let key = Paths.key(root)
        if key.hasPrefix(Self.bundlePrefix) { return "folder:@app/" + key.dropFirst(Self.bundlePrefix.count) }
        return "folder:" + key
    }

    private func loadFolderPrefs() {
        guard let key = folderPrefsKey, let root else { favourites = []; recentInFolder = []; return }
        let prefs = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        let resolve = { (list: Any?) in
            ((list as? [String]) ?? []).map { root.appending(path: $0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        favourites = resolve(prefs["favourites"])
        recentInFolder = resolve(prefs["recent"])
    }

    /// Path inside the folder (see `Paths.relative`), or nil outside it.
    func relativePath(_ url: URL) -> String? {
        root.flatMap { Paths.relative(url, to: $0) }
    }

    private func saveFolderPrefs() {
        guard let key = folderPrefsKey else { return }
        let rel = { (urls: [URL]) in urls.compactMap(self.relativePath) }
        if favourites.isEmpty && recentInFolder.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(["favourites": rel(favourites), "recent": rel(recentInFolder)], forKey: key)
        }
    }

    /// Run at launch, off the main thread: forget per-folder settings for folders that are gone.
    @concurrent static func pruneFolderPrefs() async {
        let defaults = UserDefaults.standard
        // (`folder:@app/…` is a folder inside the app, which is always there.)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("folder:") && !key.hasPrefix("folder:@app/") {
            if folderIsGone(String(key.dropFirst("folder:".count))) { defaults.removeObject(forKey: key) }
        }
    }

    /// True only when the folder can be seen to be gone: the folder it was in is there and can be
    /// listed, and this one isn't in it. A folder that merely can't be seen right now keeps its
    /// settings: a drive that isn't plugged in, a network share that isn't mounted, or a place the
    /// system hasn't given Hashtag access to yet (then the folder above can't be listed either).
    nonisolated static func folderIsGone(_ path: String) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) { return false }
        let parts = path.split(separator: "/")
        if parts.first == "Volumes", parts.count >= 2, !fm.fileExists(atPath: "/Volumes/" + parts[1]) { return false }
        let parent = (path as NSString).deletingLastPathComponent
        return (try? fm.contentsOfDirectory(atPath: parent)) != nil
    }

    func isFavourite(_ url: URL) -> Bool { favouritePaths.contains(url.path) }

    func toggleFavourite(_ url: URL) {
        guard contains(url) else { return }
        if isFavourite(url) { favourites.removeAll(where: Paths.same(url)) } else { favourites.append(url) }
        saveFolderPrefs()
    }

    /// The six files opened most recently. A file already listed keeps its place, so the Recent
    /// section doesn't reshuffle under the pointer when you click a row in it.
    private func noteRecent(_ url: URL) {
        guard contains(url), !recentInFolder.contains(where: Paths.same(url)) else { return }
        recentInFolder.insert(url, at: 0)
        if recentInFolder.count > 6 { recentInFolder.removeLast(recentInFolder.count - 6) }
        saveFolderPrefs()
    }

    // MARK: Rendering

    func render(preserveScroll: Bool, anchor: String? = nil) {
        guard let fileURL else { return }
        if mode == .edit {
            previewStale = true
            staleResetsScroll = staleResetsScroll || !preserveScroll
            staleAnchor = anchor ?? staleAnchor
            return
        }
        let resetScroll = staleResetsScroll || !preserveScroll
        let anchor = anchor ?? staleAnchor
        previewStale = false
        staleResetsScroll = false
        staleAnchor = nil
        // A file opened fresh (not a reload) goes back to where it was last read.
        let restore = resetScroll && anchor == nil && AppSettings.shared.rememberPosition ? ScrollMemory.line(for: fileURL) : nil
        renderer.render(markdown: text, directory: fileURL.deletingLastPathComponent(),
                        preserveScroll: !resetScroll, anchor: anchor, restoreLine: restore, docKey: fileURL.path)
    }

    /// For print and export: show the preview, bring it up to date, and run `action` once it has
    /// rendered and been laid out at its real size.
    func whenPreviewReady(_ action: @escaping () -> Void) {
        guard mode == .edit || previewStale else { return action() }
        previewStale = true
        renderer.afterNextRender {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                action()
            }
        }
        if mode == .edit { mode = .preview } else { render(preserveScroll: true) }
    }

    // MARK: Find in document

    func showFind() {
        findVisible = true
        findFocusToken += 1
        if !findQuery.isEmpty { renderer.search(findQuery) }
    }

    func hideFind() {
        findVisible = false
        renderer.clearSearch()
    }

    // MARK: Folder search

    /// Debounced: typing in the search field restarts the timer; Return searches at once.
    func runFolderSearch(immediately: Bool = false) {
        searchTask?.cancel()
        let query = folderQuery
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            folderResults = []
            folderSearching = false
            return
        }
        let files = allFiles
        folderSearching = true
        searchTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            let results = await FolderSearch.run(query, in: files) { [weak self] some in
                if !Task.isCancelled, let self, self.folderQuery == query { self.folderResults = some }
            }
            guard let self, !Task.isCancelled else { return }
            self.folderResults = results
            self.folderSearching = false
        }
    }

    /// Open a folder-search hit and land on that line, with the query highlighted.
    func openSearchResult(_ url: URL, line: Int? = nil) {
        let query = folderQuery
        let reveal = { [weak self] in
            guard let self else { return }
            if self.mode == .edit {
                if let line { self.editor?.reveal(line: line - 1, matching: query) }
            } else {
                self.findQuery = query
                self.findVisible = true
                self.renderer.search(query, fromLine: line.map { $0 - 1 })
            }
        }
        if url == fileURL {
            reveal()
        } else {
            renderer.afterNextRender(reveal)
            open(url)
        }
    }

    // MARK: Editor ↔ preview scroll sync

    func editorScrolled(toLine line: Int) {
        if mode == .split { renderer.scrollToLine(line) }
    }

    func previewScrolled(toLine line: Int) {
        if mode == .split { editor?.scroll(toLine: line) }
        if let fileURL, mode != .edit, !isReadOnly { ScrollMemory.remember(line, for: fileURL) }
    }

    /// The lightbox or a link preview is showing in the page (Esc closes it first).
    @ObservationIgnored var overlayOpen = false

    /// Hovering a link to another Markdown file: send back the start of it for the preview card.
    func peek(_ url: URL, fragment: String? = nil, id: Int) {
        let directory = url.deletingLastPathComponent()
        let title = url.lastPathComponent
        // The page only asks for Markdown links, but it is not trusted to: check again here.
        guard Markdown.isMarkdown(url), AppSettings.shared.linkPreviews else { return }
        let notFetched = !FileManager.default.fileExists(atPath: url.path) && RemoteDocs.isRemoteCopy(url)
        // There, but in a folder Hashtag hasn't been allowed to read (clicking it asks).
        let notAllowed = !Access.covers(url) && FileManager.default.fileExists(atPath: url.path)
        // A link to a #section previews that section (found through the index), not the top of the file.
        let heading = fragment.flatMap { f in index?.file(url)?.headings.first { $0.slug == f || $0.slug == f.lowercased() } }
        Task {
            let start = await Task.detached(priority: .userInitiated) { () -> String? in
                guard let heading else { return LoadedFile.readStart(url) }
                guard let text = try? FolderIndex.readForIndex(url) else { return LoadedFile.readStart(url) }
                // Split as the index does ("\r\n" is one Character, so it wouldn't split on "\n").
                return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                    .split(separator: "\n", omittingEmptySubsequences: false).dropFirst(heading.line - 1).prefix(120).joined(separator: "\n")
            }.value
            guard let start else {
                let note = notFetched ? "*Not downloaded yet. Click the link to fetch it.*"
                    : notAllowed ? "*In a folder Hashtag hasn’t been allowed to read. Click the link to allow it.*" : ""
                renderer.showPeek(id: id, title: title, markdown: note, directory: directory, missing: note.isEmpty)
                return
            }
            renderer.showPeek(id: id, title: heading.map { "\(title) › \($0.text)" } ?? title,
                              markdown: String(start.prefix(6000)), directory: directory, missing: false)
        }
    }

    // MARK: Copy As

    /// Show `message` over the document for a moment, and say it to VoiceOver.
    func flash(_ message: String, failed: Bool = false) {
        toastFailed = failed
        toast = message
        AccessibilityNotification.Announcement(message).post()
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            // A failure says more and matters more: it stays long enough to read.
            try? await Task.sleep(for: .seconds(failed ? 5 : 1.8))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// What's selected in the editor, when the editor is where you are working.
    private var editorSelection: String? {
        guard mode != .preview, let view = editor?.textView, view.window?.firstResponder === view else { return nil }
        let range = view.selectedRange()
        return range.length > 0 ? (view.string as NSString).substring(with: range) : nil
    }

    /// The selection (in the editor or the preview), or the whole document when nothing is selected,
    /// as clean HTML and plain text. Never changes the view mode.
    private func copyPayload(_ done: @escaping (_ html: String, _ text: String, _ selected: Bool) -> Void) {
        let run = { [self] (source: String?, selected: Bool) in
            Task {
                guard let payload = await renderer.copyPayload(markdown: source) else { flash("Couldn’t copy: the preview isn’t ready yet. Try again in a moment.", failed: true); return }
                done(payload.html, payload.text, selected || payload.selected)
            }
        }
        // From the editor, the Markdown itself is rendered for the copy; the preview isn't needed.
        if let selection = editorSelection { _ = run(selection, true) }
        else if mode == .edit { _ = run(text, false) }
        else { whenPreviewReady { _ = run(nil, false) } }
    }

    /// Formatted text other apps (Mail, Notes, Pages, Slack) paste with headings, lists, links and tables intact.
    func copyRichText() {
        copyPayload { [self] html, text, selected in
            let styled = """
            <html><head><meta charset="utf-8"><style>
            body { font: 14px -apple-system, "Helvetica Neue", sans-serif; }
            code, pre { font-family: Menlo, monospace; font-size: 12px; }
            th { text-align: left; } td, th { padding: 3px 10px 3px 0; }
            </style></head><body>\(html)</body></html>
            """
            // RTF is made only if the app pasting asks for it (converting HTML is slow on a long document).
            let provider = RichTextProvider(html: styled)
            richTextProvider = provider
            let item = NSPasteboardItem()
            item.setString(styled, forType: .html)
            item.setString(text, forType: .string)
            item.setDataProvider(provider, forTypes: [.rtf])
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
            flash(selected ? "Copied the selection as rich text" : "Copied the document as rich text")
        }
    }
    @ObservationIgnored private var richTextProvider: RichTextProvider?

    /// The same, as plain words with no Markdown marks.
    func copyPlainText() {
        copyPayload { [self] _, text, selected in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            flash(selected ? "Copied the selection as plain text" : "Copied the document as plain text")
        }
    }

    /// The Markdown source: what's selected in the editor or the page, or else the whole document.
    func copyMarkdown() {
        let put = { [self] (selection: String?) in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(selection ?? text, forType: .string)
            flash(selection == nil ? "Copied the document as Markdown" : "Copied the selection as Markdown")
        }
        if let selection = editorSelection { return put(selection) }
        guard mode != .edit, let renderer = rendererIfLoaded else { return put(nil) }
        Task { put(await renderer.selectionMarkdown()) }
    }

    /// A link that opens this document at the section being read: the web page for a download,
    /// a `hashtag://` link (which only works on this Mac) for a local file.
    var sectionLink: URL? {
        guard let fileURL else { return nil }
        let heading = activeHeading.flatMap { $0.isEmpty ? nil : $0 }
        if let remote = RemoteDocs.remoteURL(forLocal: fileURL),
           var page = URLComponents(url: RemoteDocs.pageURL(for: remote), resolvingAgainstBaseURL: false) {
            page.fragment = heading
            return page.url
        }
        var c = URLComponents()
        c.scheme = "hashtag"
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "path", value: fileURL.path)] + (heading.map { [URLQueryItem(name: "heading", value: $0)] } ?? [])
        return c.url
    }

    func copySectionLink() {
        guard let link = sectionLink else { return }
        let heading = toc.first { $0.id == activeHeading }?.text
        let title = heading ?? self.title
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(link.absoluteString, forType: .string)
        board.setString(link.absoluteString, forType: .URL)
        let escaped = title.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        board.setString("<a href=\"\(link.absoluteString.replacingOccurrences(of: "\"", with: "%22"))\">\(escaped)</a>", forType: .html)
        flash(heading.map { "Copied a link to “\($0)”" } ?? "Copied a link to this document")
    }

    // MARK: Window

    /// Esc anywhere in the document: close find first, then leave Focus Mode.
    func handleEscape() -> Bool {
        if paletteVisible { paletteVisible = false; return true }
        if overlayOpen { renderer.closeOverlay(); overlayOpen = false; return true }
        if findVisible { hideFind(); return true }
        if focusMode { focusMode = false; return true }
        return false
    }

    func updateWindow() {
        guard let window else { return }
        // Title and subtitle come from SwiftUI (navigationTitle/Subtitle), which owns them.
        window.representedURL = fileURL ?? root
        window.isDocumentEdited = isDirty
    }

    /// The folder the file is in, relative to the open folder ("Docs/guides"), plus "Edited".
    var subtitle: String {
        guard let fileURL else { return "" }
        if isReadOnly { return "Comes with Hashtag · read only" }
        if let place = RemoteDocs.place(ofLocal: fileURL) { return isDirty ? "\(place) — Edited" : place }
        let folder = root.map { r -> String in
            let rel = fileURL.deletingLastPathComponent().path.replacingOccurrences(of: r.path, with: "")
            return r.lastPathComponent + rel
        } ?? fileURL.deletingLastPathComponent().lastPathComponent
        return isDirty ? "\(folder) — Edited" : folder
    }

    func close() {
        folderWatcher?.stop()
        folderWatcher = nil
        fileWatcher?.stop()
        fileWatcher = nil
        diskCheckTask?.cancel()
        renderTask?.cancel()
        treeTask?.cancel()
        searchTask?.cancel()
        indexTask?.cancel()
        linkTask?.cancel()
        linkDelay?.cancel()
        refreshTask?.cancel()
        toastTask?.cancel()
        GraphWindowController.close(for: self)
    }

    func revealInFinder() {
        guard let url = fileURL ?? root else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// Makes the RTF flavour of a rich-text copy only when the app pasting asks for it.
final class RichTextProvider: NSObject, NSPasteboardItemDataProvider {
    private let html: String
    init(html: String) { self.html = html }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .rtf, let data = html.data(using: .utf8),
              let rich = NSAttributedString(html: data, options: [.characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
              let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]) else { return }
        item.setData(rtf, forType: .rtf)
    }
}
