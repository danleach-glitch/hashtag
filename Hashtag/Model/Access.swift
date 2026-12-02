import AppKit

/// Where Hashtag may read and write under the App Store sandbox.
///
/// A sandboxed app can only reach what the user handed it this session (the Open panel, Finder,
/// a drag) plus its own container. Hashtag keeps a security-scoped bookmark for each file or folder
/// it is handed, so windows, recent files and favourites reopen after a relaunch, and asks with
/// an Open panel when it needs somewhere it was never given (a recent file from before, a link out
/// of the folder, a `hashtag://` link from another app).
///
/// Outside the sandbox (Debug builds, tests) everything is reachable and nothing is asked.
@MainActor enum Access {
    nonisolated static let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    private static let defaultsKey = "accessBookmarks"
    /// Bookmarks kept between launches. Each moves to the front when used, so a full list lets
    /// go of the one used longest ago. (Nothing is let go while the app runs.)
    static let limit = 200

    /// `Paths.key` of every file or folder reachable through a bookmark or a grant this session.
    private(set) static var roots: [String] = []

    // MARK: At launch

    /// Turn the saved bookmarks back into access. Call before anything reads a file.
    static func restore() {
        guard sandboxed else { return }
        var kept: [[String: Any]] = []
        for entry in saved() {
            guard let data = entry["bookmark"] as? Data else { continue }
            var stale = false
            // Never mount a server or show a dialog to find something at launch; a drive that
            // isn't plugged in now keeps its bookmark for when it is.
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                  url.startAccessingSecurityScopedResource() else {
                kept.append(entry)
                continue
            }
            let key = Paths.key(url)
            if !roots.contains(key) { roots.append(key) }
            // A moved or renamed item still resolves, but its bookmark should be made again.
            let fresh = stale ? (try? url.bookmarkData(options: .withSecurityScope)) ?? data : data
            if !kept.contains(where: { $0["path"] as? String == key }) { kept.append(["path": key, "bookmark": fresh]) }
        }
        UserDefaults.standard.set(kept, forKey: defaultsKey)
    }

    // MARK: Asking and remembering

    /// Whether `url` can be read now. Inside the app itself, its container and temporary folder
    /// it always can.
    static func covers(_ url: URL) -> Bool {
        guard sandboxed else { return true }
        let key = Paths.key(url)
        let own = [Bundle.main.bundlePath, NSHomeDirectory(), NSTemporaryDirectory()].map { Paths.tidy(URL(filePath: $0).resolvingSymlinksInPath().path) }
        return isInside(key, roots: roots + own)
    }

    /// `key` is one of `roots` or inside one of them (by whole path components).
    nonisolated static func isInside(_ key: String, roots: [String]) -> Bool {
        roots.contains { root in
            let root = root.hasSuffix("/") && root.count > 1 ? String(root.dropLast()) : root
            return key == root || key.hasPrefix(root == "/" ? "/" : root + "/")
        }
    }

    /// Keep access to something the system just handed over (from the Open panel, Finder or a
    /// drag). Returns false if there is no access to keep: it wasn't handed over.
    @discardableResult
    static func remember(_ url: URL) -> Bool {
        guard sandboxed else { return true }
        guard let data = try? url.bookmarkData(options: .withSecurityScope) else { return false }
        let key = Paths.key(url)
        save(saved().filter { $0["path"] as? String != key }, first: ["path": key, "bookmark": data])
        if !roots.contains(key) { roots.append(key) }
        return true
    }

    /// `url` is being opened: the bookmark that reaches it moves to the front.
    static func used(_ url: URL) {
        guard sandboxed else { return }
        let paths = saved().compactMap { $0["path"] as? String }
        guard let path = bookmark(reaching: Paths.key(url), among: paths), path != paths.first else { return }
        var list = saved()
        guard let index = list.firstIndex(where: { $0["path"] as? String == path }) else { return }
        let entry = list.remove(at: index)
        save(list, first: entry)
    }

    /// Of `paths`, the one that most closely contains `key` (the deepest).
    nonisolated static func bookmark(reaching key: String, among paths: [String]) -> String? {
        paths.filter { isInside(key, roots: [$0]) }.max { $0.count < $1.count }
    }

    private static func save(_ rest: [[String: Any]], first: [String: Any]) {
        UserDefaults.standard.set(Array(([first] + rest).prefix(limit)), forKey: defaultsKey)
    }

    /// Make sure `url` can be read: if not, ask for the folder it is in (or the folder itself)
    /// with an Open panel already showing it. `reason` says who wants it, in a sentence.
    /// True if it can be read now.
    static func ensure(_ url: URL, reason: String) -> Bool {
        if covers(url) { return true }
        // Handed over by the system just now (Finder, a drag): remembering it is enough.
        if remember(url), covers(url) { return true }
        // Something that isn't there has no folder to allow (whether it exists can be seen
        // without permission): the caller says it is missing.
        // A link (CLAUDE.md → ../AGENTS.md) needs what it leads to: ask where that is.
        let real = url.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDir), !asking else { return false }
        asking = true
        defer { asking = false }
        let folder = isDir.boolValue ? real : real.deletingLastPathComponent()
        NSApp.activate()
        let panel = NSOpenPanel()
        // The folder, which also covers its pictures and neighbours; or, for a file, the file alone.
        panel.canChooseFiles = !isDir.boolValue
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = folder
        panel.prompt = "Allow"
        panel.message = "\(reason) Hashtag can only read folders you allow: click Allow to let it read “\(folder.lastPathComponent)”."
        guard panel.runModal() == .OK, let chosen = panel.url else { return false }
        guard isInside(Paths.key(url), roots: [Paths.key(chosen)]) else {
            let alert = NSAlert()
            alert.messageText = "“\(chosen.lastPathComponent)” doesn’t contain “\(url.lastPathComponent)”"
            alert.informativeText = "Nothing was allowed. To open it, allow the folder it is in: “\(folder.lastPathComponent)”."
            alert.runModal()
            return false
        }
        remember(chosen)
        return covers(url)
    }

    /// One Allow panel at a time.
    private static var asking = false

    private static func saved() -> [[String: Any]] {
        (UserDefaults.standard.array(forKey: defaultsKey) as? [[String: Any]]) ?? []
    }
}
