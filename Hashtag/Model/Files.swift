import Foundation
#if os(macOS)
import AppKit
#endif
import Observation

nonisolated enum Paths {
    /// Compare file URLs by their normalised path ("/a/b" == "/a/b/" == "/private/tmp/…" vs "/tmp/…").
    static func key(_ url: URL) -> String { tidy(url.standardizedFileURL.resolvingSymlinksInPath().path) }

    /// The spelling `key` gives a path once its symlinks are dealt with: no trailing slash, and
    /// /tmp, /var and /etc without "/private".
    static func tidy(_ path: String) -> String {
        var path = path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        // /tmp, /var and /etc are links into /private; spell them one way whether or not they exist.
        for prefix in ["/private/tmp", "/private/var", "/private/etc"]
        where path == prefix || path.hasPrefix(prefix + "/") {
            path.removeFirst("/private".count)
        }
        return path
    }
    static func same(_ a: URL) -> (URL) -> Bool { { key($0) == key(a) } }

    /// The path of `url` inside `root` as written (so a symlinked file keeps its own name), else as
    /// resolved (a folder opened as /tmp/x holds files listed as /private/tmp/x/…); nil if outside.
    static func relative(_ url: URL, to root: URL) -> String? {
        let plain = root.standardizedFileURL.path + "/", path = url.standardizedFileURL.path
        if path.hasPrefix(plain) { return String(path.dropFirst(plain.count)) }
        let base = key(root) + "/", resolved = key(url)
        return resolved.hasPrefix(base) ? String(resolved.dropFirst(base.count)) : nil
    }

    /// The user's own home folder. (Under the sandbox `NSHomeDirectory()` is the app's container.)
    static let home: String = {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }()

    /// In the Trash, or Recently Deleted on iPhone: a bookmark follows a file there, where what is
    /// saved to it would go when the Trash is emptied.
    static func isDeleted(_ url: URL) -> Bool { url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" } }

    /// `~` and `~/…` against the real home folder.
    static func expandingTilde(_ path: String) -> String {
        if path == "~" { return home }
        return path.hasPrefix("~/") ? home + path.dropFirst(1) : path
    }
}

/// A text file read from disk, with the encoding and date needed to save it back faithfully.
nonisolated struct LoadedFile {
    let text: String
    let encoding: String.Encoding
    let modified: Date?

    /// Largest file Hashtag will load (a 50 MB Markdown file is already far past readable).
    static let sizeLimit = 50_000_000

    enum Failure: LocalizedError {
        case binary(String), unreadable(String), tooLarge(String), notAFile(String)
        var errorDescription: String? {
            switch self {
            case .tooLarge(let name): "“\(name)” is over 50 MB, too large for Hashtag to open."
            case .notAFile(let name): "“\(name)” isn’t an ordinary file, so Hashtag can’t show it."
            case .binary(let name): "“\(name)” isn’t a text file, so Hashtag can’t show it."
            case .unreadable(let name): "Hashtag couldn’t read “\(name)”."
            }
        }
    }

    /// An ordinary file within the size limit.
    static func isReadable(_ url: URL) -> Bool {
        guard let v = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
        return v.isRegularFile == true && (v.fileSize ?? 0) <= sizeLimit
    }

    /// The first `limit` bytes as text, for previews (never the whole file).
    static func readStart(_ url: URL, limit: Int = 16_384) -> String? {
        guard isReadable(url), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit), !data.prefix(4096).contains(0) else { return nil }
        // Lenient decode: the cut can land inside a character.
        return String(decoding: data, as: UTF8.self)
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func read(_ url: URL) throws -> LoadedFile {
        let name = url.lastPathComponent
        // Never read devices, pipes or sockets (/dev/zero never ends), or something enormous.
        guard let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
            throw Failure.unreadable(name)
        }
        guard values.isRegularFile == true else { throw Failure.notAFile(name) }
        guard (values.fileSize ?? 0) <= sizeLimit else { throw Failure.tooLarge(name) }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable(name) }
        let modified = modificationDate(url)
        // UTF-16/32 files start with a byte-order mark; let Foundation detect those.
        let bom = data.prefix(4)
        if bom.starts(with: [0xFF, 0xFE]) || bom.starts(with: [0xFE, 0xFF]) {
            var used: String.Encoding = .utf16
            if let text = try? String(contentsOf: url, usedEncoding: &used) {
                return LoadedFile(text: text, encoding: used, modified: modified)
            }
        }
        // A NUL byte in the first 8 KB means binary (PDF, image, archive…), not text.
        if data.prefix(8192).contains(0) { throw Failure.binary(name) }
        if let text = String(data: data, encoding: .utf8) {
            return LoadedFile(text: text, encoding: .utf8, modified: modified)
        }
        // Legacy 8-bit text (Windows-1252 is a superset of Latin-1 for printable text).
        if let text = String(data: data, encoding: .windowsCP1252) {
            return LoadedFile(text: text, encoding: .windowsCP1252, modified: modified)
        }
        throw Failure.unreadable(name)
    }
}

