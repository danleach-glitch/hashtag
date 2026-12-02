import Foundation

/// GitHub's heading ids, the same rules as web/src/slug.js: lowercase, drop punctuation except - and _,
/// one dash per space, repeats numbered -1, -2…
nonisolated struct Slugger {
    private var counts: [String: Int] = [:]

    mutating func slug(_ text: String) -> String {
        var base = String(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars.filter { s in
            s == " " || s == "-" || s == "_" || s.properties.isAlphabetic || s.properties.numericType != nil
                || s.properties.generalCategory == .nonspacingMark || s.properties.generalCategory == .spacingMark
                || s.properties.generalCategory == .connectorPunctuation
        }.map(Character.init)).replacingOccurrences(of: " ", with: "-")
        if base.isEmpty { base = "section" }
        var slug = base
        var n = counts[base] ?? 0
        while n > 0 {
            slug = "\(base)-\(n)"
            if counts[slug] == nil { break }
            n += 1
        }
        counts[base] = n + 1
        if slug != base { counts[slug] = 1 }
        return slug
    }
}

/// What one Markdown file says about itself: title, tags, headings and the links it makes.
nonisolated struct IndexedFile: Sendable, Identifiable {
    struct Heading: Sendable, Hashable {
        let level: Int, text: String, slug: String, line: Int
    }
    struct Link: Sendable, Hashable {
        let target: String, line: Int, isImage: Bool
    }
    /// Size and date when the file was read, so an unchanged file isn't read again.
    struct Stamp: Sendable, Hashable {
        let modified: Date?, size: Int
        /// When the file's permissions, owner or name last changed. Only kept for a file that
        /// couldn't be read: being allowed to read it changes this and nothing else.
        var changed: Date?
    }

    let url: URL
    /// `Paths.key(url)`, worked out once when the file is indexed (it resolves symlinks, so it costs
    /// a trip to the disk each time).
    var key = ""
    let title: String
    let tags: [String]
    let headings: [Heading]
    let links: [Link]
    /// Other things a `#fragment` can point at: `<a id="x">`, `<h2 id="x">`, `name="x"`.
    var anchors: Set<String> = []
    var stamp: Stamp?
    var id: URL { url }

    func hasAnchor(_ fragment: String) -> Bool {
        let lower = fragment.lowercased()
        return headings.contains { $0.slug == lower || $0.slug == fragment } || anchors.contains(fragment) || anchors.contains(lower)
    }
}

/// A broken link or missing image found by the link checker.
nonisolated struct LinkProblem: Sendable, Identifiable, Hashable {
    let file: URL
    let line: Int
    let target: String
    let reason: String
    let isImage: Bool
    var id: String { "\(file.path)#\(line)#\(target)" }
}

