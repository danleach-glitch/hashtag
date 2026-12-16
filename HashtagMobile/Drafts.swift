import CryptoKit
import Foundation

/// The words typed, kept in the app's own storage from before each save until it has worked. If the
/// app is ended halfway, or the file can't be written, they are offered again when it is next opened.
nonisolated enum Drafts {
    struct Draft: Codable {
        var text: String
        /// What the file held when the edits started.
        var base: String
    }

    private static let folder = URL.applicationSupportDirectory.appending(path: "Drafts")

    /// `key` comes from `name(for:)`: worked out on the main thread, where the app's own folder is known.
    static func write(_ draft: Draft, _ key: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: folder.appending(path: key), options: .atomic)
    }

    static func read(_ key: String) -> Draft? {
        (try? Data(contentsOf: folder.appending(path: key))).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
    }

    static func remove(_ key: String) { try? FileManager.default.removeItem(at: folder.appending(path: key)) }

    /// The app's own folder moves with every update, so files in it are named relative to it.
    @MainActor static func name(for url: URL) -> String {
        let path = Access.ownPath(url).map { "~/" + $0 } ?? Paths.key(url)
        return SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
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
                                 draft key: String) async throws -> LoadedFile.SaveOutcome {
        try Drafts.write(.init(text: text, base: base ?? ""), key)
        var failure: NSError?
        var result: Result<LoadedFile.SaveOutcome, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &failure) { place in
            result = Result { try LoadedFile.save(text, to: place, replacing: base, encoding: encoding) }
        }
        if let failure { throw failure }
        guard let outcome = try result?.get() else { throw CocoaError(.fileWriteUnknown) }
        if case .saved = outcome { Drafts.remove(key) }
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