/// Saving for the iPhone editor, which saves by itself and so must never write over something it hasn't seen.
nonisolated extension LoadedFile {
    enum SaveOutcome {
        case saved(String.Encoding)
        /// The file no longer holds the text the edits started from. Nothing was written.
        case changed(LoadedFile)
        /// The file has gone. Nothing was written.
        case missing
    }

    /// Write `text` over `url` if it still holds `base`; with no `base`, whatever is there now (or nothing).
    static func save(_ text: String, to url: URL, replacing base: String?, encoding: String.Encoding) throws -> SaveOutcome {
        // Through symlinks, as on the Mac, instead of replacing the link.
        let target = url.resolvingSymlinksInPath()
        if let base {
            guard FileManager.default.fileExists(atPath: target.path) else { return .missing }
            let current = try read(target)
            if current.text == text { return .saved(current.encoding) }
            guard current.text == base else { return .changed(current) }
        }
        do {
            try text.write(to: target, atomically: true, encoding: encoding)
            return .saved(encoding)
        } catch {
            // The edit added characters the old encoding can't hold.
            if encoding != .utf8, !text.canBeConverted(to: encoding) {
                return try save(text, to: url, replacing: nil, encoding: .utf8)
            }
            // A file picked by itself, without its folder, can't be swapped for a new one: write into it.
            // The caller keeps a draft, in case this is cut short.
            guard FileManager.default.isWritableFile(atPath: target.path), let data = text.data(using: encoding) else { throw error }
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.truncate(atOffset: UInt64(data.count))
            try handle.synchronize()
            return .saved(encoding)
        }
    }
}

