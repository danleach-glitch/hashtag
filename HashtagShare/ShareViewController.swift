import AppKit
import UniformTypeIdentifiers

/// Share → Hashtag, from Safari, Notion, Mail, Finder…: hands the link, file or text to the app
/// and finishes at once (no sheet to fill in).
final class ShareViewController: NSViewController {
    /// Shared text goes over this pasteboard: it can be far longer than a URL should carry.
    static let pasteboard = NSPasteboard.Name("com.danleach.hashtag.share")

    override var nibName: NSNib.Name? { nil }

    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1)) }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { await handOver() }
    }

    private func handOver() async {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        let title = items.first?.attributedContentText?.string
        var link: URL?
        // The app takes the pasteboard only for a link that names this token, which a web page
        // sending the same kind of link can't know.
        let token = UUID().uuidString
        let handOff = Self.schemeURL(["pasteboard": "1", "token": token])

        var refused: String?
        let file = await firstURL(in: providers, type: .fileURL).flatMap { $0.isFileURL ? $0 : nil }
        if let url = file, !Self.mayBeText(url) {
            // Refused here, before the app asks for access to its folder only to turn it away.
            refused = "Hashtag can open Markdown, text files and folders. “\(url.lastPathComponent)” isn’t one of those."
        } else if let url = file {
            let board = NSPasteboard(name: Self.pasteboard)
            board.clearContents()
            link = board.setString(url.path, forType: .init("com.danleach.hashtag.path"))
                ? handOff : Self.schemeURL(["path": url.path])
        } else if let url = await firstURL(in: providers, type: .url), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" {
            let board = NSPasteboard(name: Self.pasteboard)
            board.clearContents()
            link = board.setString(url.absoluteString, forType: .init("com.danleach.hashtag.url"))
                ? handOff : Self.schemeURL(["url": url.absoluteString])
        } else if let text = await firstText(in: providers) ?? title, !text.isEmpty {
            let board = NSPasteboard(name: Self.pasteboard)
            board.clearContents()
            if board.setString(text, forType: .string) {
                if let title { board.setString(title, forType: .init("com.danleach.hashtag.title")) }
                link = handOff
            } else {
                // The sandbox refused the pasteboard: short text can still travel in the link itself.
                link = Self.schemeURL(["text": String(text.prefix(6000)), "title": title ?? ""])
            }
        }
        // The app only accepts a hand-off made in the last few seconds.
        let board = NSPasteboard(name: Self.pasteboard)
        if link?.query()?.contains("pasteboard") == true {
            board.setString(String(Date().timeIntervalSince1970), forType: .init("com.danleach.hashtag.time"))
            board.setString(token, forType: .init("com.danleach.hashtag.token"))
        }
        // Say so when the hand-off fails, instead of finishing as if it had worked, and don't leave
        // what was shared lying on the pasteboard.
        guard let link, NSWorkspace.shared.open(link) else {
            board.clearContents()
            let message = refused ?? (link == nil ? "Hashtag can open links, Markdown and text. There was none of those to share."
                                                  : "Hashtag couldn’t be opened. Open it once from Applications, then share again.")
            let alert = NSAlert()
            alert.messageText = "Nothing was sent to Hashtag"
            alert.informativeText = message
            alert.runModal()
            extensionContext?.cancelRequest(withError: NSError(domain: "com.danleach.hashtag.share", code: 1,
                                                               userInfo: [NSLocalizedDescriptionKey: message]))
            return
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// A folder, a text file of any kind, or a file whose kind macOS doesn't know (the app looks
    /// inside to decide). Pictures, PDFs, archives, apps and other known non-text kinds are not.
    static func mayBeText(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
        if values?.isDirectory ?? url.hasDirectoryPath { return !(type?.conforms(to: .package) ?? false) }
        guard let type else { return true }
        return type.conforms(to: .text) || type == .data || type.isDynamic
    }

    private static func schemeURL(_ query: [String: String]) -> URL? {
        var c = URLComponents()
        c.scheme = "hashtag"
        c.host = "open"
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url
    }

    private func firstURL(in providers: [NSItemProvider], type: UTType) async -> URL? {
        for p in providers where p.hasItemConformingToTypeIdentifier(type.identifier) {
            let item = try? await p.loadItem(forTypeIdentifier: type.identifier)
            if let url = item as? URL { return url }
            if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) { return url }
            if let s = item as? String, let url = URL(string: s) { return url }
        }
        return nil
    }

    private func firstText(in providers: [NSItemProvider]) async -> String? {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let item = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier)
            if let s = item as? String { return s }
            if let data = item as? Data { return String(decoding: data, as: UTF8.self) }
            if let a = item as? NSAttributedString { return a.string }
        }
        return nil
    }
}
