import CryptoKit
import Foundation

/// The words typed, kept in the app's own storage from before each save until it has worked. If the
/// app is ended halfway, or the file can't be written, they are offered again when it is next opened.
nonisolated enum Drafts {
    struct Draft: Codable {
        var text: String
        /// What the file held when the edits started.
        var base: String
        /// Where the file was, to find it again if it has moved: a path in the app's own folder, or
        /// a bookmark. (Drafts from before this was kept have neither.)
        var name: String?
        var own: String?
        var bookmark: Data?
    }

    /// Which file a draft belongs to. Made on the main thread, where the app's own folder is known.
    struct Place: Sendable {
        let key: String
        let url: URL
        let own: String?
        /// Made when the file was last read or written. (Making one may wait for the file, as reading it
        /// may, and a draft must not.)
        let bookmark: Data?
    }

    @MainActor static func place(_ url: URL, bookmark: Data?) -> Place {
        Place(key: name(for: url), url: url, own: Access.ownPath(url), bookmark: bookmark)
    }

    @concurrent static func bookmark(_ url: URL) async -> Data? { try? url.bookmarkData() }

    /// Drafts are written, read and removed in the order asked, so an older one never replaces a newer.
    private static let order = DispatchQueue(label: "com.danleach.hashtag.drafts", qos: .userInitiated)

    private static let folder = URL.applicationSupportDirectory.appending(path: "Drafts")

    private static func draft(_ text: String, _ base: String, _ place: Place) -> Draft {
        Draft(text: text, base: base, name: place.url.lastPathComponent, own: place.own, bookmark: place.own == nil ? place.bookmark : nil)
    }

    static func write(_ text: String, base: String, _ place: Place) throws {
        try order.sync { try store(draft(text, base, place), place.key) }
    }

    /// The same, without waiting for it.
    static func keep(_ text: String, base: String, _ place: Place) {
        order.async { try? store(draft(text, base, place), place.key) }
    }

    private static func store(_ draft: Draft, _ key: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: folder.appending(path: key), options: .atomic)
    }

    static func read(_ key: String) -> Draft? { order.sync { stored(key) } }

    private static func stored(_ key: String) -> Draft? {
        (try? Data(contentsOf: folder.appending(path: key))).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
    }

    /// `holding`: only if these are its words, and not something typed since.
    static func remove(_ key: String, holding text: String? = nil) {
        order.async {
            if let text, stored(key)?.text != text { return }
            try? FileManager.default.removeItem(at: folder.appending(path: key))
        }
    }

    /// The app's own folder moves with every update, so files in it are named relative to it.
    @MainActor static func name(for url: URL) -> String {
        let path = Access.ownPath(url).map { "~/" + $0 } ?? Paths.key(url)
        return SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    // MARK: At launch

    private enum Found: Sendable { case inPlace, at(URL), gone }

    /// Words from last time whose file was moved or deleted before they reached it. Opening the file
    /// again would never lead to them, so they follow it to its new place, or become a file of their own.
    @MainActor static func reclaim() async {
        let launch = Date()
        var kept: [String] = []
        for (key, draft, found) in await find(before: launch) {
            // Written since, by a document opened meanwhile: that one is looking after it.
            guard let changed = modified(key), changed < launch else { continue }
            switch found {
            case .inPlace: continue
            case .at(let url):
                let new = name(for: url)
                guard new != key, read(new) == nil, (try? order.sync { try store(draft, new) }) != nil else { continue }
            case .gone:
                if draft.text != draft.base {
                    let name = draft.name ?? "Unsaved edits.md"
                    guard let url = try? rescue(draft.text, name: name) else { continue }
                    Library.shared.add(url, isFolder: false)
                    kept.append(name)
                }
            }
            remove(key)
        }
        guard let first = kept.first else { return }
        Navigator.shared.message = (kept.count == 1 ? "“\(first)” was moved or deleted before your last edits were saved. They are"
            : "\(kept.count) files were moved or deleted before your last edits to them were saved. The edits are")
            + " kept in Files, under On My iPhone → Hashtag → Recovered."
    }

    private static func modified(_ key: String) -> Date? { LoadedFile.modificationDate(folder.appending(path: key)) }

    @concurrent private static func find(before launch: Date) async -> [(String, Draft, Found)] {
        let keys = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return keys.compactMap { key in
            guard let changed = modified(key), changed < launch, let draft = read(key) else { return nil }
            if let own = draft.own {
                return (key, draft, FileManager.default.fileExists(atPath: NSHomeDirectory() + "/" + own) ? .inPlace : .gone)
            }
            var stale = false
            guard let bookmark = draft.bookmark,
                  let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, bookmarkDataIsStale: &stale) else { return (key, draft, .gone) }
            let started = url.startAccessingSecurityScopedResource()
            defer { if started { url.stopAccessingSecurityScopedResource() } }
            return (key, draft, FileManager.default.fileExists(atPath: url.path) && !Paths.isDeleted(url) ? .at(url) : .gone)
        }
    }

    /// The file these words belong to has gone: keep them as a file of their own, under Hashtag in Files.
    static func rescue(_ text: String, name: String) throws -> URL {
        let folder = URL.documentsDirectory.appending(path: "Recovered")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        for n in 1... {
            let url = folder.appending(path: (n == 1 ? stem : "\(stem) \(n)") + (ending.isEmpty ? "" : "." + ending))
            if FileManager.default.fileExists(atPath: url.path) { continue }
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            return url
        }
        fatalError("unreachable")
    }
}

nonisolated enum Writing {
    /// Save off the main thread, coordinated with iCloud and other apps. A draft is kept until it has worked.
    @concurrent static func save(_ text: String, to url: URL, replacing base: String?, encoding: String.Encoding,
                                 draft place: Drafts.Place) async throws -> LoadedFile.SaveOutcome {
        try Drafts.write(text, base: base ?? "", place)
        var failure: NSError?
        var result: Result<LoadedFile.SaveOutcome, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &failure) { target in
            result = Result { try LoadedFile.save(text, to: target, replacing: base, encoding: encoding) }
        }
        if let failure { throw failure }
        guard let outcome = try result?.get() else { throw CocoaError(.fileWriteUnknown) }
        if case .saved = outcome { Drafts.remove(place.key, holding: text) }
        return outcome
    }

    /// An empty file in the app's temporary folder, for the user to choose a place for. One left
    /// from a time they didn't is cleared first.
    static func blank(_ name: String) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "New File")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data().write(to: url)
        return url
    }

    /// A new file in `folder`; fails if one of that name is there.
    @concurrent static func create(_ name: String, in folder: URL) async throws -> URL {
        let url = folder.appending(path: name)
        var failure: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &failure) { place in
            result = Result { try Data().write(to: place, options: .withoutOverwriting) }
        }
        if let failure { throw failure }
        guard result != nil else { throw CocoaError(.fileWriteUnknown) }
        try result?.get()
        return url
    }
}