/// When a file is saved on two devices before iCloud can pass the changes on, it chooses one version
/// and sets the other aside, where only an app that asks will find it.
nonisolated enum OtherVersions {
    private static let handledKey = "versionsKept"

    /// Hand each version set aside for `url` to `keep`, as its text and the device it came from, and
    /// tell iCloud it has been dealt with. One that can't be read or kept is left for next time.
    /// Returns how many were kept.
    @concurrent static func take(_ url: URL, keep: @Sendable (_ text: String, _ device: String) throws -> Void) async -> Int {
        let url = url.resolvingSymlinksInPath()
        guard let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !versions.isEmpty,
              let current = try? LoadedFile.read(url).text else { return 0 }
        var handled = UserDefaults.standard.stringArray(forKey: handledKey) ?? [], kept = 0
        for version in versions {
            let device = version.localizedNameOfSavingComputer ?? "another device"
            // In case iCloud doesn't take the answer: the same one isn't kept twice.
            let id = "\(Paths.key(url))|\(device)|\(version.modificationDate?.timeIntervalSince1970 ?? 0)"
            if !handled.contains(id) {
                guard let text = try? LoadedFile.read(version.url).text else { continue }
                if text != current {
                    guard (try? keep(text, device)) != nil else { continue }
                    kept += 1
                }
                handled = Array(([id] + handled).prefix(200))
                UserDefaults.standard.set(handled, forKey: handledKey)
            }
            version.isResolved = true
        }
        return kept
    }

    /// "Plan (from Dan’s iPad).md", in characters a file name can hold.
    static func name(_ name: String, from device: String) -> String {
        let device = device.replacingOccurrences(of: #"[/:\\]"#, with: "-", options: .regularExpression)
        let ending = (name as NSString).pathExtension
        return "\((name as NSString).deletingPathExtension) (from \(device))" + (ending.isEmpty ? "" : "." + ending)
    }
}

nonisolated enum Markdown {
    static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdx", "mdwn"]
    static func isMarkdown(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
    static func isMarkdown(path: String) -> Bool { extensions.contains((path as NSString).pathExtension.lowercased()) }
}

/// One entry in the folder tree. Folders are kept only if they contain Markdown somewhere below.
nonisolated struct FileNode: Identifiable, Hashable, Sendable {
    let url: URL
    let children: [FileNode]?
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var isFolder: Bool { children != nil }

    static let skipped: Set<String> = ["node_modules", "DerivedData", "build", "dist", ".build", "Pods", "vendor",
                                       "__pycache__", "site-packages"]
    /// A folder holding one of these is generated (Cargo's `target`, a Python virtual environment), whatever its name.
    static let generatedMarkers = ["CACHEDIR.TAG", "pyvenv.cfg"]

    /// Scans for Markdown, looking at no more than 30,000 entries; `truncated` says it stopped early.
    /// `generated` lists the folders left out because of a marker, as paths relative to `root`.
    nonisolated static func scan(_ root: URL) -> (nodes: [FileNode], truncated: Bool, generated: Set<String>) {
        var budget = 30_000
        var generated: Set<String> = []
        let nodes = scan(root, relative: "", depth: 0, budget: &budget, generated: &generated)
        return (nodes, budget <= 0, generated)
    }

    private nonisolated static func scan(_ dir: URL, relative: String, depth: Int, budget: inout Int,
                                         generated: inout Set<String>) -> [FileNode] {
        guard depth < 14, budget > 0, !Task.isCancelled,
              let items = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var folders: [FileNode] = []
        var files: [FileNode] = []
        for url in items {
            budget -= 1
            if budget <= 0 { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isDirectory == true {
                if values?.isPackage == true || skipped.contains(url.lastPathComponent) { continue }
                let path = relative.isEmpty ? url.lastPathComponent : relative + "/" + url.lastPathComponent
                if generatedMarkers.contains(where: { FileManager.default.fileExists(atPath: url.appending(path: $0).path) }) {
                    generated.insert(path)
                    continue
                }
                let kids = scan(url, relative: path, depth: depth + 1, budget: &budget, generated: &generated)
                if !kids.isEmpty { folders.append(FileNode(url: url, children: kids)) }
            } else if Markdown.isMarkdown(url) {
                files.append(FileNode(url: url, children: nil))
            }
        }
        let order: (FileNode, FileNode) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return folders.sorted(by: order) + files.sorted(by: order)
    }

    static func flatten(_ nodes: [FileNode]) -> [URL] {
        nodes.flatMap { $0.children.map(flatten) ?? [$0.url] }
    }
}

nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    let line: Int
    let text: String
    var id: Int { line }
}

nonisolated struct SearchFileResult: Identifiable, Sendable {
    let url: URL
    let hits: [SearchHit]
    var id: URL { url }
}

enum FolderSearch {
    /// More files than this is a list to narrow down, not to read, and costs seconds to draw.
    nonisolated static let most = 300
    /// Read at once. A file still in iCloud holds its place until it has been downloaded.
    private nonisolated static let atOnce = 4
    /// Its own threads: reads that wait for iCloud would otherwise hold up everything else that is
    /// done off the main thread, opening a document included.
    private nonisolated static let reads: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = atOnce
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Case-insensitive line search across files, off the main thread. `partial` is told what has been
    /// found so far, in the order of the files, every so often while it goes on.
    @concurrent
    nonisolated static func run(_ query: String, in files: [URL],
                                partial: (@MainActor @Sendable ([SearchFileResult]) -> Void)? = nil) async -> [SearchFileResult] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        // By name first: that needs no reading, and holds for a file that can't be read. (The ending
        // counts only when it is being typed: every name has an "m" and a "d" in it otherwise.)
        var found: [SearchFileResult?] = files.map {
            let name = needle.contains(".") ? $0.lastPathComponent : $0.deletingPathExtension().lastPathComponent
            return name.localizedCaseInsensitiveContains(needle) ? SearchFileResult(url: $0, hits: []) : nil
        }
        await withTaskGroup(of: (Int, [SearchHit])?.self) { group in
            var next = 0, total = 0
            func readNext() {
                guard next < files.count, total <= 2000, !Task.isCancelled else { return }
                let index = next, url = files[next]
                next += 1
                group.addTask {
                    (index, await withCheckedContinuation { done in reads.addOperation { done.resume(returning: hits(needle, in: url)) } })
                }
            }
            func tick() { group.addTask { try? await Task.sleep(for: .milliseconds(300)); return nil } }
            for _ in 0..<atOnce { readNext() }
            var reading = min(atOnce, files.count)
            if partial != nil { tick() }
            while reading > 0, let done = await group.next() {
                guard let (index, hits) = done else {
                    if let partial, !Task.isCancelled { await partial(list(found)); tick() }
                    continue
                }
                reading -= 1
                if !hits.isEmpty { found[index] = SearchFileResult(url: files[index], hits: hits); total += hits.count }
                let before = next
                readNext()
                reading += next - before
            }
            group.cancelAll()
        }
        return list(found)
    }

    /// In the order of the files. When there are too many, those that only match by name give way.
    private nonisolated static func list(_ found: [SearchFileResult?]) -> [SearchFileResult] {
        let all = found.compactMap(\.self)
        guard all.count > most else { return all }
        var withHits = min(all.count { !$0.hits.isEmpty }, most), byName = most - withHits
        return all.filter {
            if $0.hits.isEmpty { byName -= 1; return byName >= 0 }
            withHits -= 1
            return withHits >= 0
        }
    }

    private nonisolated static func hits(_ needle: String, in url: URL) -> [SearchHit] {
        // One pass over the whole file first; most files won't match at all.
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil else { return [] }
        var hits: [SearchHit] = []
        var lineNo = 0
        text.enumerateLines { line, stop in
            lineNo += 1
            if line.localizedCaseInsensitiveContains(needle) {
                hits.append(SearchHit(line: lineNo, text: String(line.trimmingCharacters(in: .whitespaces).prefix(160))))
                if hits.count >= 50 { stop = true }
            }
        }
        return hits
    }
}

#if os(macOS)
/// Watches a folder tree with FSEvents (file-level events), delivering changes on the main queue.
final class FolderWatcher {
    struct Event {
        let path: String
        let isDirectory: Bool
        /// Created, removed or renamed (which is also how an atomic save looks), not just written to.
        let structural: Bool
    }

    nonisolated(unsafe) private var stream: FSEventStreamRef?
    fileprivate let handler: ([Event]) -> Void

    init(url: URL, handler: @escaping ([Event]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(
            nil, folderWatcherCallback, &context, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags)
        else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    isolated deinit { stop() }
}

private nonisolated func folderWatcherCallback(
    _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
    _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>,
    _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let list = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String]) ?? []
    let dirFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagMustScanSubDirs
        | kFSEventStreamEventFlagRootChanged)
    let structuralFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
        | kFSEventStreamEventFlagItemRenamed)
    let events = list.enumerated().map { index, path in
        FolderWatcher.Event(path: path, isDirectory: index < count && flags[index] & dirFlags != 0,
                            structural: index >= count || flags[index] & structuralFlags != 0)
    }
    // The stream is scheduled on the main queue, so we are already on the main actor.
    nonisolated(unsafe) let pointer = info
    MainActor.assumeIsolated {
        let watcher = Unmanaged<FolderWatcher>.fromOpaque(pointer).takeUnretainedValue()
        watcher.handler(events)
    }
}
#endif

