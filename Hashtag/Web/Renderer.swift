import AppKit
import UniformTypeIdentifiers
import WebKit

/// Owns the preview's WKWebView and the bridge to reader.js.
final class Renderer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let webView: ReaderWebView
    weak var workspace: Workspace?

    private var ready = false
    private let schemeHandler: LocalSchemeHandler
    private var pending: [() -> Void] = []
    private var afterRender: [() -> Void] = []
    /// Latest-wins rendering: while one render is running in the page, only the newest request waits.
    private var renderInFlight = false
    private var queuedRender: [String: Any]?

    override init() {
        let config = WKWebViewConfiguration()
        let handler = LocalSchemeHandler()
        self.schemeHandler = handler
        config.setURLSchemeHandler(handler, forURLScheme: LocalSchemeHandler.appScheme)
        config.setURLSchemeHandler(handler, forURLScheme: LocalSchemeHandler.fileScheme)
        config.preferences.isTextInteractionEnabled = true
        webView = ReaderWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(WeakMessageHandler(self), name: "hashtag")
        handler.onBlocked = { [weak self] url in self?.workspace?.pictureBlocked(url) }
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = true
        #if DEBUG
        webView.isInspectable = true
        #endif
        webView.onDropFiles = { urls in AppController.shared.open(urls) }
        webView.onEscape = { [weak self] in self?.workspace?.handleEscape() ?? false }
        // The page is loaded only once WebKit holds the rule that keeps it off the web, so not
        // even the first render can reach a server while "Load remote images" is off.
        Task { [weak self] in
            let rules = await WebBlock.rules()
            guard let self else { return }
            self.webBlock = rules
            self.applyRemoteSetting()
            self.load()
        }
    }

    // MARK: Keeping the page off the web

    /// Compiled once per run; nil only if WebKit refused to compile it.
    private var webBlock: WKContentRuleList?
    private var webBlockInstalled = false

    /// With "Load remote images" off, WebKit itself refuses every request the page would make
    /// to the web: pictures, styles, fonts, media and anything else. The page's own cleaning
    /// tries to remove such things first; this holds even where the cleaning misses something.
    /// (Opening a web link isn't a load from the page: it still goes to the browser.)
    func applyRemoteSetting(_ on: Bool = AppSettings.shared.loadRemoteImages) {
        guard let webBlock else { return }
        let controller = webView.configuration.userContentController
        if !on, !webBlockInstalled { controller.add(webBlock); webBlockInstalled = true }
        if on, webBlockInstalled { controller.remove(webBlock); webBlockInstalled = false }
    }

    private func load() {
        ready = false
        renderInFlight = false
        webView.load(URLRequest(url: URL(string: "\(LocalSchemeHandler.appScheme):///web/reader.html")!))
    }

    // MARK: Calls into the page

    private func call(_ body: String, _ args: [String: Any] = [:]) {
        let run = { [weak self] in
            guard let self else { return }
            self.webView.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
                if case .failure(let error) = result { NSLog("Hashtag JS error: \(error)") }
            }
        }
        if ready { run() } else { pending.append(run) }
    }

    func render(markdown: String, directory: URL, preserveScroll: Bool, anchor: String?,
                restoreLine: Int? = nil, docKey: String = "") {
        // A replaced request still counts: if either wanted the top or an anchor, keep that.
        let previous = queuedRender
        var args: [String: Any] = [
            "markdown": markdown,
            "baseURL": LocalSchemeHandler.url(forDirectory: directory).absoluteString,
            "preserveScroll": preserveScroll && (previous?["preserveScroll"] as? Bool ?? true),
            "remoteImages": AppSettings.shared.loadRemoteImages,
        ]
        if let anchor = anchor ?? previous?["anchor"] as? String { args["anchor"] = anchor }
        // A remembered place belongs to one document: don't carry it into a render of another.
        let sameDocument = previous?["docKey"] as? String == docKey
        if let line = restoreLine ?? (sameDocument ? previous?["restoreLine"] as? Int : nil) { args["restoreLine"] = line }
        args["docKey"] = docKey
        queuedRender = args
        sendRender()
    }

    private func sendRender() {
        guard ready, !renderInFlight, let args = queuedRender else { return }
        queuedRender = nil
        applyRemoteSetting(args["remoteImages"] as? Bool ?? false)
        renderInFlight = true
        webView.callAsyncJavaScript("window.hashtag.render(args)", arguments: ["args": args], in: nil, in: .page) { [weak self] result in
            if case .failure(let error) = result { NSLog("Hashtag JS error: \(error)") }
            self?.renderInFlight = false
            self?.sendRender()
        }
    }

    func afterNextRender(_ action: @escaping () -> Void) { afterRender.append(action) }

    func setAppearance(_ values: [String: String], focus: Bool) {
        var args: [String: Any] = values
        args["focus"] = focus
        call("window.hashtag.setAppearance({ theme, width, font, fontSize: Number(fontSize), focus, stats, progress, previews })", args)
    }

    func scrollToHeading(_ id: String) { call("window.hashtag.scrollToHeading(id)", ["id": id]) }
    func scrollToLine(_ line: Int) { call("window.hashtag.scrollToLine(line)", ["line": line]) }
    func search(_ query: String, fromLine: Int? = nil) {
        call("window.hashtag.search(q, fromLine)", ["q": query, "fromLine": fromLine ?? -1])
    }
    func searchNext() { call("window.hashtag.searchNext()") }
    func closeOverlay() { call("window.hashtag.closeOverlay()") }
    func setAllFolds(_ folded: Bool) { call("window.hashtag.setAllFolds(folded)", ["folded": folded]) }
    func showPeek(id: Int, title: String, markdown: String, directory: URL, missing: Bool) {
        call("window.hashtag.showPeek({ id, title, markdown, baseURL, missing })", [
            "id": id, "title": title, "markdown": markdown, "missing": missing,
            "baseURL": LocalSchemeHandler.url(forDirectory: directory).absoluteString,
        ])
    }
    func searchPrevious() { call("window.hashtag.searchPrev()") }
    func clearSearch() { call("window.hashtag.clearSearch()") }

    // MARK: Export

    /// The selection (or the whole document) as simple HTML and as plain text, for Copy As.
    /// With `markdown`, that source is rendered for the copy instead (a selection in the editor).
    func copyPayload(markdown: String? = nil) async -> (html: String, text: String, selected: Bool)? {
        guard ready, let result = try? await webView.callAsyncJavaScript(
            "return window.hashtag.copyPayload(source)", arguments: ["source": markdown ?? NSNull()], contentWorld: .page) as? [String: Any],
            let html = result["html"] as? String, let text = result["text"] as? String else { return nil }
        return (html, text, result["selected"] as? Bool ?? false)
    }

    /// The Markdown source of what is selected in the page, or nil when nothing is.
    func selectionMarkdown() async -> String? {
        guard ready else { return nil }
        return try? await webView.callAsyncJavaScript(
            "return window.hashtag.selectionMarkdown()", arguments: [:], contentWorld: .page) as? String
    }

    func exportHTML(title: String) async -> String? {
        // Made up for this export: the page marks its own pictures with it (see embedPictures).
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        guard ready, let html = try? await webView.callAsyncJavaScript(
            "return window.hashtag.exportHTML(title, token)", arguments: ["title": title, "token": token], contentWorld: .page) as? String else { return nil }
        return await Self.embedPictures(html, token: token)
    }

    /// How much of a document's pictures an exported file takes in; past this, they are left as
    /// the document wrote them.
    nonisolated static let exportPictureBudget = 40_000_000

    /// The page marks each picture on this Mac `hashtag-embed:<token>:<address>:<as written>`
    /// (both parts percent-encoded). Each is put into the file as a `data:` address, so the
    /// exported page is one file that shows them wherever it is opened. Every use counts against
    /// the budget. One that can't be read here (missing, not an ordinary file, or in a folder
    /// Hashtag may not read), or that would take the file past the budget, gets back the address
    /// the document wrote, not where it is on this Mac. Only marks with this export's `token` are
    /// touched, so text in the document that looks like one is left as it is.
    @concurrent nonisolated static func embedPictures(_ html: String, token: String, budget: Int = exportPictureBudget) async -> String {
        guard !token.isEmpty, token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let mark = try? Regex("src=\"hashtag-embed:\(token):([^\":]*):([^\":]*)\"") else { return html }
        var total = 0
        var pictures: [String: (data: String, size: Int)] = [:]
        var unreadable: Set<String> = []
        return html.replacing(mark) { match in
            let address = match.output[1].substring.flatMap { String($0).removingPercentEncoding } ?? ""
            let written = match.output[2].substring.flatMap { String($0).removingPercentEncoding } ?? ""
            if pictures[address] == nil, !unreadable.contains(address) {
                if let found = picture(at: address, limit: budget) { pictures[address] = found } else { unreadable.insert(address) }
            }
            if let found = pictures[address], total + found.size <= budget {
                total += found.size
                return "src=\"\(found.data)\""
            }
            let escaped = written.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            return "src=\"\(escaped)\""
        }
    }

    /// A picture as a `data:` address, if `address` (hashtag-file:) names an ordinary file of a
    /// picture type no bigger than `limit`. A pipe or a device (a link to /dev/zero, say) is
    /// never read: reading it would not finish.
    nonisolated private static func picture(at address: String, limit: Int) -> (data: String, size: Int)? {
        guard let url = URL(string: address), url.scheme == LocalSchemeHandler.fileScheme else { return nil }
        let path = url.path(percentEncoded: false)
        let file = URL(filePath: path)
        guard let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType, mime.hasPrefix("image/"),
              !LocalSchemeHandler.isAutomounted(path) else { return nil }
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= off_t(limit),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count <= limit else { return nil }
        return ("data:\(mime);base64,\(data.base64EncodedString())", data.count)
    }

    func printOperation(savingTo url: URL? = nil) -> NSPrintOperation {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.topMargin = 42
        info.bottomMargin = 42
        info.leftMargin = 48
        info.rightMargin = 48
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        if let url {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        }
        let op = webView.printOperation(with: info)
        op.view?.frame = webView.bounds
        op.showsPrintPanel = url == nil
        op.showsProgressPanel = url == nil
        return op
    }

    // MARK: Messages from the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the reader page itself may talk to the app, never a frame a document embedded.
        guard message.frameInfo.isMainFrame,
              message.frameInfo.securityOrigin.protocol == LocalSchemeHandler.appScheme,
              let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            if let workspace {
                setAppearance(AppSettings.shared.webAppearance, focus: workspace.focusMode)
            }
            let queued = pending
            pending.removeAll()
            queued.forEach { $0() }
            sendRender()
        case "rendered":
            let actions = afterRender
            afterRender.removeAll()
            actions.forEach { $0() }
        case "toc":
            let items = (body["items"] as? [[String: Any]] ?? []).compactMap { item -> TOCItem? in
                guard let id = item["id"] as? String, let text = item["text"] as? String else { return nil }
                return TOCItem(id: id, level: (item["level"] as? Int) ?? 1, text: text)
            }
            if workspace?.toc != items { workspace?.toc = items }
        case "activeHeading":
            // (Told after every render; only a change is worth redrawing the sidebar for.)
            let id = body["id"] as? String
            if workspace?.activeHeading != id { workspace?.activeHeading = id }
        case "searchResult":
            workspace?.findCount = body["count"] as? Int ?? 0
            workspace?.findIndex = body["index"] as? Int ?? -1
        case "scrollLine":
            if let line = body["line"] as? Int { workspace?.previewScrolled(toLine: line) }
        case "log":
            NSLog("Hashtag page: \(body["message"] as? String ?? "")")
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(body["text"] as? String ?? "", forType: .string)
        case "peek":
            if let href = body["href"] as? String, let url = URL(string: href), url.scheme == LocalSchemeHandler.fileScheme,
               let id = body["id"] as? Int {
                workspace?.peek(URL(filePath: url.path(percentEncoded: false)), fragment: url.fragment(percentEncoded: false), id: id)
            }
        case "overlay":
            workspace?.overlayOpen = body["open"] as? Bool ?? false
        case "link":
            if let href = body["href"] as? String, let url = URL(string: href) { openLink(url) }
        default:
            break
        }
    }

    private func openLink(_ url: URL) {
        switch url.scheme?.lowercased() {
        case LocalSchemeHandler.fileScheme:
            workspace?.followLink(URL(filePath: url.path(percentEncoded: false)), anchor: url.fragment(percentEncoded: false))
        case "http", "https", "mailto", "tel":
            NSWorkspace.shared.open(url)
        default:
            break
        }
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == true, url.scheme == LocalSchemeHandler.appScheme,
           url.path == "/web/reader.html", action.navigationType != .linkActivated {
            return .allow
        }
        // Only a link the user actually clicked may open anything; refreshes, forms, redirects
        // and frames a document tries to start are dropped.
        if action.navigationType == .linkActivated { openLink(url) }
        return .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        load()
        workspace?.render(preserveScroll: false)
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Lets files dropped on the preview open in the app instead of navigating the web view.
final class ReaderWebView: WKWebView {
    var onDropFiles: (([URL]) -> Void)?
    /// Esc: WebKit swallows it, so SwiftUI's onExitCommand never hears it while the page has focus.
    var onEscape: (() -> Bool)?

    override func cancelOperation(_ sender: Any?) {
        if onEscape?() != true { super.cancelOperation(sender) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, onEscape?() == true { return }
        super.keyDown(with: event)
    }

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDropFiles?(urls)
        return true
    }
}

/// Serves the bundled renderer (hashtag-app:///web/…) and local files next to the document (hashtag-file:///…).
final class LocalSchemeHandler: NSObject, WKURLSchemeHandler {
    /// A picture couldn't be read because Hashtag may not read its folder (the sandbox).
    var onBlocked: ((URL) -> Void)?

    static let appScheme = "hashtag-app"
    static let fileScheme = "hashtag-file"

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
                if !isBundle, !Access.covers(fileURL), FileManager.default.fileExists(atPath: fileURL.path) { self.onBlocked?(fileURL) }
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
