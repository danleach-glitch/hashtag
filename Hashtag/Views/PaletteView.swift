import SwiftUI

/// Fuzzy matching for the palette: every query character in order, scoring runs and word starts.
nonisolated enum Fuzzy {
    /// A query made ready once, to score many texts against.
    struct Query: Sendable {
        let characters: [Character]
        /// The same as bytes when every character is ASCII, for the quick path.
        let ascii: [UInt8]?

        init(_ query: String) {
            characters = Array(query.lowercased().filter { !$0.isWhitespace })
            let bytes = characters.compactMap(\.asciiValue)
            ascii = bytes.count == characters.count ? bytes : nil
        }
    }

    /// nil when `query` isn't a subsequence of `text`; higher is better.
    static func score(_ query: String, _ text: String) -> Int? { score(Query(query), text) }

    static func score(_ query: Query, _ text: String) -> Int? {
        guard !query.characters.isEmpty else { return 0 }
        // Most titles and nearly all queries are plain ASCII: those are scored on the bytes, with
        // nothing allocated per text. Anything else goes to `scoreGeneral`.
        if let q = query.ascii {
            var text = text
            let quick: ASCIIScore = text.withUTF8 { scoreASCII(q, $0) }
            switch quick {
            case .score(let value): return value
            case .noMatch: return nil
            case .notASCII: break
            }
        }
        return scoreGeneral(query.characters, text)
    }

    /// The reference: works on characters, for any text.
    static func scoreGeneral(_ q: [Character], _ text: String) -> Int? {
        guard !q.isEmpty else { return 0 }
        let t = Array(text.lowercased())
        var original = Array(text)
        // Lowercasing can change the number of characters in rare scripts: then the two don't
        // line up, and the capital-letter bonus is given up rather than read out of step.
        if original.count != t.count { original = t }
        var score = 0, qi = 0, run = 0, firstMatch = -1
        for (i, c) in t.enumerated() where qi < q.count {
            guard c == q[qi] else { run = 0; continue }
            if firstMatch < 0 { firstMatch = i }
            let wordStart = i == 0 || !original[i - 1].isLetter && !original[i - 1].isNumber
                || (original[i].isUppercase && original[i - 1].isLowercase)
            score += 1 + (wordStart ? 8 : 0) + run * 5
            run += 1
            qi += 1
        }
        guard qi == q.count else { return nil }
        // Prefer matches near the start and shorter texts.
        return score * 4 - firstMatch - t.count / 4 + (t.starts(with: q) ? 20 : 0)
    }

    private enum ASCIIScore { case score(Int), noMatch, notASCII }

    /// The same sums as `scoreGeneral`, on bytes. (A test holds the two to the same answers.)
    private static func scoreASCII(_ q: [UInt8], _ text: UnsafeBufferPointer<UInt8>) -> ASCIIScore {
        func isUpper(_ b: UInt8) -> Bool { b >= 65 && b <= 90 }
        func isLower(_ b: UInt8) -> Bool { b >= 97 && b <= 122 }
        func isDigit(_ b: UInt8) -> Bool { b >= 48 && b <= 57 }
        var score = 0, qi = 0, run = 0, firstMatch = -1
        var startsWith = text.count >= q.count
        for i in 0..<text.count {
            let b = text[i]
            // Not ASCII, or a carriage return ("\r\n" is one character but two bytes).
            if b >= 128 || b == 13 { return .notASCII }
            let c = isUpper(b) ? b + 32 : b
            if i < q.count, c != q[i] { startsWith = false }
            guard qi < q.count else { continue }
            guard c == q[qi] else { run = 0; continue }
            if firstMatch < 0 { firstMatch = i }
            let before = i > 0 ? text[i - 1] : 0
            let wordStart = i == 0 || !isUpper(before) && !isLower(before) && !isDigit(before) || (isUpper(b) && isLower(before))
            score += 1 + (wordStart ? 8 : 0) + run * 5
            run += 1
            qi += 1
        }
        guard qi == q.count else { return .noMatch }
        return .score(score * 4 - firstMatch - text.count / 4 + (startsWith ? 20 : 0))
    }
}