/// Watches one file with a kqueue vnode source. Editors and agents often save by writing a new file
/// and renaming it over the old one, so after a rename or delete the watch re-attaches to the path.
final class FileWatcher {
    private let url: URL
    private let handler: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var retry: Task<Void, Never>?

    init(url: URL, handler: @escaping () -> Void) {
        self.url = url.resolvingSymlinksInPath()
        self.handler = handler
        attach()
    }

    private func attach() {
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            // Gone for now (mid-rename, or deleted): look again shortly.
            retry = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled else { return }
                self.handler()
                self.attach()
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.source else { return }
                let event = source.data
                self.handler()
                if event.contains(.delete) || event.contains(.rename) {
                    source.cancel()
                    self.source = nil
                    self.attach()
                }
            }
        }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    func stop() {
        retry?.cancel()
        source?.cancel()
        source = nil
    }

    isolated deinit { stop() }
}

/// Where each file was last read (its top source line), so it reopens there. Kept in memory and
/// written to UserDefaults after a pause; the 300 most recent files are remembered.
enum ScrollMemory {
    private static let key = "scrollPositions"
    private static var lines: [String: Int] = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
    private static var order: [String] = UserDefaults.standard.stringArray(forKey: key + ".order") ?? []
    private static var flush: Task<Void, Never>?

