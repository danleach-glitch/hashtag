import Observation
import SwiftUI

enum Route: Hashable {
    case folder(URL)
    case document(DocumentPlace)
}

struct DocumentPlace: Hashable {
    var url: URL
    /// A heading to start at (from a link).
    var anchor: String?
    /// A folder-search hit: the words to highlight, and the line to start from.
    var search: String?
    var line: Int?
    /// Start in the editor (a file just made).
    var editing = false
}

/// What is on screen, and the one way in for everything that opens a file, folder or address.
@Observable
final class Navigator {
    static let shared = Navigator()

    var path: [Route] = []
    var message: String?
    /// The address being downloaded, while it is.
    private(set) var fetching: String?
    /// A web address another app or a web page asked to open: the user is asked first.
    var asked: URL?
    /// The last address that couldn't be opened, to put right rather than type again.
    private(set) var failedAddress: String?
    private var fetch: Task<Void, Never>?

    private init() {}

    /// `fresh`: start again from the home screen rather than going deeper.
    func open(_ place: DocumentPlace, fresh: Bool = false) {
        let route = Route.document(place)
        if fresh { path = [route] } else { path.append(route) }
    }

    func openFolder(_ url: URL, fresh: Bool = false) {
        Library.shared.add(url, isFolder: true)
        if fresh { path = [.folder(url)] } else { path.append(.folder(url)) }
    }

    /// Something picked in a file picker, or sent here by the system.
    func open(picked url: URL, editing: Bool = false) {
        Access.start(url)
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            openFolder(url, fresh: true)
        } else {
            open(DocumentPlace(url: url, editing: editing), fresh: true)
        }
    }

    func open(_ entry: Library.Entry) {
        guard let url = Library.shared.reach(entry) else {
            message = "“\(entry.name)” has been moved or deleted, or Hashtag may no longer read it. Open it again with the Open button."
            return
        }
        if entry.isFolder { openFolder(url) } else { open(DocumentPlace(url: url)) }
    }

    /// A link another app opened. Files come from the user (Files, the share sheet); `hashtag://`
    /// links can come from any web page, so only an address is taken from one, and only after asking.
    func open(link url: URL) {
        if url.isFileURL { open(picked: url); return }
        guard url.scheme?.lowercased() == "hashtag",
              let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let address = Self.address(text), (try? RemoteDocs.check(address)) != nil else {
            message = "Hashtag can’t open that link. It opens links of the form hashtag://open?url=https://…"
            return
        }
        asked = address
    }

    /// An address as typed or pasted: https unless it says otherwise.
    static func address(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let url = URL(string: text.contains("://") ? text : "https://" + text), url.host() != nil else { return nil }
        guard url.scheme?.lowercased() == "http", var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = "https"
        return parts.url
    }

    func fetch(_ address: URL) {
        fetch?.cancel()
        fetching = address.host()
        fetch = Task {
            defer { if !Task.isCancelled { fetching = nil } }
            do {
                let fetched = try await RemoteDocs.fetch(address)
                guard !Task.isCancelled else { return }
                failedAddress = nil
                open(DocumentPlace(url: fetched.local, anchor: address.fragment(percentEncoded: false)), fresh: true)
            } catch {
                if !Task.isCancelled {
                    failedAddress = address.absoluteString
                    message = error.localizedDescription
                }
            }
        }
    }

    func cancelFetch() {
        fetch?.cancel()
        fetching = nil
    }
}