nonisolated struct PaletteItem: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable { case file, heading(level: Int, slug: String, line: Int?) }
    let kind: Kind
    let url: URL
    let title: String
    let detail: String
    var id: String {
        switch kind {
        case .file: "f:" + url.path
        case let .heading(_, slug, line): "h:\(url.path)#\(slug)@\(line ?? -1)"
        }
    }
}

/// Everything ⌘K can jump to, gathered once when the palette opens; each keystroke only scores it.
nonisolated struct PaletteCandidates: Sendable {
    struct Entry: Sendable {
        let item: PaletteItem
        /// A second text to match (the file name, when the row shows a title).
        let alternate: String?
        let bonus: Int
    }
    var entries: [Entry] = []
    /// Shown before anything is typed: this file's headings, then recent files.
    var initial: [PaletteItem] = []

    /// Best 50 for `query`. Runs off the main thread; gives up early if the query has moved on.
    @concurrent func ranked(_ query: String) async -> [PaletteItem]? {
        var scored: [(Int, PaletteItem)] = []
        let query = Fuzzy.Query(query)
        for (n, entry) in entries.enumerated() {
            if n % 512 == 0, Task.isCancelled { return nil }
            let byTitle = Fuzzy.score(query, entry.item.title)
            let byOther = entry.alternate.flatMap { Fuzzy.score(query, $0) }.map { $0 - 2 }
            if let best = [byTitle, byOther].compactMap({ $0 }).max() { scored.append((best + entry.bonus, entry.item)) }
        }
        var seen = Set<String>()
        return scored.sorted { $0.0 > $1.0 }.map(\.1).filter { seen.insert($0.id).inserted }.prefix(50).map { $0 }
    }
}

