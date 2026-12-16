import SwiftUI
import UniformTypeIdentifiers

@main
struct HashtagApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Settings live in SettingsWindowController (AppKit-hosted windows can't use SettingsLink);
        // this scene only exists because an App needs one, and its menu item is replaced.
        Settings { EmptyView() }
            .commands { HashtagCommands() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before anything reads a file: the folders and files this app was given before.
        Access.restore()
        AppSettings.shared.applyAppAppearance()
        NSWindow.allowsAutomaticWindowTabbing = true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosting unit tests: open nothing, restore nothing.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        // `Hashtag.app/Contents/MacOS/Hashtag <path>…` opens paths directly (handy from a terminal).
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        let paths = args
            .map { arg -> URL? in
                if arg.range(of: "^(https?|hashtag)://", options: .regularExpression) != nil { return URL(string: arg) }
                let url = URL(filePath: (arg as NSString).expandingTildeInPath)
                return FileManager.default.fileExists(atPath: url.path) ? url : nil
            }
            .compactMap { $0 }
        if !paths.isEmpty { AppController.shared.open(paths) }
        // Housekeeping, off the main thread: old downloads and settings for folders that are gone.
        let reopening = AppController.shared.sessionKeys
        Task {
            await RemoteDocs.prune(keeping: reopening)
            await Workspace.pruneFolderPrefs()
        }
        // Services → Open in Hashtag (selected text or a link, from any app).
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        // Files opened from Finder arrive around launch; only restore if none did. After an
        // update, What's New comes up in front of whatever opened.
        DispatchQueue.main.async {
            let updated = AppController.shared.noteLaunchedVersion()
            if AppController.shared.controllers.isEmpty { AppController.shared.restoreOrWelcome() } else { AppController.shared.markIntroduced() }
            if updated { DispatchQueue.main.async { WhatsNewWindowController.shared.show() } }
        }
        #if DEBUG
        DebugSnapshot.scheduleIfRequested()
        DebugSnapshot.captureSettingsIfRequested()
        DebugSnapshot.checkMenusIfRequested()
        DebugSnapshot.captureAboutIfRequested()
        DebugSnapshot.captureWhatsNewIfRequested()
        #endif
    }

    private let services = ServiceProvider()

    func application(_ application: NSApplication, open urls: [URL]) {
        AppController.shared.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppController.shared.newWindow() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { ScrollMemory.save() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppController.shared.saveSession()
        return AppController.shared.confirmQuit() ? .terminateNow : .terminateCancel
    }
}

/// Menu actions that need a window, export panels, or routing between the editor and the preview.
enum Actions {
    private static var editorIsFocused: MarkdownTextView? {
        NSApp.keyWindow?.firstResponder as? MarkdownTextView
    }

    private static func textFinder(_ action: NSTextFinder.Action) -> Bool {
        guard let editor = editorIsFocused else { return false }
        let item = NSMenuItem()
        item.tag = action.rawValue
        editor.performTextFinderAction(item)
        return true
    }

    static func find(_ ws: Workspace) {
        if textFinder(.showFindInterface) { return }
        // In Edit mode the document is the editor: use its own find bar.
        if ws.mode == .edit, let tv = ws.editor?.textView {
            tv.window?.makeFirstResponder(tv)
            _ = textFinder(.showFindInterface)
            return
        }
        ws.showFind()
    }

    static func findNext(_ ws: Workspace) {
        if textFinder(.nextMatch) { return }
        ws.renderer.searchNext()
    }

    static func findPrevious(_ ws: Workspace) {
        if textFinder(.previousMatch) { return }
        ws.renderer.searchPrevious()
    }

    static func searchFolder(_ ws: Workspace) {
        ws.sidebarTab = .search
        ws.focusMode = false
    }

    private static func savePanel(_ ws: Workspace, type: UTType, ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        let base = ws.fileURL?.deletingPathExtension().lastPathComponent ?? "Document"
        panel.nameFieldStringValue = "\(base).\(ext)"
        if let dir = ws.saveFolder { panel.directoryURL = dir }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func exportPDF(_ ws: Workspace) {
        guard let window = ws.window, ws.fileURL != nil, let url = savePanel(ws, type: .pdf, ext: "pdf") else { return }
        ws.whenPreviewReady {
            ws.renderer.printOperation(savingTo: url).runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        }
    }

    static func print(_ ws: Workspace) {
        guard let window = ws.window, ws.fileURL != nil else { return }
        ws.whenPreviewReady {
            ws.renderer.printOperation().runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        }
    }

    static func exportHTML(_ ws: Workspace) {
        guard ws.fileURL != nil, let url = savePanel(ws, type: .html, ext: "html") else { return }
        ws.whenPreviewReady {
            Task {
                guard let html = await ws.renderer.exportHTML(title: ws.title) else { return }
                do { try html.write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
            }
        }
    }
}

struct HashtagCommands: Commands {
    private var app: AppController { .shared }
    private var settings: AppSettings { .shared }
    private var ws: Workspace? { app.active }

    /// ⌘+ and ⌘−: the graph when its window has the keyboard, otherwise the text size.
    private func zoom(_ direction: Double) {
        if let graph = GraphWindowController.key { graph.commands.send(.zoom(direction > 0 ? 1.3 : 1 / 1.3)) }
        else { settings.zoom(direction) }
    }
    private var hasFile: Bool { ws?.fileURL != nil }
    /// The guide, release notes and licences open for reading only.
    private var readOnly: Bool { ws?.isReadOnly ?? false }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Hashtag") { AboutWindowController.shared.show() }
        }

        CommandGroup(replacing: .help) {
            Button("Hashtag Guide") { ProjectLinks.show(.guide) }
                .keyboardShortcut("?")
            Button("Sample Folder") { ProjectLinks.showSampleFolder() }
            Button("What’s New in Hashtag") {
                if !WhatsNewWindowController.shared.show() { ProjectLinks.show(.releaseNotes) }
            }
            Button("Release Notes") { ProjectLinks.show(.releaseNotes) }
            Divider()
            Button("Feedback on GitHub") { NSWorkspace.shared.open(ProjectLinks.discussions) }
            Button("Report a Problem…") { NSWorkspace.shared.open(ProjectLinks.newIssue) }
            Divider()
            Button("Hashtag on GitHub") { NSWorkspace.shared.open(ProjectLinks.repo) }
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { SettingsWindowController.shared.show() }
                .keyboardShortcut(",")
        }

        CommandGroup(replacing: .newItem) {
            Button("New File…") { app.newFile() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Window") { app.newWindow() }
                .keyboardShortcut("n")
            Button("Open…") { app.showOpenPanel() }
                .keyboardShortcut("o")
            Button("Open Location…") { app.showOpenLocation() }
                .keyboardShortcut("l")
            Menu("Open Recent") {
                ForEach(Recents.urls, id: \.self) { url in
                    Button(Recents.label(for: url)) { app.open(url) }
                }
                Divider()
                Button("Clear Menu") { Recents.clear() }
            }
        }

        CommandGroup(after: .saveItem) {
            Button("Save") { ws?.save() }
                .keyboardShortcut("s")
                .disabled(!hasFile || readOnly)
            // Also the way to read the file again from disk when nothing is unsaved.
            Button("Revert to Saved") { ws?.revertToSaved() }
                .disabled(!hasFile)
            Divider()
            Button("Export as PDF…") { ws.map(Actions.exportPDF) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!hasFile)
            Button("Export as HTML…") { ws.map(Actions.exportHTML) }
                .disabled(!hasFile)
            Divider()
            Button((ws?.fileURL).map { ws?.isFavourite($0) ?? false } ?? false ? "Remove from Favourites" : "Add to Favourites") {
                if let url = ws?.fileURL { ws?.toggleFavourite(url) }
            }
                .keyboardShortcut("d")
                .disabled(!((ws?.fileURL).map { ws?.contains($0) ?? false } ?? false))
                // Favourites belong to a folder: say so where the item is dimmed.
                .help(ws?.root == nil ? "Open a folder to keep favourites in it"
                      : (ws?.fileURL).map { ws?.contains($0) ?? false } == false ? "Favourites are kept per folder, and this file is outside the open folder" : "")
            // Not for the app's own documents: Finder would open the inside of the app.
            Button("Reveal in Finder") { ws?.revealInFinder() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(ws?.isEmpty ?? true || readOnly)
        }

        CommandGroup(replacing: .printItem) {
            Button("Print…") { ws.map(Actions.print) }
                .keyboardShortcut("p")
                .disabled(!hasFile)
        }

        CommandGroup(after: .pasteboard) {
            Menu("Copy As") {
                Button("Rich Text") { ws?.copyRichText() }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                Button("Plain Text") { ws?.copyPlainText() }
                Button("Markdown") { ws?.copyMarkdown() }
            }
            .disabled(!hasFile)
            Button("Copy Link to This Section") { ws?.copySectionLink() }
                .keyboardShortcut("c", modifiers: [.command, .control])
                .disabled(!hasFile)
        }

        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find…") { ws.map(Actions.find) }
                .keyboardShortcut("f")
                .disabled(!hasFile)
            Button("Find Next") { ws.map(Actions.findNext) }
                .keyboardShortcut("g")
                .disabled(!hasFile)
            Button("Find Previous") { ws.map(Actions.findPrevious) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!hasFile)
            Button("Search in Folder…") { ws.map(Actions.searchFolder) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(ws?.root == nil)
        }

        CommandGroup(before: .sidebar) {
            ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { index, mode in
                Button(mode.label) { ws?.mode = mode }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(!hasFile || (readOnly && mode != .preview))
            }
            Divider()
            ForEach(Array(SidebarTab.allCases.enumerated()), id: \.element) { index, tab in
                Button("Show \(tab.label)") {
                    ws?.focusMode = false
                    ws?.sidebarTab = tab
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                .disabled(ws == nil)
            }
            Divider()
            Button((ws?.focusMode ?? false) ? "Exit Focus Mode" : "Focus Mode") { ws?.focusMode.toggle() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!hasFile)
            // Sections fold in the preview, which Edit mode doesn't show.
            Button("Collapse All Sections") { ws?.renderer.setAllFolds(true) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!hasFile || ws?.mode == .edit)
            Button("Expand All Sections") { ws?.renderer.setAllFolds(false) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!hasFile || ws?.mode == .edit)
            Divider()
            // In the Graph window these three zoom the graph, not the text of the document behind it.
            Button(app.graphInFront ? "Zoom to Fit" : "Actual Size") {
                if let graph = GraphWindowController.key { graph.commands.send(.fit); return }
                settings.fontSize = 16
                // Also undo any pinch zoom on the page.
                for c in app.controllers { c.workspace.rendererIfLoaded?.webView.magnification = 1 }
            }
                .keyboardShortcut("0")
            Button(app.graphInFront ? "Zoom In" : "Bigger") { zoom(1) }
                .keyboardShortcut("+")
            // ⌘= is what most people press for "bigger" (no Shift needed).
            Button("Bigger") { zoom(1) }
                .keyboardShortcut("=")
                .hidden()
            Button(app.graphInFront ? "Zoom Out" : "Smaller") { zoom(-1) }
                .keyboardShortcut("-")
            Picker("Appearance", selection: Binding(get: { settings.theme }, set: { settings.theme = $0 })) {
                ForEach(AppSettings.Theme.allCases) { Text($0.label).tag($0) }
            }
            Picker("Line Width", selection: Binding(get: { settings.width }, set: { settings.width = $0 })) {
                ForEach(AppSettings.Width.allCases) { Text($0.label).tag($0) }
            }
            Divider()
        }

        CommandMenu("Go") {
            Button("Go to File or Heading…") {
                ws?.focusMode = false
                ws?.paletteVisible.toggle()
            }
                .keyboardShortcut("k")
                .disabled(ws == nil || (ws?.root == nil && ws?.fileURL == nil))
            Button("Show Graph") { ws.map(GraphWindowController.show) }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(ws?.root == nil)
            Divider()
            Button("Back") { ws?.goBack() }
                .keyboardShortcut("[")
                .disabled(ws?.backStack.isEmpty ?? true)
            Button("Forward") { ws?.goForward() }
                .keyboardShortcut("]")
                .disabled(ws?.forwardStack.isEmpty ?? true)
        }
    }
}

/// Services menu: "Open in Hashtag" takes a selected link or Markdown text from any app.
final class ServiceProvider: NSObject {
    @objc func openInHashtag(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if let url = (pboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first {
            AppController.shared.open(url)
        } else if let text = pboard.string(forType: .string), !text.isEmpty {
            AppController.shared.openShared(text)
        } else {
            error.pointee = "Nothing to open." as NSString
        }
    }
}
