import os
import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Tracks every workspace window and decides where an opened file or folder goes.
@Observable
final class AppController {
    static let shared = AppController()
    /// A Graph window has the keyboard: the View menu's zoom items act on it and say so.
    var graphInFront = false

    private(set) var controllers: [WorkspaceWindowController] = []
    var active: Workspace?

    // MARK: Opening

    func open(_ urls: [URL]) { urls.forEach { open($0) } }

    /// Anything the user opens: files, folders, web links, `hashtag://` links.
    func open(_ url: URL, addToRecents: Bool = true) {
        switch url.scheme?.lowercased() {
        case "hashtag": openScheme(url); return
        case "http", "https": openRemote(url); return
        default: break
        }
        let url = url.standardizedFileURL
        // Gone since it was listed (Open Recent, the Welcome screen): say so, rather than doing nothing.
        guard FileManager.default.fileExists(atPath: url.path) else {
            Recents.shared.refresh()
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Hashtag didn’t open “\(url.lastPathComponent)”"
            alert.informativeText = "It isn’t there any more:\n\n\(url.path.replacingOccurrences(of: Paths.home, with: "~"))"
            alert.runModal()
            return
        }
        guard Access.ensure(url, reason: "Hashtag needs your permission to open “\(url.lastPathComponent)”.") else { return }
        Access.used(url)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        // Recents lists files and folders you can reopen, so only add what will open.
        if addToRecents, isDir.boolValue || LoadedFile.isReadable(url) { Recents.add(url) }

        if isDir.boolValue {
            if let existing = controllers.first(where: { $0.workspace.root.map(Paths.same(url)) ?? false }) {
                existing.showWindow(nil)
            } else if let blank = blankWindow() {
                blank.workspace.setRoot(url)
                blank.showWindow(nil)
            } else {
                makeWindow(Workspace(root: url, file: nil))
            }
            return
        }

        if let existing = controllers.first(where: { $0.workspace.isShowing(url) })
            ?? controllers.first(where: { $0.workspace.contains(url) }) {
            existing.workspace.open(url)
            existing.showWindow(nil)
        } else if let blank = blankWindow() {
            blank.workspace.open(url)
            blank.showWindow(nil)
        } else {
            makeWindow(Workspace(root: nil, file: url))
        }
    }

    // MARK: Links from outside (hashtag://)