/// Everything the organising features need about a folder, built off the main thread.
nonisolated struct FolderIndex: Sendable {
    typealias TagGroup = (tag: String, files: [IndexedFile])

    static let fileLimit = 4000
    static let sizeLimit = 2_000_000

    let files: [IndexedFile]
    /// Goes up whenever the contents change; views key on it instead of comparing file lists.
    let generation: Int
    /// Files in the folder beyond `fileLimit` or `sizeLimit`, which the index doesn't cover.
    let skipped: Int
    /// Files that were tried and couldn't be read (a link to nothing, no permission), with what
    /// they looked like then, so they aren't tried again on every build until that changes.
    let unreadable: [String: IndexedFile.Stamp]
    /// Tags (lowercased for grouping, first spelling kept for display) → files, most used first.
    let tags: [TagGroup]
    private let byPath: [String: Int]
    /// The same files by their path as written, which needs no disk access to look up.
    private let byPlainPath: [String: Int]

    init(files: [IndexedFile], generation: Int = 0, skipped: Int = 0, unreadable: [String: IndexedFile.Stamp] = [:]) {
        self.unreadable = unreadable
        var files = files
        for i in files.indices where files[i].key.isEmpty { files[i].key = Paths.key(files[i].url) }
        self.files = files
        self.generation = generation
        self.skipped = skipped
        var map: [String: Int] = [:], plain: [String: Int] = [:]
        for (i, f) in files.enumerated() {
            map[f.key] = i
            plain[f.url.path] = i
        }
        byPath = map
        byPlainPath = plain
        var groups: [String: (name: String, files: [IndexedFile])] = [:]
        for file in files {
            for tag in Set(file.tags.map { $0.lowercased() }) {
                let name = file.tags.first { $0.lowercased() == tag } ?? tag
                groups[tag, default: (name, [])].files.append(file)
            }
        }
        tags = groups.values
            .map { (tag: $0.name, files: $0.files.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) }
            .sorted { $0.files.count != $1.files.count ? $0.files.count > $1.files.count
                : $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
    }

    func file(_ url: URL) -> IndexedFile? { (byPlainPath[url.path] ?? byPath[Paths.key(url)]).map { files[$0] } }

    /// Only by the path as written: no disk access, for code that runs per row or per frame.
    func file(plainPath url: URL) -> IndexedFile? { byPlainPath[url.path].map { files[$0] } }

    /// Key for `file(forKey:)` when the caller already has a `Paths.key`.
    func file(forKey key: String) -> IndexedFile? { byPath[key].map { files[$0] } }

    /// Resolves a link written in `file` to a local URL and fragment, or nil for web and mail links.
    static func resolve(_ target: String, from file: URL) -> (url: URL, fragment: String?)? {
        let trimmed = target.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        // Empty, or protocol-relative (//cdn.example.com/x.png): not a local file.
        if trimmed.isEmpty || trimmed.hasPrefix("//") { return nil }
        if let scheme = trimmed.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:", options: .regularExpression) {
            let s = trimmed[scheme].lowercased()
            guard s == "file:" else { return nil }
        }
        let parts = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let pathPart = String(parts[0]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let fragment = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : nil
        if pathPart.isEmpty { return (file, fragment) }
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        let url: URL
        if decoded.hasPrefix("file://") {
            guard let u = URL(string: pathPart) else { return nil }
            url = u
        } else if decoded.hasPrefix("/") {
            url = URL(filePath: decoded)
        } else if decoded.hasPrefix("~/") {
            url = URL(filePath: Paths.expandingTilde(decoded))
        } else {
            url = file.deletingLastPathComponent().appending(path: decoded)
        }
        return (url.standardizedFileURL, fragment)
    }

    /// Local links in `file` that resolve to another indexed file (for the graph).
    func outgoing(_ file: IndexedFile) -> Set<String> {
        var result = Set<String>()
        for link in file.links where !link.isImage {
            guard let (url, _) = Self.resolve(link.target, from: file.url),
                  let target = (byPlainPath[url.path] ?? byPath[Paths.key(url)]).map({ files[$0].key }) else { continue }
            if target != file.key { result.insert(target) }
        }
        return result
    }

    /// Every link between the first `limit` files, as pairs of positions in `files` (lower first).
    /// Reads the disk for links that aren't to indexed files, so call it off the main thread.
    func edges(limit: Int) -> [[Int]] {
        var seen = Set<[Int]>()
        for (i, file) in files.prefix(limit).enumerated() {
            if Task.isCancelled { break }
            for key in outgoing(file) {
                guard let j = byPath[key], j < limit else { continue }
                seen.insert([min(i, j), max(i, j)])
            }
        }
        return seen.sorted { $0[0] != $1[0] ? $0[0] < $1[0] : $0[1] < $1[1] }
    }

    /// Dead local links, missing images, and #anchors that match no heading. Stops early if cancelled.
    func problems() -> [LinkProblem] {
        var found: [LinkProblem] = []
        let fm = FileManager.default
        var outside: [String: IndexedFile?] = [:]
        for file in files {
            if Task.isCancelled { return found }
            for link in file.links {
                guard let (url, fragment) = Self.resolve(link.target, from: file.url) else { continue }
                var isDir: ObjCBool = false
                if !fm.fileExists(atPath: url.path, isDirectory: &isDir) {
                    found.append(LinkProblem(file: file.url, line: link.line, target: link.target,
                                             reason: link.isImage ? "Image not found" : "File not found", isImage: link.isImage))
                    continue
                }
                guard let fragment, !fragment.isEmpty, !link.isImage, !isDir.boolValue,
                      Markdown.isMarkdown(url) else { continue }
                // Footnote and line anchors (#fn1, #L12) aren't headings; only check slug-like ones.
                if fragment.hasPrefix("fn") || fragment.range(of: "^L\\d+", options: .regularExpression) != nil { continue }
                // A target outside the folder is read once, and only if it is an ordinary Markdown file of sane size.
                let key = Paths.key(url)
                let target: IndexedFile?
                if let known = self.file(forKey: key) { target = known }
                else if let cached = outside[key] { target = cached }
                else {
                    target = try? Self.index(url)
                    outside[key] = target
                }
                guard let target else { continue }
                if !target.hasAnchor(fragment) {
                    let name = Paths.same(url)(file.url) ? "this file" : url.lastPathComponent
                    found.append(LinkProblem(file: file.url, line: link.line, target: link.target,
                                             reason: "No heading “#\(fragment)” in \(name)", isImage: false))
                }
            }
        }
        return found
    }

    // MARK: Building

    /// Index the Markdown files in `urls` (the first 4,000; files over 2 MB are skipped). Files whose size
    /// and date match `previous` are reused without being read; the rest are read several at a time.
    /// Returns `previous` itself when nothing changed.
    @concurrent static func build(_ urls: [URL], previous: FolderIndex? = nil) async -> FolderIndex {
        var slots: [IndexedFile?] = []
        var toRead: [(slot: Int, url: URL, stamp: IndexedFile.Stamp, seen: IndexedFile.Stamp)] = []
        slots.reserveCapacity(min(urls.count, fileLimit))
        var skipped = max(0, urls.count - fileLimit)
        var unreadable: [String: IndexedFile.Stamp] = [:]
        for url in urls.prefix(fileLimit) {
            if Task.isCancelled { break }
            // stat follows symlinks and is asked fresh each time (a URL remembers values it has read).
            var info = stat()
            let found = stat(url.path, &info) == 0
            let stamp = IndexedFile.Stamp(
                modified: found ? Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9) : nil,
                size: found ? Int(info.st_size) : -1)
            if stamp.size > sizeLimit { skipped += 1; continue }
            var seen = stamp
            if found { seen.changed = Date(timeIntervalSince1970: Double(info.st_ctimespec.tv_sec) + Double(info.st_ctimespec.tv_nsec) / 1e9) }
            if previous?.unreadable[url.path] == seen {
                unreadable[url.path] = seen
            } else if let old = previous?.file(plainPath: url), old.stamp == stamp {
                slots.append(old)
            } else {
                toRead.append((slots.count, url, stamp, seen))
                slots.append(nil)
            }
        }
        if !toRead.isEmpty {
            let lanes = min(6, toRead.count)
            // nil for a file that was tried and couldn't be read (as opposed to not reached).
            let read = await withTaskGroup(of: [(Int, IndexedFile?)].self) { group in
                for lane in 0..<lanes {
                    let jobs = stride(from: lane, to: toRead.count, by: lanes).map { toRead[$0] }
                    group.addTask {
                        var done: [(Int, IndexedFile?)] = []
                        for job in jobs {
                            if Task.isCancelled { break }
                            guard var file = try? index(job.url) else { done.append((job.slot, nil)); continue }
                            file.stamp = job.stamp
                            file.key = Paths.key(job.url)
                            done.append((job.slot, file))
                        }
                        return done
                    }
                }
                return await group.reduce(into: []) { $0 += $1 }
            }
            let jobs = Dictionary(toRead.map { ($0.slot, $0) }, uniquingKeysWith: { a, _ in a })
            for (slot, file) in read {
                slots[slot] = file
                if file == nil, let job = jobs[slot] { unreadable[job.url.path] = job.seen }
            }
        }
        let files = slots.compactMap { $0 }
        // Nothing read, nothing dropped, same files in the same order: it is the same index.
        if let previous, toRead.isEmpty, previous.skipped == skipped, previous.unreadable == unreadable,
           previous.files.count == files.count, zip(previous.files, files).allSatisfy({ $0.url == $1.url }) { return previous }
        return FolderIndex(files: files, generation: (previous?.generation ?? 0) + 1, skipped: skipped, unreadable: unreadable)
    }

    /// The text of a Markdown file small enough to index (anything else throws).
    static func readForIndex(_ url: URL) throws -> String {
        guard Markdown.isMarkdown(url),
              let size = (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= sizeLimit
        else { throw LoadedFile.Failure.tooLarge(url.lastPathComponent) }
        return try LoadedFile.read(url).text
    }

    static func index(_ url: URL) throws -> IndexedFile { parse(try readForIndex(url), url: url) }

    /// Lines longer than this are skipped: nobody writes them by hand. (The patterns below are also
    /// bounded, so a line of nothing but brackets can't take seconds.)
    static let lineLimit = 10_000

    private static let headingPattern = try! NSRegularExpression(pattern: #"^(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$"#)
    /// (Brackets inside an address hold no spaces or further brackets, as in CommonMark; allowing
    /// anything there made each "(" on a line of them cost a 500-character look ahead. An address
    /// in angle brackets, or the inside of a tag, holds no "<" for the same reason: a line of
    /// "[a](<" or "<a " otherwise cost a long look ahead at each one.)
    private static let linkPattern = try! NSRegularExpression(
        pattern: #"(!?)\[(?:[^\[\]]|\[[^\[\]]{0,200}\]){0,1000}+\]\(\s*(<[^<>]{0,2000}>|[^\s()]{1,2000}(?:\([^\s()]{0,500}\)[^\s()]{0,500}){0,4})(?:\s+(?:"[^"]{0,500}"|'[^']{0,500}'))?\s*\)"#)
    /// `[label]: target "optional title"` and nothing else on the line ("[WARNING]: Do not run" is prose).
    private static let referencePattern = try! NSRegularExpression(
        pattern: #"^[ ]{0,3}\[(?!\^)[^\]]+\]:\s*(<[^>]*>|\S+)(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*$"#)
    private static let htmlPattern = try! NSRegularExpression(
        pattern: #"<(img|a)\b[^<>]{0,500}?\s(src|href)\s*=\s*["']([^"']{1,2000})["']"#, options: [.caseInsensitive])
    private static let idPattern = try! NSRegularExpression(
        pattern: #"<[a-z][a-z0-9]{0,20}\b[^<>]{0,500}?\s(?:id|name)\s*=\s*["']([^"']{1,300})["']"#, options: [.caseInsensitive])
    private static let inlineCode = try! NSRegularExpression(pattern: #"`+[^`]*`+"#)
    private static let fenceOpen = try! NSRegularExpression(pattern: #"^(`{3,}|~{3,})(.*)$"#)
    private static let containerPrefix = try! NSRegularExpression(pattern: #"^[ ]{0,3}(?:>[ ]?|(?:[-*+]|\d{1,9}[.)])[ \t]+)"#)
    private static let listItem = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d{1,9}[.)])(?:[ \t]+|$)"#)

    static func parse(_ text: String, url: URL) -> IndexedFile {
        // Windows line endings: split on \n and drop the \r, or "---\r" never ends the front matter.
        // (Swift treats "\r\n" as one character, so it has to be replaced before splitting.)
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var lineOffset = 0
        var frontTitle: String?
        var tags: [String] = []

        // Front matter
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" || $0 == "..." }) {
            let block = Array(lines[1..<end])
            (frontTitle, tags) = parseFrontMatter(block)
            lineOffset = end + 1
            lines = Array(lines[(end + 1)...])
        }

        var headings: [IndexedFile.Heading] = []
        var links: [IndexedFile.Link] = []
        var anchors = Set<String>()
        var slugger = Slugger()
        var fence: (mark: Character, length: Int)?
        var previousBlank = true, inList = false, inIndentedCode = false
        /// The previous line when it was plain paragraph text (a `===` or `---` under it makes it a heading).
        var paragraph: (text: String, line: Int)?

        func range(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }

        for (i, raw) in lines.enumerated() {
            // A huge file being indexed when the folder is closed: stop, the result is thrown away.
            if i & 15 == 15, Task.isCancelled { break }
            let lineNumber = i + lineOffset + 1
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                // Closes only on the same character, at least as long, with nothing after it. A fence
                // inside a quote closes on a quoted line ("> ```"), so look past the quote marks.
                var closing = Substring(trimmed)
                while closing.first == ">" { closing = closing.dropFirst().drop { $0 == " " } }
                if closing.count >= open.length, closing.allSatisfy({ $0 == open.mark }) { fence = nil }
                continue
            }
            if trimmed.isEmpty {
                previousBlank = true
                paragraph = nil
                continue
            }
            if raw.utf16.count > lineLimit { previousBlank = false; paragraph = nil; continue }
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            // Most lines are prose: only run a pattern when the first character could start that construct.
            let first = trimmed.first!
            let mayBeItem = first == "-" || first == "*" || first == "+" || first.isNumber
            let isListItem = mayBeItem && listItem.firstMatch(in: raw, range: range(raw)) != nil
            if isListItem { inList = true }
            // A list ends at unindented text after a blank line, or at a heading or fence straight after it.
            else if indent < 2, previousBlank || first == "#" || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inList = false }
            // Indented code: four spaces after a blank line, outside a list (where it is a nested item).
            if indent >= 4, !inList, previousBlank || inIndentedCode {
                inIndentedCode = true
                previousBlank = false
                continue
            }
            inIndentedCode = false
            defer { previousBlank = false }

            // Look inside quotes and list items: "> ## Heading" and "- ## Heading" are headings too.
            var content = raw
            if mayBeItem || first == ">" {
                while let m = containerPrefix.firstMatch(in: content, range: range(content)) {
                    content = (content as NSString).substring(from: m.range.length)
                }
            }
            content = content.trimmingCharacters(in: .whitespaces)
            // A bare ">" or "-": an empty line inside a quote or list. It ends the paragraph above it.
            if content.isEmpty { paragraph = nil; continue }

            if content.first == "`" || content.first == "~", let m = fenceOpen.firstMatch(in: content, range: range(content)) {
                let marks = (content as NSString).substring(with: m.range(at: 1))
                // A backtick fence can't have backticks in its info string (that is inline code).
                if marks.first == "~" || !(content as NSString).substring(with: m.range(at: 2)).contains("`") {
                    fence = (marks.first!, marks.count)
                    paragraph = nil
                    continue
                }
            }

            var isHeading = false
            if content.first == "#", let m = headingPattern.firstMatch(in: content, range: range(content)) {
                let inner = m.range(at: 2).location == NSNotFound ? "" : (content as NSString).substring(with: m.range(at: 2))
                let text = stripInline(inner)
                headings.append(.init(level: m.range(at: 1).length, text: text, slug: slugger.slug(text), line: lineNumber))
                isHeading = true
            } else if let p = paragraph, content.allSatisfy({ $0 == "=" }) || (content.allSatisfy({ $0 == "-" }) && !isListItem) {
                // Underlined (setext) heading.
                let text = stripInline(p.text)
                headings.append(.init(level: content.first == "=" ? 1 : 2, text: text, slug: slugger.slug(text), line: p.line))
                isHeading = true
            }
            // Only plain paragraph text can be underlined into a heading ("- item" then "---" is a rule).
            paragraph = isHeading || isListItem || content.hasPrefix("|") || content.hasPrefix("<") ? nil : (content, lineNumber)

            // Links, ignoring anything inside `inline code`. Lines with no "]" or "<" have none.
            let hasBracket = raw.contains("]"), hasTag = raw.contains("<")
            guard hasBracket || hasTag else { continue }
            var masked = raw
            if raw.contains("`") {
                for m in inlineCode.matches(in: raw, range: range(raw)).reversed() {
                    masked = (masked as NSString).replacingCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
                }
            }
            let mns = masked as NSString
            let mfull = NSRange(location: 0, length: mns.length)
            if hasBracket, masked.contains("](") {
                for m in linkPattern.matches(in: masked, range: mfull) {
                    var target = mns.substring(with: m.range(at: 2))
                    if target.hasPrefix("<") { target = String(target.dropFirst().dropLast()) }
                    links.append(.init(target: target, line: lineNumber, isImage: m.range(at: 1).length > 0))
                }
            }
            if hasBracket, masked.contains("]:"), let m = referencePattern.firstMatch(in: masked, range: mfull) {
                var target = mns.substring(with: m.range(at: 1))
                if target.hasPrefix("<") { target = String(target.dropFirst().dropLast()) }
                links.append(.init(target: target, line: lineNumber, isImage: false))
            }
            if hasTag, masked.contains("=") {
                for m in htmlPattern.matches(in: masked, range: mfull) {
                    links.append(.init(target: mns.substring(with: m.range(at: 3)), line: lineNumber,
                                       isImage: mns.substring(with: m.range(at: 1)).lowercased() == "img"))
                }
                for m in idPattern.matches(in: masked, range: mfull) { anchors.insert(mns.substring(with: m.range(at: 1))) }
            }
        }
        let title = frontTitle ?? headings.first(where: { $0.level == 1 && !$0.text.isEmpty })?.text
            ?? url.deletingPathExtension().lastPathComponent
        return IndexedFile(url: url, title: title, tags: tags, headings: headings, links: links, anchors: anchors)
    }

    /// `title:` and `tags:`/`tag:`/`keywords:` from YAML front matter: inline lists, comma strings or dash lists.
    static func parseFrontMatter(_ block: [String]) -> (title: String?, tags: [String]) {
        var title: String?
        var tags: [String] = []
        var inTagList = false
        func clean(_ s: Substring) -> String {
            s.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'#"))
        }
        for line in block {
            if inTagList {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- ") { tags.append(clean(t.dropFirst(2))); continue }
                if t.isEmpty { continue }
                inTagList = false
            }
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "title":
                let v = clean(Substring(value))
                if !v.isEmpty { title = v }
            case "tags", "tag", "keywords":
                if value.isEmpty { inTagList = true; continue }
                let inner = value.hasPrefix("[") ? String(value.dropFirst().dropLast(value.hasSuffix("]") ? 1 : 0)) : value
                let separators: CharacterSet = inner.contains(",") ? CharacterSet(charactersIn: ",") : .whitespaces
                tags += inner.components(separatedBy: separators).map { clean(Substring($0)) }.filter { !$0.isEmpty }
            default:
                break
            }
        }
        var seen = Set<String>()
        return (title, tags.filter { seen.insert($0.lowercased()).inserted })
    }

    /// Heading text as the renderer's slug sees it: no images, emphasis markers, code ticks, link syntax
    /// or tags; entities decoded; the typographer's dashes and symbols applied.
    private static func stripInline(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]*)\]\[[^\]]*\]"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*`]|~~"#, with: "", options: .regularExpression)
        // Underscores only as emphasis (at word edges); snake_case keeps them, as GitHub does.
        t = t.replacingOccurrences(of: #"(?<![\p{L}\p{N}])_+|_+(?![\p{L}\p{N}])"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\((?:c|r|tm)\)"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "---", with: "—").replacingOccurrences(of: "--", with: "–")
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", "\u{a0}")] {
            t = t.replacingOccurrences(of: entity, with: char)
        }
        t = t.replacingOccurrences(of: #"\\([\\`*_{}\[\]()#+\-.!|<>~])"#, with: "$1", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }
}