/// ⌘K: type a few letters of any file or heading and press Return.
struct PaletteView: View {
    let workspace: Workspace
    @State private var query = ""
    @State private var selection = 0
    @State private var candidates = PaletteCandidates()
    @State private var items: [PaletteItem] = []
    /// Goes up each time the candidates are rebuilt, so the list is ranked again for the same query.
    @State private var gathered = 0
    @State private var gatherTask: Task<Void, Never>?
    /// The candidates have been built at least once: until then an empty list means "not yet", not "nothing".
    @State private var ready = false
    /// The query the list on screen was ranked for.
    @State private var rankedFor: String?
    @FocusState private var focused: Bool
    #if DEBUG
    /// `HASHTAG_PALETTE=<query>` snapshots the palette with this typed in.
    static var debugQuery: String?
    #endif

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Go to file or heading", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { choose(selection) }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                    .accessibilityHint("Type to filter, arrow keys to choose, Return to open")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            if !items.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                Button { choose(index) } label: {
                                    row(item, selected: index == selection).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(label(for: item))
                                .accessibilityAddTraits(index == selection ? .isSelected : [])
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 320)
                    .onChange(of: selection) { _, i in
                        if items.indices.contains(i) { proxy.scrollTo(items[i].id) }
                    }
                }
            } else if rankedFor == query.trimmingCharacters(in: .whitespaces) {
                Divider()
                Text("Nothing matches “\(query)”")
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if workspace.indexing {
                Divider()
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Still reading the folder: headings in other files will appear shortly.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: PalettePanel.width)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .padding(PalettePanel.margin)
        .onAppear {
            focused = true
            gather()
            #if DEBUG
            if let q = Self.debugQuery { query = q; Self.debugQuery = nil }
            #endif
        }
        .onChange(of: workspace.index?.generation) { gather() }
        .task(id: "\(gathered)\u{0}\(query)") {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { rankedFor = nil; show(candidates.initial); return }
            guard ready, let ranked = await candidates.ranked(q), !Task.isCancelled else { return }
            let changed = show(ranked) || (ranked.isEmpty && rankedFor != q)
            rankedFor = q
            // VoiceOver stays in the text field, so say what the list now holds: only when it has
            // changed, and only once typing pauses (the next keystroke cancels this).
            guard changed else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            AccessibilityNotification.Announcement(
                ranked.isEmpty ? "Nothing matches" : "\(ranked.count) \(ranked.count == 1 ? "result" : "results"). \(label(for: ranked[0]))").post()
        }
        .onDisappear { gatherTask?.cancel() }
    }

    /// Returns true if the rows changed (not merely a title on the same rows).
    @discardableResult private func show(_ new: [PaletteItem]) -> Bool {
        if new == items { return false }
        // The same rows again (the folder was re-read while the palette was open): keep the
        // selection, but take the new titles.
        let sameRows = new.map(\.id) == items.map(\.id)
        items = new
        if !sameRows { selection = 0 }
        return !sameRows
    }

    private func label(for item: PaletteItem) -> String {
        switch item.kind {
        case .file: "File \(item.title), in \(item.detail)"
        case .heading: "Heading \(item.title), in \(item.detail)"
        }
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            switch item.kind {
            case .file:
                Image(systemName: "text.document").foregroundStyle(Color.accentColor).frame(width: 18)
            case let .heading(level, _, _):
                Image(systemName: "number")
                    .font(.system(size: level <= 2 ? 13 : 11, weight: level <= 2 ? .semibold : .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)
            }
            Text(item.title).lineLimit(1)
            Spacer(minLength: 12)
            Text(item.detail)
                .font(.callout)
                .foregroundStyle(selected ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.35)) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 8))
    }

    private func move(_ by: Int) {
        guard !items.isEmpty else { return }
        selection = (selection + by + items.count) % items.count
        AccessibilityNotification.Announcement(label(for: items[selection])).post()
    }

    private func close() { workspace.paletteVisible = false }

    private func choose(_ index: Int) {
        guard items.indices.contains(index) else { return }
        let item = items[index]
        close()
        switch item.kind {
        case .file:
            if workspace.root == nil || workspace.contains(item.url) { workspace.open(item.url) }
            else { AppController.shared.open(item.url) }
        case let .heading(_, slug, line):
            if workspace.mode == .edit, let line { workspace.jump(to: item.url, line: line) }
            else { workspace.jump(to: item.url, heading: slug) }
        }
    }

    // MARK: Candidates

    /// Built once per opening (and again if the index changes while it's open), never per keystroke,
    /// and off the main thread: a large folder has tens of thousands of headings.
    private func gather() {
        let recentFiles = Recents.shared.urls.filter { Markdown.isMarkdown($0) }
        let root = workspace.root
        let source = PaletteCandidates.Source(
            root: root, files: root != nil ? workspace.allFiles : recentFiles, index: workspace.index,
            current: workspace.fileURL, currentKey: workspace.fileKey, dirty: workspace.isDirty, text: workspace.text,
            recent: root != nil ? workspace.recentInFolder : recentFiles)
        // One build at a time: a newer one replaces an older one, which then can't land after it.
        gatherTask?.cancel()
        gatherTask = Task {
            let built = await PaletteCandidates.build(source)
            guard !Task.isCancelled else { return }
            candidates = built
            ready = true
            gathered += 1
        }
    }
}

extension PaletteCandidates {
    /// What the window knew when the palette asked.
    struct Source: Sendable {
        let root: URL?, files: [URL], index: FolderIndex?
        /// `text` is the open document as it stands in the window, unsaved edits included.
        let current: URL?, currentKey: String?, dirty: Bool, text: String
        let recent: [URL]
    }