    /// `hashtag://open?path=/a/b.md`, `?url=https://github.com/…`, `?text=…`, or the short forms
    /// `hashtag:///a/b.md` and `hashtag://https://…`. Any web page or app can send these, so a fetch,
    /// a folder or saved text needs the user's OK first; a Markdown file just opens (it is only shown).
    /// `?pasteboard=1` is the Share extension's hand-off; it skips the questions only when the link
    /// really came from the extension.
    func openScheme(_ url: URL) {
        let text = url.absoluteString
        guard text.lowercased().hasPrefix("hashtag:") else { return }
        var rest = String(text.dropFirst("hashtag:".count))
        if rest.hasPrefix("//") { rest.removeFirst(2) }
        // Short forms first, so a ?path= inside a web link isn't mistaken for ours.
        if rest.lowercased().hasPrefix("http") {
            let fixed = rest.replacingOccurrences(of: #"^(https?)(:?)/+"#, with: "$1://", options: .regularExpression)
            if let link = URL(string: fixed) { openRemote(link, askFirst: true) }
            return
        }
        if rest.hasPrefix("/") {
            // hashtag:///a/b.md#heading
            let path = rest.split(separator: "?").first.map(String.init) ?? rest
            let pieces = path.split(separator: "#", maxSplits: 1).map(String.init)
            openOutsidePath(pieces[0].removingPercentEncoding ?? pieces[0],
                            heading: pieces.count > 1 ? pieces[1].removingPercentEncoding : nil)
            return
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if value("pasteboard") != nil {
            takeShareHandOff(token: value("token"))
        } else if let path = value("path") {
            openOutsidePath(Paths.expandingTilde(path), heading: value("heading"))
        } else if let link = value("url").flatMap(URL.init(string:)) {
            openRemote(link, askFirst: true)
        } else if let shared = value("text"), !shared.isEmpty {
            let preview = shared.prefix(200) + (shared.count > 200 ? "…" : "")
            guard confirmOutside("Open this text in Hashtag?",
                                 detail: "Another app or a web page is handing Hashtag \(shared.count.formatted()) characters of text to save and show:\n\n\(preview)") else { return }
            do { open(try RemoteDocs.saveShared(shared, title: value("title"))) } catch { NSAlert(error: error).runModal() }
        }
    }

    /// True when the link being handled was sent by Hashtag's own Share extension. Any app can write
    /// to the hand-off pasteboard and send `hashtag://open?pasteboard=1`, so only this skips the questions.
    private func linkCameFromShareExtension() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let pid = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value,
              let sender = NSRunningApplication(processIdentifier: pid) else { return false }
        return sender.bundleIdentifier == "com.danleach.hashtag.share"
    }

    /// The Share extension leaves what was shared on a named pasteboard (text can be long), with the
    /// time it did so. A hand-off that is stale, or that the extension didn't send, gets the same
    /// questions as any other link from outside.
    private func takeShareHandOff(token: String?) {
        let board = NSPasteboard(name: .init("com.danleach.hashtag.share"))
        func value(_ name: String) -> String? { board.string(forType: .init("com.danleach.hashtag." + name)) }
        // The link must carry the token the extension left with what it shared. A web page can
        // send "?pasteboard=1" but can't read the pasteboard, so it can't know the token: its link
        // is ignored, and a real share waiting here is left for the real link.
        guard let token, !token.isEmpty, value("token") == token else {
            // Nothing is shown (a web page can send this link at will), but it is written down:
            // an older copy of the Share extension still registered with the system sends no
            // token, and its shares would otherwise vanish without trace.
            Logger(subsystem: "com.danleach.hashtag", category: "share").notice("Share hand-off ignored: the link carried no matching token")
            return
        }
        defer { board.clearContents() }
        guard let stamp = value("time").flatMap(Double.init), abs(Date().timeIntervalSince1970 - stamp) < 30 else { return }
        let trusted = linkCameFromShareExtension()
        if let link = value("url").flatMap(URL.init(string:)) {
            openRemote(link, askFirst: !trusted)
        } else if let path = value("path") {
            if trusted { open(URL(filePath: path)) } else { openOutsidePath(path) }
        } else if let text = board.string(forType: .string), !text.isEmpty {
            if trusted { openShared(text, title: value("title")); return }
            let preview = text.prefix(200) + (text.count > 200 ? "…" : "")
            guard confirmOutside("Open this text in Hashtag?",
                                 detail: "Another app is handing Hashtag \(text.count.formatted()) characters of text to save and show:\n\n\(preview)") else { return }
            do { open(try RemoteDocs.saveShared(text, title: value("title"))) } catch { NSAlert(error: error).runModal() }
        }
    }

    /// A local path named by an outside link: Markdown and text files open; folders ask; anything
    /// else (devices, pipes, huge or binary files) is refused.
    private func openOutsidePath(_ path: String, heading: String? = nil) {
        let url = URL(filePath: path).standardizedFileURL
        // Under the sandbox, a place Hashtag was never given needs your say-so. The question
        // comes first, with no Return-key default, as for any link from outside; then the Allow
        // panel, so a stray Return can't grant a folder.
        var asked = false
        if !Access.covers(url), FileManager.default.fileExists(atPath: url.path) {
            let shown = url.path.replacingOccurrences(of: Paths.home, with: "~")
            guard confirmOutside("Open “\(url.lastPathComponent)” in Hashtag?",
                                 detail: "Another app or a web page asked Hashtag to open:\n\n\(shown)\n\nHashtag will then ask you to allow the folder it is in.") else { return }
            guard Access.ensure(url, reason: "To open “\(url.lastPathComponent)”,") else { return }
            asked = true
        }
        func refuse(_ why: String) {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Hashtag didn’t open “\(url.lastPathComponent)”"
            alert.informativeText = why
            alert.runModal()
        }
        // Judge what the path leads to (CLAUDE.md is often a link to AGENTS.md), not the link itself.
        guard let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .quarantinePropertiesKey]) else {
            return refuse("A link pointed to this file, but it isn’t there any more:\n\n\(url.path.replacingOccurrences(of: Paths.home, with: "~"))")
        }
        NSApp.activate()
        let readable = Markdown.isMarkdown(url) || ["txt", "text"].contains(url.pathExtension.lowercased())
        if values.isDirectory == true {
            let shown = url.path.replacingOccurrences(of: Paths.home, with: "~")
            if asked || confirmOutside("Open this folder in Hashtag?", detail: "Another app or a web page asked Hashtag to open:\n\n\(shown)") { open(url) }
        } else if values.isRegularFile == true, readable, (values.fileSize ?? .max) > LoadedFile.sizeLimit {
            refuse("It is over 50 MB, too large for Hashtag to open.")
        } else if values.isRegularFile == true, readable {
            let alreadyOpen = controllers.contains { $0.workspace.isShowing(url) }
            // A downloaded document fetches its missing pictures from where it came from when it
            // opens. A link from outside mustn't set that off unasked.
            if !alreadyOpen, let host = RemoteDocs.host(ofLocal: url),
               !confirmOutside("Open this downloaded document in Hashtag?",
                               detail: "Another app or a web page asked Hashtag to open a document it downloaded earlier from \(host). Opening it can fetch its pictures from there again.\n\n\(url.lastPathComponent)") { return }
            // A file a browser saved carries the mark macOS puts on downloads. The page that
            // sent this link may be the one that saved it, a moment ago: ask, as for a fetch.
            if !alreadyOpen, RemoteDocs.host(ofLocal: url) == nil, values.quarantineProperties != nil,
               !confirmOutside("Open this downloaded file in Hashtag?",
                               detail: "Another app or a web page asked Hashtag to open a file that was downloaded from the internet:\n\n\(url.path.replacingOccurrences(of: Paths.home, with: "~"))") { return }
            open(url)
            if let heading { show(heading: heading, in: url, alreadyOpen: alreadyOpen) }
        } else {
            refuse("Links can only open Markdown and text files, or folders.")
        }
    }

    /// Opens a file at one of its headings (`id`, as the page gives it), like `hashtag://…&heading=`.
    func open(_ url: URL, atHeading id: String, addToRecents: Bool = false) {
        let url = url.standardizedFileURL
        let alreadyOpen = controllers.contains { $0.workspace.isShowing(url) }
        open(url, addToRecents: addToRecents)
        show(heading: id, in: url, alreadyOpen: alreadyOpen)
    }

    /// Land on a heading in a file that was just opened. A file that is only now loading has no
    /// headings yet, so wait for its first render.
    private func show(heading: String, in url: URL, alreadyOpen: Bool) {
        guard let workspace = controllers.first(where: { $0.workspace.isShowing(url) })?.workspace else { return }
        if alreadyOpen { workspace.jump(to: url, heading: heading) }
        else { workspace.renderer.afterNextRender { workspace.renderer.scrollToHeading(heading) } }
    }

    private var confirming = false

    /// Asks before doing what a link from outside wants. The request can arrive while you are
    /// typing in another app, so no plain key opens: Esc cancels, Return does nothing, and Open
    /// takes ⌘Return or a click. Cancel sits on the right, as in the Open Location sheet. Only one
    /// question shows at a time.
    private func confirmOutside(_ title: String, detail: String) -> Bool {
        guard !confirming else { return false }
        confirming = true
        defer { confirming = false }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail + "\n\n⌘Return opens."
        // Added first, Cancel is the right-hand button and gets Esc from the system; being titled
        // Cancel it is not made the Return-key button.
        alert.addButton(withTitle: "Cancel")
        let open = alert.addButton(withTitle: "Open")
        open.keyEquivalent = "\r"
        open.keyEquivalentModifierMask = .command
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: Remote documents

    /// Download Markdown from the web and open it, showing progress and any error in the Open Location
    /// panel. `askFirst` is for links that arrived from outside: nothing is fetched until the user agrees.
    func openRemote(_ url: URL, askFirst: Bool = false) {
        NSApp.activate()
        OpenLocationController.shared.show(url: url, askFirst: askFirst)
    }

    /// Fetch, open, then bring the images in. Throws what the panel should show.
    func fetchAndOpen(_ url: URL) async throws {
        let fetched = try await RemoteDocs.fetch(url)
        // Cancelled while it downloaded: the copy is cached, but nothing opens.
        try Task.checkCancellation()
        let alreadyOpen = controllers.contains { $0.workspace.isShowing(fetched.local) }
        open(fetched.local)
        guard let workspace = controllers.first(where: { $0.workspace.isShowing(fetched.local) })?.workspace else {
            throw RemoteDocs.Failure.notOpened
        }
        if fetched.keptEdits {
            workspace.notice = "You’ve edited this download, so Hashtag kept your copy instead of fetching it again."
        }
        // https://…/guide.md#install lands on that section. (Images are fetched when the file opens.)
        if let heading = url.fragment(percentEncoded: false), !heading.isEmpty {
            show(heading: heading, in: fetched.local, alreadyOpen: alreadyOpen)
        }
    }

    /// Markdown text from another app becomes a file in Application Support/Hashtag/Shared.
    /// Only for things the user did themselves (Services, Share, paste).
    func openShared(_ text: String, title: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains("\n"), let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           ["http", "https", "file"].contains(scheme) {
            open(url)
            return
        }
        do { open(try RemoteDocs.saveShared(text, title: title)) } catch { NSAlert(error: error).runModal() }
    }

    /// File → Open Location…: paste a GitHub (or any Markdown) link.
    func showOpenLocation() { OpenLocationController.shared.show() }

    private func blankWindow() -> WorkspaceWindowController? {
        controllers.first { $0.workspace.isEmpty }
    }

    func newWindow() {
        if let blank = blankWindow() { blank.showWindow(nil) } else { makeWindow(Workspace(root: nil, file: nil)) }
    }

    /// Name a Markdown file and choose where it goes; it is made there, empty, and opens ready to write in.
    func newFile() {
        let panel = NSSavePanel()
        panel.title = "New File"
        panel.prompt = "Create"
        panel.message = "Name the file and choose where to keep it"
        panel.allowedContentTypes = [UTType(importedAs: "net.daringfireball.markdown")]
        panel.nameFieldStringValue = "Untitled.md"
        let front = controllers.first { $0.window?.isKeyWindow == true } ?? controllers.first { $0.window?.isMainWindow == true }
        if let folder = front?.workspace.newFileFolder { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url?.standardizedFileURL else { return }
        do {
            // (The panel has asked about replacing a file of that name.)
            try Data().write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        // The panel handed over this file for now; keep it, so it reopens next time.
        Access.remember(url)
        open(url)
        guard let controller = controllers.first(where: { $0.workspace.isShowing(url) }) else { return }
        controller.workspace.mode = .edit
        Task {
            // The editor is made the next time the window draws, unless it was showing already.
            for _ in 0..<40 {
                if let text = controller.workspace.editor?.textView, let window = text.window, window === controller.window {
                    window.makeFirstResponder(text)
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private func makeWindow(_ workspace: Workspace) {
        let controller = WorkspaceWindowController(workspace: workspace)
        if let last = controllers.last?.window, let window = controller.window {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        }
        controllers.append(controller)
        if let intro = introWindow, intro.isVisible, let window = controller.window {
            intro.addTabbedWindow(window, ordered: .above)
            introWindow = nil
        }
        controller.showWindow(nil)
    }

    func windowClosed(_ controller: WorkspaceWindowController) {
        controllers.removeAll { $0 === controller }
        if active === controller.workspace { active = nil }
    }

    /// `folders`: true = folders only, false = files only, nil = either.
    func showOpenPanel(folders: Bool? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = folders != true
        panel.canChooseDirectories = folders != false
        panel.allowsMultipleSelection = true
        var types = Markdown.extensions.compactMap { UTType(filenameExtension: $0) } + [.plainText]
        if folders != false { types.append(.folder) }
        panel.allowedContentTypes = types
        switch folders {
        case true?: panel.message = "Choose a folder of Markdown files"
        case false?: panel.message = "Choose Markdown files"
        default: panel.message = "Choose Markdown files or a folder"
        }
        panel.prompt = "Open"
        panel.begin { response in
            guard response == .OK else { return }
            self.open(panel.urls)
        }
    }

    /// Turn a single-file window into a folder window, unless another window already has that folder.
    func openEnclosingFolder(of workspace: Workspace) {
        guard let dir = workspace.fileURL?.deletingLastPathComponent(),
              Access.ensure(dir, reason: "To show the folder “\(dir.lastPathComponent)”, Hashtag needs your permission.") else { return }
        if let existing = controllers.first(where: { $0.workspace.root.map(Paths.same(dir)) ?? false }) {
            existing.showWindow(nil)
        } else {
            workspace.setRoot(dir)
        }
    }

    // MARK: Session

    private let sessionKey = "openWorkspaces"
    /// For folder windows: the file each was showing, by folder path, so it reopens where you were.
    private let sessionFilesKey = "openWorkspaceFiles"

    func saveSession() {
        // Not the guide or licences opened from Help and About: those belong to the app, not the session.
        let workspaces = controllers.map(\.workspace).filter { ws in
            (ws.root ?? ws.fileURL).map { !Workspace.isBundled($0) } ?? false
        }
        UserDefaults.standard.set(workspaces.compactMap { ($0.root ?? $0.fileURL)?.path }, forKey: sessionKey)
        var files: [String: String] = [:]
        for ws in workspaces {
            if let root = ws.root, let file = ws.fileURL, !Workspace.isBundled(file) { files[root.path] = file.path }
        }
        UserDefaults.standard.set(files, forKey: sessionFilesKey)
    }

    private var sessionFiles: [String: String] {
        UserDefaults.standard.dictionary(forKey: sessionFilesKey) as? [String: String] ?? [:]
    }

    /// Paths (as `Paths.key`) the next launch will reopen, so housekeeping leaves them alone.
    var sessionKeys: Set<String> {
        let paths = (UserDefaults.standard.stringArray(forKey: sessionKey) ?? []) + sessionFiles.values
        return Set(paths.map { Paths.key(URL(filePath: $0)) })
    }

    /// Set once a launch has had the chance to show the guide (or had no need to).
    private let introducedKey = "introducedGuide"
    /// The guide a first launch opened, for a short while: a file that arrives from Finder just
    /// after joins it as a tab instead of opening a second window.
    private weak var introWindow: NSWindow?

    /// What a launch with nothing handed to it does. The guide only for someone new: never in place
    /// of windows to restore, and not for anyone with recent files (they've used Hashtag before).
    nonisolated static func showsGuide(introduced: Bool, hasSession: Bool, hasRecents: Bool) -> Bool {
        !introduced && !hasSession && !hasRecents
    }

    /// A launch that opened something itself (a file from Finder, a link) counts as introduced, so
    /// the guide never turns up later in place of the windows that launch left open.
    func markIntroduced() { UserDefaults.standard.set(true, forKey: introducedKey) }

    private let lastVersionKey = "lastVersion"

    /// Whether this launch is the first of a newer version for someone who used an older one.
    /// Nothing for a new install (that gets the guide), a reinstall of the same version or a
    /// downgrade. Versions before this was recorded were all 1.0.0, so someone who used Hashtag
    /// before (`usedBefore`) without a record ran 1.0.0.
    nonisolated static func showsWhatsNew(lastVersion: String?, current: String, usedBefore: Bool) -> Bool {
        guard let last = lastVersion ?? (usedBefore ? "1.0.0" : nil) else { return false }
        return current.compare(last, options: .numeric) == .orderedDescending
    }

    /// Notes this launch's version and says whether it is an update to show What's New for. Call
    /// before anything marks the guide as seen, since that is how an older user is told from a new one.
    func noteLaunchedVersion() -> Bool {
        let defaults = UserDefaults.standard
        let current = AppVersion.current
        let last = defaults.string(forKey: lastVersionKey)
        let usedBefore = defaults.bool(forKey: introducedKey) || !(defaults.stringArray(forKey: sessionKey) ?? []).isEmpty
            || !Recents.shared.urls.isEmpty
        let update = Self.showsWhatsNew(lastVersion: last, current: current, usedBefore: usedBefore)
        // Never wound back by running an older copy, so the newer one's notes don't show twice.
        if last.map({ current.compare($0, options: .numeric) == .orderedDescending }) ?? true {
            defaults.set(current, forKey: lastVersionKey)
        }
        return update
    }

    func restoreOrWelcome() {
        let paths = UserDefaults.standard.stringArray(forKey: sessionKey) ?? []
        let introduced = UserDefaults.standard.bool(forKey: introducedKey)
        markIntroduced()
        if Self.showsGuide(introduced: introduced, hasSession: !paths.isEmpty, hasRecents: !Recents.shared.urls.isEmpty),
           ProjectLinks.bundled(.guide) != nil {
            ProjectLinks.show(.guide)
            introWindow = controllers.last?.window
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.introWindow = nil }
            return
        }
        let files = sessionFiles
        // (Only what it may still read: a relaunch never opens a run of permission questions.)
        let readable = { (url: URL) in Access.covers(url) && FileManager.default.fileExists(atPath: url.path) }
        let urls = paths.map { URL(filePath: $0) }.filter(readable)
        if urls.isEmpty { newWindow(); return }
        for url in urls {
            open(url)
            // A folder window goes back to the file it was showing, not the folder's README.
            guard let file = files[url.path].map({ URL(filePath: $0) }), readable(file),
                  let window = controllers.first(where: { $0.workspace.root.map(Paths.same(url.standardizedFileURL)) ?? false })
            else { continue }
            window.workspace.open(file, recordHistory: false)
        }
    }

    func confirmQuit() -> Bool {
        for controller in controllers where controller.workspace.isDirty {
            controller.showWindow(nil)
            if !controller.workspace.resolveUnsavedChanges() { return false }
        }
        return true
    }
}

final class WorkspaceWindowController: NSWindowController, NSWindowDelegate {
    let workspace: Workspace

    init(workspace: Workspace) {
        self.workspace = workspace
        let root = WorkspaceView(workspace: workspace)
            .environment(AppSettings.shared)
        let host = NSHostingController(rootView: root)
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.setContentSize(NSSize(width: 1120, height: 780))
        window.center()
        window.tabbingIdentifier = "HashtagWorkspace"
        window.isReleasedWhenClosed = false
        // SwiftUI's title bridging only pushes changes; a window made with its file already open
        // would otherwise keep AppKit's "Untitled".
        window.title = workspace.title
        window.subtitle = workspace.subtitle
        super.init(window: window)
        window.delegate = self
        workspace.window = window
        workspace.updateWindow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowShouldClose(_ sender: NSWindow) -> Bool { workspace.resolveUnsavedChanges() }

    func windowWillClose(_ notification: Notification) {
        workspace.close()
        AppController.shared.windowClosed(self)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        AppController.shared.active = workspace
    }
}
