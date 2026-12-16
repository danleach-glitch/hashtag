import Foundation
import Testing
@testable import Hashtag

/// Text with the selection marked by [ and ] (or | for a cursor), to read edits at a glance.
private func edit(_ marked: String, _ make: (NSString, NSRange) -> MarkdownEdit) -> String {
    var text = marked
    let range: NSRange
    if let cursor = (marked as NSString).range(of: "|") as NSRange?, cursor.location != NSNotFound {
        text = (marked as NSString).replacingCharacters(in: cursor, with: "")
        range = NSRange(location: cursor.location, length: 0)
    } else {
        let from = (marked as NSString).range(of: "«").location, to = (marked as NSString).range(of: "»").location
        text = marked.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
        range = NSRange(location: from, length: to - from - 1)
    }
    let edit = make(text as NSString, range)
    let out = NSMutableString(string: (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement))
    if edit.selection.length == 0 {
        out.insert("|", at: edit.selection.location)
    } else {
        out.insert("»", at: NSMaxRange(edit.selection))
        out.insert("«", at: edit.selection.location)
    }
    return out as String
}

@Suite struct EditorButtons {
    @Test(arguments: [("a «word» b", "a **«word»** b"), ("a **«word»** b", "a «word» b"), ("a «word »b", "a **«word»** b"),
                      ("a | b", "a **|** b"), ("a **|** b", "a | b"), ("é🙂 «x»", "é🙂 **«x»**"), ("|", "**|**"), ("*«x»*", "***«x»***")])
    func bold(_ before: String, _ after: String) { #expect(edit(before) { MarkdownEdit.wrap("**", in: $0, selection: $1) } == after) }

    @Test(arguments: [("«x»", "*«x»*"), ("*«x»*", "«x»"), ("**«x»**", "***«x»***"), ("***«x»***", "**«x»**")])
    func italic(_ before: String, _ after: String) { #expect(edit(before) { MarkdownEdit.wrap("*", in: $0, selection: $1) } == after) }

    @Test(arguments: [("a\nTi|tle\nb", "a\n# Ti|tle\nb"), ("# Ti|tle", "## Ti|tle"), ("### Ti|tle", "Ti|tle"), ("#t|ag", "# #t|ag"),
                      ("|", "# |"), ("#| T", "## |T"), ("a\n|", "a\n# |"), ("«one\ntwo»", "# «one\ntwo»")])
    func heading(_ before: String, _ after: String) { #expect(edit(before) { MarkdownEdit.heading(in: $0, selection: $1) } == after) }

    @Test(arguments: [("a|b", "- a|b"), ("- a|b", "a|b"), ("|", "- |"), ("- [ ] a|", "- a|"), ("  a|\nb", "  - a|\nb"),
                      ("«a\n\nb»\nc", "«- a\n\n- b»\nc"), ("«- a\n- b»", "«a\nb»"), ("«- a\nb»", "«- a\n- b»"), ("a\n|", "a\n- |")])
    func list(_ before: String, _ after: String) { #expect(edit(before) { MarkdownEdit.list("- ", in: $0, selection: $1) } == after) }

    @Test(arguments: [("a|", "- [ ] a|"), ("- a|", "- [ ] a|"), ("- [x] a|", "a|")])
    func task(_ before: String, _ after: String) { #expect(edit(before) { MarkdownEdit.list("- [ ] ", in: $0, selection: $1) } == after) }

    @Test(arguments: [("a |", "a [|]()"), ("«here»", "[here](|)"), ("«https://a.b»", "[|](https://a.b)")])
    func link(_ before: String, _ after: String) { #expect(edit(before) { MarkdownEdit.link(in: $0, selection: $1) } == after) }

    @Test func fileNames() {
        #expect(MarkdownEdit.fileName(" Notes ") == "Notes.md")
        #expect(MarkdownEdit.fileName("v1.2 plan") == "v1.2 plan.md")
        #expect(MarkdownEdit.fileName("a.markdown") == "a.markdown")
        for bad in ["", "  ", "../x", "a/b", ".hidden", "a:b", "a\nb"] { #expect(MarkdownEdit.fileName(bad) == nil) }
    }
}

/// The iPhone editor saves by itself, so it must never write over something it hasn't seen.
@Suite struct AutomaticSaving {
    private let folder: URL
    private let file: URL
    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "hashtag-saving-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "a.md")
        try "one".write(to: file, atomically: true, encoding: .utf8)
    }
    private func clean() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }
    private var onDisk: String? { try? String(contentsOf: file, encoding: .utf8) }

    @Test func savesOverWhatWasRead() throws {
        defer { clean() }
        guard case .saved(.utf8) = try LoadedFile.save("two", to: file, replacing: "one", encoding: .utf8) else { Issue.record("not saved"); return }
        #expect(onDisk == "two")
    }

    @Test func leavesAChangedFileAlone() throws {
        defer { clean() }
        try "theirs".write(to: file, atomically: true, encoding: .utf8)
        guard case .changed(let current) = try LoadedFile.save("mine", to: file, replacing: "one", encoding: .utf8) else { Issue.record("wrote over it"); return }
        #expect(current.text == "theirs")
        #expect(onDisk == "theirs")
    }

    @Test func doesNotBringBackADeletedFile() throws {
        defer { clean() }
        try FileManager.default.removeItem(at: file)
        guard case .missing = try LoadedFile.save("mine", to: file, replacing: "one", encoding: .utf8) else { Issue.record("wrote it"); return }
        #expect(onDisk == nil)
        _ = try LoadedFile.save("mine", to: file, replacing: nil, encoding: .utf8)
        #expect(onDisk == "mine")
    }

    /// iOS gives a file picked by itself this way: it can be written, its folder can't.
    @Test(arguments: ["a much longer text than before", "s", ""]) func writesIntoAFileWhoseFolderIsClosed(_ text: String) throws {
        defer { clean() }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        _ = try LoadedFile.save(text, to: file, replacing: "one", encoding: .utf8)
        #expect(onDisk == text)
    }

    @Test func throwsWhenTheFileIsReadOnly() throws {
        defer { clean() }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(throws: (any Error).self) { try LoadedFile.save("two", to: file, replacing: "one", encoding: .utf8) }
        #expect(onDisk == "one")
    }

    @Test func keepsTheEncodingUntilItCannot() throws {
        defer { clean() }
        try Data([0x63, 0x61, 0x66, 0xE9]).write(to: file)
        let read = try LoadedFile.read(file)
        _ = try LoadedFile.save("café!", to: file, replacing: read.text, encoding: read.encoding)
        #expect(try Data(contentsOf: file) == Data([0x63, 0x61, 0x66, 0xE9, 0x21]))
        guard case .saved(.utf8) = try LoadedFile.save("café ✓", to: file, replacing: "café!", encoding: read.encoding) else { Issue.record("not UTF-8"); return }
        #expect(onDisk == "café ✓")
    }

    @Test func utf16StaysReadable() throws {
        defer { clean() }
        try "Grüße".write(to: file, atomically: true, encoding: .utf16)
        let read = try LoadedFile.read(file)
        _ = try LoadedFile.save("Grüße!", to: file, replacing: read.text, encoding: read.encoding)
        #expect(try LoadedFile.read(file).text == "Grüße!")
    }

    @Test func writesThroughALink() throws {
        defer { clean() }
        let link = folder.appending(path: "link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        _ = try LoadedFile.save("two", to: link, replacing: "one", encoding: .utf8)
        #expect(onDisk == "two")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil)
    }
}

@Suite struct FolderSearching {
    private let folder: URL
    init() throws {
        folder = URL.temporaryDirectory.appending(path: "hashtag-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func make(_ name: String, _ text: String) throws -> URL {
        let url = folder.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func keepsTheOrderOfTheFiles() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // The first is the slowest to read.
        var files = [try make("0.md", String(repeating: "filler\n", count: 200_000) + "needle")]
        for n in 1..<40 { files.append(try make("\(n).md", n % 3 == 0 ? "a\nNeedle \(n)" : "nothing")) }
        let results = await FolderSearch.run("needle", in: files)
        #expect(results.map { $0.url.lastPathComponent } == (0..<40).filter { $0 % 3 == 0 }.map { "\($0).md" })
        #expect(results.first?.hits.first?.line == 200_001)
        #expect(results.dropFirst().allSatisfy { $0.hits.map(\.line) == [2] })
    }

    /// Not downloaded, or not text: the name is still worth finding.
    @Test func listsAFileByNameWhenItCannotBeRead() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = [try make("plan.md", "nothing"), folder.appending(path: "Plan B.md"), try make("other.md", "nothing")]
        #expect(await FolderSearch.run("plan", in: files).map { $0.url.lastPathComponent } == ["plan.md", "Plan B.md"])
        #expect(await FolderSearch.run("plan", in: []).isEmpty)
        #expect(await FolderSearch.run("  ", in: files).isEmpty)
    }

    @Test func stopsWhenThereIsEnough() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (0..<80).map { try make("\($0).md", String(repeating: "needle\n", count: 60)) }
        let hits = await FolderSearch.run("needle", in: files).map(\.hits.count).reduce(0, +)
        #expect(hits > 2000 && hits <= 2300)
    }

    /// Every Markdown file's name has "m" and "d" in it, and thousands of rows freeze the list.
    @Test func aLetterDoesNotListEverything() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (0..<30).map { try make("\($0).md", $0 == 7 ? "d" : "x") }
        #expect(await FolderSearch.run("d", in: files).map { $0.url.lastPathComponent } == ["7.md"])
        #expect(await FolderSearch.run("7.md", in: files).map { $0.url.lastPathComponent } == ["7.md", "17.md", "27.md"])
        // Names that match give way to words that do.
        let many = (0..<400).map { folder.appending(path: "note \($0).md") } + [try make("last.md", "a note")]
        let results = await FolderSearch.run("note", in: many)
        #expect(results.count == FolderSearch.most && results.last?.url.lastPathComponent == "last.md")
    }

    @Test func deletedPlaces() {
        #expect(Paths.isDeleted(URL(filePath: "/a/Mobile Documents/com~apple~CloudDocs/.Trash/x.md")))
        #expect(!Paths.isDeleted(URL(filePath: "/a/Trash/x.md")))
    }

    @Test func namesOfOtherVersions() {
        #expect(OtherVersions.name("Plan.md", from: "Dan’s iPad") == "Plan (from Dan’s iPad).md")
        #expect(OtherVersions.name("Plan", from: "a/b:c") == "Plan (from a-b-c)")
    }
}
