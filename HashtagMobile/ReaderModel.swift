import Observation
import UIKit
import WebKit

struct Heading: Identifiable, Hashable {
    let id: String
    let level: Int
    let text: String
}

/// One open document: its text, its web view, and the bridge to reader.js.
@Observable
final class ReaderModel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private(set) var url: URL
    private(set) var text: String?
    private(set) var failure: String?
    private(set) var headings: [Heading] = []
    private(set) var activeHeading: String?
    /// The picture viewer is open over the page.
    private(set) var viewingPicture = false
    private(set) var findCount = 0
    private(set) var findIndex = -1
    /// Pictures in folders the app was never given.
    private(set) var blockedPictures: [URL] = []
    /// The user would rather not allow the folder: don't ask again while this is open.
    var picturesDeclined = false
    /// The Markdown is showing, to change, instead of the page.
    private(set) var editing = false
    /// Why the edits aren't in the file. Nothing more is written until the user has chosen what to do.
    private(set) var problem: Problem?
    /// The page was ended again and again as it loaded: it needs more memory than there is.
    private(set) var pageFailed = false
    var canUndo = false
    var canRedo = false
    /// The outcome of something the user asked for, shown for a moment.
    var notice: String?

    enum Problem {
        /// Another app, or another device through iCloud, changed the file as well.
        case changed(LoadedFile)
        case missing
        case failed(String)

        /// Which it is, whatever the details: they can come again and again.
        enum Kind { case changed, missing, failed }
        var kind: Kind {
            switch self {
            case .changed: .changed
            case .missing: .missing
            case .failed: .failed
            }
        }
    }

    /// The size of text chosen in iOS, beside its usual one. Applied on top of Hashtag's own setting, never stored in it.
    @ObservationIgnored var textScale = 1.0 { didSet { if textScale != oldValue { applyAppearance() } } }
    static func scaled(_ size: Double, by scale: Double) -> Double { min((size * scale).rounded(), 60) }

    @ObservationIgnored weak var editor: EditorController?
    /// The line at the top of the page, or of the editor.
    @ObservationIgnored var pageLine = 0
    /// What the file held when it was last read or written; `text` differs from it while edits are unsaved.
    @ObservationIgnored private var base = ""
    @ObservationIgnored private var encoding = String.Encoding.utf8
    @ObservationIgnored private var bookmark: Data?
    /// Reading and saving take turns, so neither acts on what the other is about to change.
    @ObservationIgnored private var turn: Task<Void, Never>?
    @ObservationIgnored private var autosave: Task<Void, Never>?
    @ObservationIgnored private var unsavedSince: Date?

    @ObservationIgnored let webView: WKWebView
    /// A link in the page was tapped.
    @ObservationIgnored var onLink: ((URL) -> Void)?

    @ObservationIgnored private let place: DocumentPlace
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var rendered = false
    @ObservationIgnored private var searchAfterRender = false
    @ObservationIgnored private var webBlock: WKContentRuleList?
    @ObservationIgnored private var webBlockInstalled = false
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var recheck: Task<Void, Never>?
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var onScreen = false
    /// iOS ended the page while nobody was looking at it: it loads again when it is next seen.
    @ObservationIgnored private var pageLost = false
    @ObservationIgnored private var pageEnds = 0
    @ObservationIgnored private var pageShown: Date?

    init(_ place: DocumentPlace) {
        self.place = place
        url = place.url
        let config = WKWebViewConfiguration()
        let handler = LocalSchemeHandler()
        config.setURLSchemeHandler(handler, forURLScheme: LocalSchemeHandler.appScheme)
        config.setURLSchemeHandler(handler, forURLScheme: LocalSchemeHandler.fileScheme)
        // The page reads no data from the web beyond what a document shows, and keeps none.
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(WeakMessageHandler(self), name: "hashtag")
        handler.onBlocked = { [weak self] in self?.blocked($0) }
        webView.navigationDelegate = self
        webView.allowsLinkPreview = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        #if DEBUG
        webView.isInspectable = true
        #endif
        // As on the Mac: the page loads only once WebKit holds the rule that keeps it off the web.
        Task { [weak self] in
            let rules = await WebBlock.rules()
            guard let self else { return }
            webBlock = rules
            applyRemoteSetting()
            loadPage()
        }
    }

    var name: String { url.lastPathComponent }
    /// The web page of a downloaded document.
    var webPage: URL? { RemoteDocs.remoteURL(forLocal: url).map(RemoteDocs.pageURL) }

    // MARK: Reading the file

    func load() async {
        guard text == nil, !loading else { return }
        loading = true
        defer { loading = false }
        failure = nil
        do {
            if RemoteDocs.isRemoteCopy(url) { try await fetchIfNeeded() }
            let file: LoadedFile
            do { file = try await Reading.file(url) } catch {
                if recover() { return }
                throw error
            }
            take(file)
            if let draft = Drafts.read(Drafts.name(for: url)) { restore(draft, over: file) }
            render(preserveScroll: false)
            if place.editing { edit() }
            Library.shared.add(url, isFolder: false)
            RemoteDocs.noteOpened(url)
            watch()
            Task { await noteBookmark() }
            await keepOtherVersions()
            await freshen()
        } catch is CancellationError {
        } catch {
            failure = Access.covers(url) ? error.localizedDescription
                : "Hashtag may not read the folder “\(name)” is in. Allow it to open this link."
        }
    }

    /// A link in a downloaded document leads to its neighbour, which may not be here yet. (A web
    /// address with no extension is kept as "<name>.md".)
    private func fetchIfNeeded() async throws {
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        if exists(url) { return }
        if url.pathExtension.isEmpty, exists(url.appendingPathExtension("md")) { url.appendPathExtension("md"); return }
        guard let remote = RemoteDocs.remoteURL(forLocal: url) else { return }
        url = try await RemoteDocs.fetch(remote).local
    }

    /// Fetch a downloaded document's pictures, and the document itself if it is over a day old.
    /// With "Load remote images" off, only for a copy downloaded just now (its server was asked for
    /// it a moment ago): reading a saved copy later must not tell the server.
    private func freshen() async {
        guard let remote = RemoteDocs.remoteURL(forLocal: url),
              AppSettings.shared.loadRemoteImages || (RemoteDocs.age(ofLocal: url) ?? .infinity) < 60 else { return }
        if (RemoteDocs.age(ofLocal: url) ?? 0) > 86_400, (try? await RemoteDocs.fetch(remote)) != nil { await reread() }
        if await RemoteDocs.fetchImages(for: url) { render(preserveScroll: true) }
    }

    func fetchLatest() async {
        guard let remote = RemoteDocs.remoteURL(forLocal: url) else { return }
        do {
            _ = try await RemoteDocs.fetch(remote)
            await reread()
            notice = "Up to date"
            if await RemoteDocs.fetchImages(for: url) { render(preserveScroll: true) }
        } catch { notice = error.localizedDescription }
    }

    /// Follow changes made elsewhere (another app, iCloud, an agent on the Mac).
    private func watch() {
        guard watcher == nil, !Documents.isBundled(url) else { return }
        watcher = FileWatcher(url: url) { [weak self] in
            self?.recheck?.cancel()
            self?.recheck = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await self?.reread()
            }
        }
    }

    func appeared() {
        onScreen = true
        reloadIfLost()
        guard text != nil else { return }
        watch()
        Task { await reread() }
    }

    func disappeared() {
        onScreen = false
        watcher?.stop()
        watcher = nil
        recheck?.cancel()
        guard !Documents.isBundled(url), webPage == nil else { return }
        Task {
            await save()
            rescue()
        }
    }

    /// Show the file as it is now, keeping the place on the page.
    func reread() async {
        await inTurn { [self] in
            guard text != nil else { return }
            guard let file = try? await Reading.file(url) else {
                if isUnsaved, Access.covers(url), !FileManager.default.fileExists(atPath: url.path) { problem = .missing }
                return
            }
            if file.text == base {
                // As it was when the edits began: nothing stands in the way of saving any more.
                encoding = file.encoding
                if isUnsaved, problem != nil { problem = nil; saveSoon() }
            } else if isUnsaved, file.text != text {
                problem = .changed(file)
            } else {
                problem = nil
                take(file)
                render(preserveScroll: true)
            }
        }
        await keepOtherVersions()
    }

    /// The file was also saved on another device, and iCloud set that version (or this iPhone's) aside.
    private func keepOtherVersions() async {
        guard text != nil, webPage == nil, Access.ownPath(url) == nil, !Documents.isBundled(url) else { return }
        let name = name
        let kept = await OtherVersions.take(url) { _ = try Drafts.rescue($0, name: OtherVersions.name(name, from: $1)) }
        guard kept > 0 else { return }
        Navigator.shared.message = "“\(name)” was saved on two devices at once, and iCloud chose one version. The other is kept in Files, under On My iPhone → Hashtag → Recovered."
    }

    private func take(_ file: LoadedFile) {
        base = file.text
        encoding = file.encoding
        if text != file.text { text = file.text }
        unsavedSince = nil
    }

    private func inTurn(_ work: @escaping () async -> Void) async {
        let before = turn
        let mine = Task {
            await before?.value
            await work()
        }
        turn = mine
        await mine.value
    }

    // MARK: Editing

    /// The guide is part of the app, and a downloaded page would be replaced by its next download.
    var canEdit: Bool { text != nil && webPage == nil && !Documents.isBundled(url) }
    private var isUnsaved: Bool { text != nil && text != base }

    func edit() {
        guard canEdit else { return }
        guard FileManager.default.isWritableFile(atPath: url.path) else {
            notice = "This file can’t be changed from here"
            return
        }
        editing = true
    }

    func finishEditing() {
        guard editing else { return }
        if let line = editor?.topLine { pageLine = line }
        editing = false
        if AppSettings.shared.rememberPosition { ScrollMemory.remember(pageLine, for: url) }
        // Perhaps it is smaller now.
        if pageFailed { retryPage() }
        render(preserveScroll: false, atLine: pageLine)
        Task { await save() }
    }

    func edited(_ new: String) {
        guard new != text else { return }
        text = new
        saveSoon()
    }

    /// A second after typing stops, and at least every ten while it goes on.
    private func saveSoon() {
        let since = unsavedSince ?? Date()
        unsavedSince = since
        if autosave != nil, Date().timeIntervalSince(since) > 10 { return }
        autosave?.cancel()
        autosave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.autosave = nil
            await self?.save()
        }
    }

    /// Write the edits to the file, unless something stands in the way. `over`: whatever the file holds now.
    func save(over: Bool = false) async {
        autosave?.cancel()
        autosave = nil
        // iOS may put the app away at any moment: ask for the time to finish.
        let time = BackgroundTime()
        defer { time.end() }
        // Waiting for a turn, or for iCloud, can take long enough for iOS to end the app.
        if let text, isUnsaved { Drafts.keep(text, base: base, Drafts.place(url, bookmark: bookmark)) }
        await inTurn { [self] in
            guard let text else { return }
            let draft = Drafts.place(url, bookmark: bookmark)
            guard isUnsaved || over else {
                // Saved, or typed back to what the file holds, while this waited.
                if canEdit { Drafts.remove(draft.key) }
                return
            }
            let blocked = switch problem { case .changed, .missing: true; case .failed, nil: false }
            guard !blocked || over else {
                // Not into the file until the user has chosen; but never lost.
                try? Drafts.write(text, base: base, draft)
                return
            }
            do {
                switch try await Writing.save(text, to: url, replacing: over ? nil : base, encoding: encoding, draft: draft) {
                case .saved(let used):
                    base = text
                    encoding = used
                    problem = nil
                    unsavedSince = nil
                    if isUnsaved { saveSoon() }
                    Task { await noteBookmark() }
                case .changed(let file): problem = .changed(file)
                case .missing: problem = .missing
                }
            } catch { problem = .failed(error.localizedDescription) }
        }
    }

    private func noteBookmark() async {
        guard canEdit, Access.ownPath(url) == nil else { return }
        if let new = await Drafts.bookmark(url) { bookmark = new }
    }

    /// The file changed elsewhere too: these edits replace that version (and only that one).
    func keepMine() {
        guard case .changed(let file) = problem else { return }
        base = file.text
        encoding = file.encoding
        problem = nil
        Task { await save() }
    }

    /// The file changed elsewhere too: leave that version, and let these edits go.
    func useOther() {
        guard case .changed(let file) = problem else { return }
        problem = nil
        take(file)
        Drafts.remove(Drafts.name(for: url))
        render(preserveScroll: true)
    }

    /// Words from last time that never reached the file.
    private func restore(_ draft: Drafts.Draft, over file: LoadedFile) {
        guard draft.text != file.text else { Drafts.remove(Drafts.name(for: url)); return }
        text = draft.text
        editing = true
        if draft.base == file.text {
            notice = "Your unsaved changes are back"
            saveSoon()
        } else {
            problem = .changed(file)
        }
    }

    /// The same, for a file that has gone.
    private func recover() -> Bool {
        guard Access.covers(url), !FileManager.default.fileExists(atPath: url.path),
              let draft = Drafts.read(Drafts.name(for: url)) else { return false }
        text = draft.text
        base = draft.base
        problem = .missing
        editing = true
        return true
    }

    /// Leaving a document whose file has gone: there is no way back to it, so keep the words as a new file.
    private func rescue() {
        guard problem != nil, isUnsaved, let text, !FileManager.default.fileExists(atPath: url.path) else { return }
        guard let kept = try? Drafts.rescue(text, name: name) else { return }
        Drafts.remove(Drafts.name(for: url))
        problem = nil
        base = text
        Library.shared.add(kept, isFolder: false)
        Navigator.shared.message = "“\(name)” was moved or deleted while you were editing it. Your version is kept in Files, under On My iPhone → Hashtag → Recovered."
    }

    private func blocked(_ picture: URL) {
        // Its folder may have been allowed another day.
        if Library.shared.unlock(picture) { Task { render(preserveScroll: true) } }
        else if !blockedPictures.contains(picture), blockedPictures.count < 200 { blockedPictures.append(picture) }
    }

    /// The folder the first of those pictures is in, by the name Files gives it.
    var blockedFolder: String? {
        blockedPictures.first.map {
            switch $0.deletingLastPathComponent().lastPathComponent {
            case "com~apple~CloudDocs": "iCloud Drive"
            case "File Provider Storage": "On My iPhone"
            case let name: name
            }
        }
    }

    /// A folder was just allowed.
    func folderAllowed() async {
        blockedPictures = []
        if text == nil { await load() } else { render(preserveScroll: true) }
    }

    // MARK: The page

    private func loadPage() {
        pageLost = false
        pageFailed = false
        pageShown = nil
        ready = false
        rendered = false
        webView.load(URLRequest(url: URL(string: "\(LocalSchemeHandler.appScheme):///web/reader.html")!))
    }

    private func run(_ body: String, _ args: [String: Any] = [:]) {
        guard ready else { return }
        webView.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
            if case .failure(let error) = result { NSLog("Hashtag JS error: \(error)") }
        }
    }

    private func applyRemoteSetting() {
        guard let webBlock else { return }
        let on = AppSettings.shared.loadRemoteImages, controller = webView.configuration.userContentController
        if !on, !webBlockInstalled { controller.add(webBlock); webBlockInstalled = true }
        if on, webBlockInstalled { controller.remove(webBlock); webBlockInstalled = false }
    }

    private func render(preserveScroll: Bool, atLine line: Int? = nil) {
        // While the editor is up the page waits: leaving the editor draws it.
        guard ready, !editing, let text else { return }
        // A page that hasn't shown the document yet has no place to keep.
        let first = !rendered
        rendered = true
        var args: [String: Any] = [
            "markdown": text,
            "baseURL": LocalSchemeHandler.url(forDirectory: url.deletingLastPathComponent()).absoluteString,
            "preserveScroll": preserveScroll && !first,
            "remoteImages": AppSettings.shared.loadRemoteImages,
            "docKey": url.path,
        ]
        if first {
            if let anchor = place.anchor { args["anchor"] = anchor }
            else if place.search == nil, AppSettings.shared.rememberPosition, let line = ScrollMemory.line(for: url) { args["restoreLine"] = line }
        }
        if let line { args["restoreLine"] = line }
        run("window.hashtag.render(args)", ["args": args])
        searchAfterRender = first && place.search != nil
    }

    func applyAppearance() {
        var values: [String: Any] = AppSettings.shared.webAppearance
        values["focus"] = false
        // Previews open on hover, which a finger doesn't do; and a phone is narrower than any width setting.
        values["previews"] = "0"
        values["width"] = "medium"
        values["fontSize"] = String(Int(Self.scaled(AppSettings.shared.fontSize, by: textScale)))
        run("window.hashtag.setAppearance({ theme, width, font, fontSize: Number(fontSize), focus, stats, progress, previews })", values)
    }

    func remoteImagesChanged() {
        applyRemoteSetting()
        render(preserveScroll: true)
        // A downloaded document opened while this was off went without its pictures.
        if AppSettings.shared.loadRemoteImages { Task { await freshen() } }
    }

    func scroll(to heading: String) { run("window.hashtag.scrollToHeading(id)", ["id": heading]) }
    func search(_ words: String, fromLine: Int? = nil) {
        run("window.hashtag.search(q, fromLine)", ["q": words, "fromLine": fromLine ?? -1])
    }
    func findNext() { run("window.hashtag.searchNext()") }
    func findPrevious() { run("window.hashtag.searchPrev()") }
    func clearSearch() { run("window.hashtag.clearSearch()") }
    func setAllFolds(_ folded: Bool) { run("window.hashtag.setAllFolds(folded)", ["folded": folded]) }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the reader page itself may talk to the app, never a frame a document embedded.
        guard message.frameInfo.isMainFrame,
              message.frameInfo.securityOrigin.protocol == LocalSchemeHandler.appScheme,
              let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            applyAppearance()
            render(preserveScroll: false)
        case "rendered":
            pageShown = Date()
            // Only now is the page its final height, so the match is where it will stay.
            if searchAfterRender, let words = place.search { search(words, fromLine: place.line) }
            searchAfterRender = false
            #if DEBUG
            if let script = ProcessInfo.processInfo.environment["HASHTAG_JS"] { run(script) }
            #endif
        case "toc":
            headings = (body["items"] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["id"] as? String, let text = item["text"] as? String else { return nil }
                return Heading(id: id, level: item["level"] as? Int ?? 1, text: text)
            }
        case "activeHeading":
            activeHeading = body["id"] as? String
        case "searchResult":
            findCount = body["count"] as? Int ?? 0
            findIndex = body["index"] as? Int ?? -1
        case "scrollLine":
            guard let line = body["line"] as? Int, !editing else { break }
            pageLine = line
            if AppSettings.shared.rememberPosition { ScrollMemory.remember(line, for: url) }
        case "log":
            NSLog("Hashtag page: \(body["message"] as? String ?? "")")
        case "copy":
            UIPasteboard.general.string = body["text"] as? String ?? ""
        case "overlay":
            viewingPicture = body["open"] as? Bool ?? false
        case "link":
            if let href = body["href"] as? String, let link = URL(string: href) { onLink?(link) }
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let link = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == true, link.scheme == LocalSchemeHandler.appScheme,
           link.path == "/web/reader.html", action.navigationType != .linkActivated { return .allow }
        // Only a link the user tapped may open anything.
        if action.navigationType == .linkActivated { onLink?(link) }
        return .cancel
    }

    /// iOS ends the page's process when memory is short: load it again, back at the same place, but
    /// only once it is looked at, and not for ever if the page itself is what takes the memory.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        viewingPicture = false
        ready = false
        guard onScreen, UIApplication.shared.applicationState != .background else { pageLost = true; return }
        if let pageShown, Date().timeIntervalSince(pageShown) > 30 { pageEnds = 0 }
        pageEnds += 1
        if pageEnds > 2 { pageFailed = true } else { loadPage() }
    }

    func reloadIfLost() { if pageLost { loadPage() } }

    func retryPage() {
        pageEnds = 0
        loadPage()
    }
}

/// Time to finish when the app is put away, given back when done or when iOS wants it back (it ends
/// an app that holds on).
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
