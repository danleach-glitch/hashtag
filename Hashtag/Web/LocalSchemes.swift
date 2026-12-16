import Foundation
import UniformTypeIdentifiers
import WebKit

// The parts of the reader's web view the Mac and iPhone apps share.

/// WKUserContentController retains its handlers; this breaks the cycle.
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Serves the bundled renderer (hashtag-app:///web/…) and local files next to the document (hashtag-file:///…).
final class LocalSchemeHandler: NSObject, WKURLSchemeHandler {
    /// A picture couldn't be read because Hashtag may not read its folder (the sandbox).
    var onBlocked: ((URL) -> Void)?

    nonisolated static let appScheme = "hashtag-app"
    nonisolated static let fileScheme = "hashtag-file"

    static func url(forDirectory dir: URL) -> URL {
        var c = URLComponents()
        c.scheme = fileScheme
        c.host = ""
        c.path = dir.path.hasSuffix("/") ? dir.path : dir.path + "/"
        return c.url!
    }

    /// By file name: a picture, sound or video; a PDF (which can be used as a picture) or a
    /// video's captions. A file with no extension is a picture if it begins like one.
    nonisolated static func isMedia(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty { return beginsLikeAPicture(url) }
        if ext == "pdf" || ext == "vtt" { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return [UTType.image, .audio, .movie].contains { type.conforms(to: $0) }
    }

    /// Under /net or /Network, where merely looking makes macOS try to mount another machine.
    /// Judged from the path alone, before anything touches the disk.
    nonisolated static func isAutomounted(_ path: String) -> Bool {
        // (Worked out by hand: Foundation's own tidying of a path may look at the disk.)
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        if parts.first == "private" { parts.removeFirst() }
        return parts.first == "net" || parts.first == "Network"
    }

    /// PNG, JPEG, GIF or WebP, by the first bytes of the file.
    nonisolated private static func beginsLikeAPicture(_ url: URL) -> Bool {
        // Only an ordinary file: opening a pipe or a device would wait for whatever feeds it.
        var info = stat()
        guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var head = [UInt8](repeating: 0, count: 12)
        let count = Darwin.read(descriptor, &head, 12)
        head = Array(head.prefix(max(0, count)))
        return head.starts(with: [0x89, 0x50, 0x4E, 0x47]) || head.starts(with: [0xFF, 0xD8, 0xFF]) || head.starts(with: Array("GIF8".utf8))
            || (head.count == 12 && head.starts(with: Array("RIFF".utf8)) && head[8...].elementsEqual(Array("WEBP".utf8)))
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path(percentEncoded: false)
        let fileURL: URL?
        switch url.scheme {
        case Self.appScheme:
            // Bundle assets only: the resolved path must stay inside Resources/web.
            guard let web = Bundle.main.resourceURL?.appending(path: "web").standardizedFileURL else { fileURL = nil; break }
            let candidate = Bundle.main.resourceURL?.appending(path: String(path.drop(while: { $0 == "/" }))).standardizedFileURL
            fileURL = candidate.flatMap { $0.path.hasPrefix(web.path + "/") ? $0 : nil }
        case Self.fileScheme:
            // Local files are only for the reader page, and only pictures, sound and video: that
            // is all a document shows from disk. (Any folder, though: documents point at pictures
            // above their own folder and by full path.)
            let candidate = URL(filePath: path)
            fileURL = task.request.mainDocumentURL?.scheme == Self.appScheme && !Self.isAutomounted(path) && Self.isMedia(candidate) ? candidate : nil
        default:
            fileURL = nil
        }
        guard let fileURL else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let isBundle = url.scheme == Self.appScheme
        if isBundle, let data = Self.bundleCache.object(forKey: fileURL.path as NSString) {
            respond(task, url: url, file: fileURL, data: data as Data, cacheable: true)
            return
        }
        // Read off the main thread (a big image, or a file on a slow disk, mustn't stall the UI).
        let id = ObjectIdentifier(task)
        active.insert(id)
        Task {
            let data = await Self.read(fileURL)
            guard self.active.remove(id) != nil else { return }   // stopped meanwhile
            guard let data else {
                if !isBundle, !Access.covers(fileURL), Self.mayExist(fileURL) { self.onBlocked?(fileURL) }
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            if isBundle { Self.bundleCache.setObject(data as NSData, forKey: fileURL.path as NSString) }
            self.respond(task, url: url, file: fileURL, data: data, cacheable: isBundle)
        }
    }

    /// App assets never change while the app runs; keep them in memory for every window.
    private static let bundleCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 24 << 20
        return cache
    }()
    private var active: Set<ObjectIdentifier> = []

    @concurrent private static func read(_ url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// iOS says a file isn't there when the app may not read its folder, so there the app is told
    /// of every picture outside what it was given.
    private static func mayExist(_ url: URL) -> Bool {
        #if os(macOS)
        FileManager.default.fileExists(atPath: url.path)
        #else
        true
        #endif
    }

    private func respond(_ task: any WKURLSchemeTask, url: URL, file: URL, data: Data, cacheable: Bool) {
        var mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        if mime.hasPrefix("text/") || mime.hasSuffix("javascript") { mime += "; charset=utf-8" }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": mime,
            "Content-Length": String(data.count),
            // Local files can change under us (live reload of images); bundle assets can't.
            "Cache-Control": cacheable ? "max-age=31536000, immutable" : "no-cache",
        ])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        active.remove(ObjectIdentifier(task))
    }
}

/// The rule that keeps a page off the web (see `Renderer.applyRemoteSetting`).
enum WebBlock {
    /// Every kind of load a page makes, except opening a page itself, to any web address.
    /// (WebKit's patterns have no "or", so one rule per kind of address.)
    static let source: String = {
        let kinds = #"["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "ping", "fetch", "websocket", "other"]"#
        let rules = ["^https?:", "^wss?:", "^ftp:"].map {
            #"{"trigger": {"url-filter": "\#($0)", "resource-type": \#(kinds)}, "action": {"type": "block"}}"#
        }
        return "[" + rules.joined(separator: ",") + "]"
    }()

    @MainActor private static var compiled: WKContentRuleList?

    /// The rule, compiled. WebKit saves it on disk as it compiles; if that fails (a full disk),
    /// the copy saved by an earlier run is used, and a later window tries again rather than
    /// going without.
    @MainActor static func rules() async -> WKContentRuleList? {
        if let compiled { return compiled }
        let store = WKContentRuleListStore.default()!
        do {
            compiled = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source)
        } catch {
            NSLog("Hashtag: couldn't compile the offline rule: \(error)")
            compiled = try? await store.contentRuleList(forIdentifier: identifier)
        }
        return compiled
    }

    static let identifier = "hashtag-offline"
}
