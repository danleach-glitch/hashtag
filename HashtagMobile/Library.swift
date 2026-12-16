import Foundation
import Observation

/// What the app may read: its own folders, and files and folders the user picked or sent here.
/// Access started here is kept until the app quits.
@MainActor enum Access {
    /// `Paths.key` of everything the user has handed over that has been used since launch.
    private(set) static var roots: [String] = []
    private static let own = [NSHomeDirectory(), Bundle.main.bundlePath]
        .map { Paths.tidy(URL(filePath: $0).resolvingSymlinksInPath().path) }

    static func covers(_ url: URL) -> Bool { isInside(Paths.key(url), roots: roots + own) }

    /// Whether `url` is inside a folder the user gave (not just a file given by itself).
    static func isInside(_ key: String, roots: [String]) -> Bool {
        roots.contains { key == $0 || key.hasPrefix($0 + "/") }
    }

    /// Take up access to something the system handed over (a picker, the share sheet, a bookmark).
    static func start(_ url: URL) {
        let key = Paths.key(url)
        guard !roots.contains(key), !isInside(key, roots: own), url.startAccessingSecurityScopedResource() else { return }
        roots.append(key)
    }

    /// `url` relative to the app's own folder, which moves with every update; nil if outside it.
    static func ownPath(_ url: URL) -> String? {
        let key = Paths.key(url)
        return key.hasPrefix(own[0] + "/") ? String(key.dropFirst(own[0].count + 1)) : nil
    }
}

/// The files and folders on the home screen.
@Observable
final class Library {
    static let shared = Library()

    struct Entry: Codable, Identifiable, Hashable {
        /// How the entry is told apart from others: its path when it was added.
        var id: String
        var name: String
        var place: String
        var isFolder: Bool
        /// For something outside the app: permission to reach it again.
        var bookmark: Data?
        /// For something inside the app (a download, a copy sent by another app).
        var ownPath: String?
        /// For a download: where to fetch it again if iOS has cleared the cache.
        var remote: String?
    }

    private static let key = "library"
    private(set) var entries: [Entry] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self.key) }
    }
    var folders: [Entry] { entries.filter(\.isFolder) }
    var files: [Entry] { entries.filter { !$0.isFolder } }

    private init() {
        entries = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Put `url` at the top. Nothing is added for the app's own guide and sample notes, or for
    /// something iOS gives no lasting permission to.
    func add(_ url: URL, isFolder: Bool) {
        guard !Documents.isBundled(url) else { return }
        let own = Access.ownPath(url)
        let bookmark = own == nil ? try? url.bookmarkData() : nil
        guard own != nil || bookmark != nil else { return }
        let entry = Entry(id: own ?? Paths.key(url), name: url.lastPathComponent,
                          place: RemoteDocs.place(ofLocal: url) ?? (own == nil ? url.deletingLastPathComponent().lastPathComponent : "Hashtag"),
                          isFolder: isFolder, bookmark: bookmark, ownPath: own,
                          remote: RemoteDocs.remoteURL(forLocal: url)?.absoluteString)
        guard entries.first != entry else { return }
        let rest = entries.filter { $0.id != entry.id }
        entries = [entry] + rest.filter(\.isFolder).prefix(isFolder ? 19 : 20) + rest.filter { !$0.isFolder }.prefix(isFolder ? 30 : 29)
    }

    func remove(_ entry: Entry) { entries.removeAll { $0.id == entry.id } }

    /// Where the entry is now, with access to it; nil if it has gone.
    func reach(_ entry: Entry) -> URL? {
        if let own = entry.ownPath { return URL(filePath: NSHomeDirectory()).appending(path: own) }
        guard let bookmark = entry.bookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale), !Paths.isDeleted(url) else { return nil }
        // Its folder too, if that was picked: for the pictures and files beside it.
        let key = Paths.key(url)
        for folder in folders where folder.id != entry.id && key.hasPrefix(folder.id + "/") { reachFolder(folder) }
        Access.start(url)
        if stale, let fresh = try? url.bookmarkData(), let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index].bookmark = fresh
        }
        return url
    }

    /// Take up access to a folder on the home screen that holds `url`, if there is one; whether that did it.
    func unlock(_ url: URL) -> Bool {
        let key = Paths.key(url)
        for folder in folders where key.hasPrefix(folder.id + "/") { reachFolder(folder) }
        return Access.covers(url)
    }

    private func reachFolder(_ entry: Entry) {
        var stale = false
        if let bookmark = entry.bookmark, let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale), !Paths.isDeleted(url) { Access.start(url) }
    }
}

/// The documents that come with the app.
nonisolated enum Documents {
    static let guide = Bundle.main.url(forResource: "Hashtag on iPhone", withExtension: "md")!
    private static let docs = Bundle.main.resourceURL!.appending(path: "web/docs")
    #if DEBUG
    /// The Mac app's sample notes, to look at screens with (their text describes the Mac app).
    static let sample = docs.appending(path: "Sample Folder")
    #endif
    static let acknowledgements = docs.appending(path: "Acknowledgements.md")
    static let licences = docs.appending(path: "Third-Party Licences.md")

    static func isBundled(_ url: URL) -> Bool { Paths.key(url).hasPrefix(Paths.key(Bundle.main.bundleURL) + "/") }
}

nonisolated enum Reading {
    /// Read a document off the main thread. Coordinated, so a file still in iCloud is downloaded first.
    @concurrent static func file(_ url: URL) async throws -> LoadedFile {
        var failure: NSError?
        var result: Result<LoadedFile, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { place in
            result = Result { try LoadedFile.read(place) }
        }
        if let failure { throw failure }
        return try result?.get() ?? { throw LoadedFile.Failure.unreadable(url.lastPathComponent) }()
    }

    @concurrent static func folder(_ url: URL) async -> (nodes: [FileNode], truncated: Bool) {
        var result: (nodes: [FileNode], truncated: Bool) = ([], false)
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { _ in
            let scan = FileNode.scan(url)
            result = (scan.nodes, scan.truncated)
        }
        return result
    }
}