    /// On iOS the app's own folder moves with every update, so files in it are remembered relative to it.
    private static func name(_ url: URL) -> String {
        let path = Paths.key(url)
        #if os(iOS)
        let own = Paths.tidy(NSHomeDirectory())
        if path.hasPrefix(own + "/") { return "~" + path.dropFirst(own.count) }
        #endif
        return path
    }

    static func line(for url: URL) -> Int? { lines[name(url)] }

    static func remember(_ line: Int, for url: URL) {
        let k = name(url)
        guard lines[k] != line else { return }
        lines[k] = line
        order.removeAll { $0 == k }
        order.append(k)
        while order.count > 300 { lines[order.removeFirst()] = nil }
        flush?.cancel()
        flush = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    static func save() {
        UserDefaults.standard.set(lines, forKey: key)
        UserDefaults.standard.set(order, forKey: key + ".order")
    }
}

#if os(macOS)
/// Recently opened files and folders. Cached and observable, so the Open Recent menu and the
/// Welcome screen don't hit the disk every time they draw; missing files are pruned when the app
/// becomes active.
@Observable
final class Recents {
    static let shared = Recents()
    private static let key = "recents"
    private(set) var urls: [URL] = []

    private init() {
        refresh()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { Recents.shared.refresh() } }
    }

    func refresh() {
        let list = (UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
            .map { URL(filePath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if list != urls { urls = list }
    }

    static var urls: [URL] { shared.urls }

    /// Menu title: downloaded documents say where they came from (there are many README.md files).
    static func label(for url: URL) -> String {
        RemoteDocs.place(ofLocal: url).map { "\(url.lastPathComponent) — \($0)" } ?? url.lastPathComponent
    }

    static func add(_ url: URL) {
        // The guide and Sample Folder belong to the app: Help and the Welcome screen reach them.
        guard !Workspace.isBundled(url) else { return }
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        list.removeAll { $0 == url.path }
        list.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(12)), forKey: key)
        shared.refresh()
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        shared.refresh()
    }
}
#endif