    @concurrent static func build(_ s: Source) async -> PaletteCandidates {
        func folder(_ url: URL) -> String {
            let dir = url.deletingLastPathComponent()
            guard let root = s.root else { return dir.path.replacingOccurrences(of: Paths.home, with: "~") }
            if Paths.key(dir) == Paths.key(root) { return root.lastPathComponent }
            return Paths.relative(dir, to: root) ?? dir.path.replacingOccurrences(of: Paths.home, with: "~")
        }
        func fileItem(_ url: URL) -> PaletteItem {
            PaletteItem(kind: .file, url: url, title: s.index?.file(plainPath: url)?.title ?? url.deletingPathExtension().lastPathComponent,
                        detail: folder(url))
        }
        var built = PaletteCandidates()
        built.entries.reserveCapacity(s.files.count * 4)
        for url in s.files {
            built.entries.append(.init(item: fileItem(url), alternate: url.lastPathComponent, bonus: 6))
        }
        // This file's headings get a lift. With unsaved edits (or no index) they are read from the
        // text in the window, so each has its line and can be jumped to in Edit mode too.
        var current: [PaletteItem] = []
        if let url = s.current {
            let name = url.deletingPathExtension().lastPathComponent
            let saved = s.dirty ? nil : s.index?.file(url)
            current = (saved ?? FolderIndex.parse(s.text, url: url)).headings.map {
                PaletteItem(kind: .heading(level: $0.level, slug: $0.slug, line: $0.line), url: url, title: $0.text, detail: name)
            }
            let title = fileItem(url).title
            for item in current where item.title != title { built.entries.append(.init(item: item, alternate: nil, bonus: 4)) }
        }
        if let index = s.index {
            for file in index.files where file.key != s.currentKey {
                if Task.isCancelled { break }
                for h in file.headings where !h.text.isEmpty && (h.level > 1 || h.text != file.title) {
                    built.entries.append(.init(item: PaletteItem(kind: .heading(level: h.level, slug: h.slug, line: h.line),
                                                                 url: file.url, title: h.text, detail: file.title),
                                               alternate: nil, bonus: 0))
                }
            }
        }
        let recent = s.recent.filter { Paths.key($0) != s.currentKey }.prefix(8).map(fileItem)
        built.initial = Array(current.prefix(12)) + recent
        return built
    }
}

/// The palette floats in its own borderless panel above the window, so the web view can't cover it.
/// It closes when it loses focus (click elsewhere, switch apps) or on Esc / Return.
final class PalettePanel: NSPanel {
    static let width: CGFloat = 520
    static let margin: CGFloat = 30   // room for the shadow
    private weak var workspace: Workspace?
    /// Top centre to hold still while the list grows and shrinks.
    private var anchor: NSPoint?

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width + Self.margin * 2, height: 120),
                   styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        // The panel is exactly the card's size (plus shadow room), so nothing invisible covers the window.
        let host = NSHostingController(rootView: PaletteView(workspace: workspace).environment(AppSettings.shared))
        host.sizingOptions = .preferredContentSize
        contentViewController = host
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
    }

    /// Clicking elsewhere or switching apps closes the palette.
    override func resignKey() {
        super.resignKey()
        workspace?.paletteVisible = false
    }

    override var canBecomeKey: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        focusFirstTextField()
        // The first time, SwiftUI hasn't built the field yet: try again once it has.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isKeyWindow else { return }
            self.focusFirstTextField()
        }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var r = frameRect
        if let anchor {
            r.origin = NSPoint(x: anchor.x - r.width / 2, y: anchor.y - r.height)
        }
        super.setFrame(r, display: flag)
    }

    override func cancelOperation(_ sender: Any?) { workspace?.paletteVisible = false }

    func show(over parent: NSWindow) {
        let f = parent.frame
        anchor = NSPoint(x: f.midX, y: f.maxY - 52 - 18 + Self.margin)   // just under the toolbar
        setFrame(frame, display: false)
        parent.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
    }

    func hide() {
        // Hand focus back to the document only if the palette had it; if the user clicked another
        // window or app, that keeps the focus.
        let wasKey = isKeyWindow
        let owner = parent ?? workspace?.window
        parent?.removeChildWindow(self)
        orderOut(nil)
        if wasKey { owner?.makeKey() }
    }
}

extension NSWindow {
    /// SwiftUI's `focused = true` in `onAppear` runs before a new panel or sheet is key, so it
    /// doesn't take and typing only beeps. Call this once the window is key to put the caret in its
    /// first text field.
    func focusFirstTextField() {
        guard let field = contentView.flatMap(Self.firstTextField(in:)),
              firstResponder !== field, firstResponder !== field.currentEditor() else { return }
        makeFirstResponder(field)
    }

    private static func firstTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for sub in view.subviews { if let found = firstTextField(in: sub) { return found } }
        return nil
    }
}
