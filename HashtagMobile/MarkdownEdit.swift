import Foundation

/// What the buttons above the keyboard do to the text. Ranges are in UTF-16, as text views count.
nonisolated struct MarkdownEdit: Equatable {
    var range: NSRange
    var replacement: String
    /// The selection afterwards.
    var selection: NSRange

    /// Bold, italic: put `mark` round the selection, or take it away if it is there already.
    static func wrap(_ mark: String, in text: NSString, selection: NSRange) -> MarkdownEdit {
        let n = (mark as NSString).length
        // Marks hug the words: "**bold** ", never "**bold **".
        var inner = selection
        let space = { (at: Int) in CharacterSet.whitespacesAndNewlines.contains(Unicode.Scalar(text.character(at: at)) ?? "x") }
        while inner.length > 0, space(inner.location) { inner.location += 1; inner.length -= 1 }
        while inner.length > 0, space(NSMaxRange(inner) - 1) { inner.length -= 1 }
        if inner.length == 0 { inner = NSRange(location: selection.location, length: 0) }

        if isMarked(by: mark, text, inner) {
            return .init(range: NSRange(location: inner.location - n, length: inner.length + 2 * n),
                         replacement: text.substring(with: inner), selection: NSRange(location: inner.location - n, length: inner.length))
        }
        return .init(range: inner, replacement: mark + text.substring(with: inner) + mark,
                     selection: NSRange(location: inner.location + n, length: inner.length))
    }

    /// Whether exactly this mark is round `range`: one star of a pair of two isn't italic.
    private static func isMarked(by mark: String, _ text: NSString, _ range: NSRange) -> Bool {
        let star = (mark as NSString).character(at: 0), n = (mark as NSString).length
        var before = 0, after = 0
        while range.location - before > 0, text.character(at: range.location - before - 1) == star { before += 1 }
        while NSMaxRange(range) + after < text.length, text.character(at: NSMaxRange(range) + after) == star { after += 1 }
        let count = min(before, after)
        return n == 1 ? count == 1 || count == 3 : count >= 2
    }

    /// The selected words become the link's text, and the cursor goes where the address belongs;
    /// with an address selected, the other way round.
    static func link(in text: NSString, selection: NSRange) -> MarkdownEdit {
        let words = text.substring(with: selection)
        if words.hasPrefix("https://") || words.hasPrefix("http://") {
            return .init(range: selection, replacement: "[](\(words))", selection: NSRange(location: selection.location + 1, length: 0))
        }
        let cursor = selection.location + (selection.length == 0 ? 1 : selection.length + 3)
        return .init(range: selection, replacement: "[\(words)]()", selection: NSRange(location: cursor, length: 0))
    }

    /// None → # → ## → ### → none, for the line the cursor is on.
    static func heading(in text: NSString, selection: NSRange) -> MarkdownEdit {
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        var level = 0
        while level < line.length, text.character(at: line.location + level) == 0x23 { level += 1 }
        var old = level
        if level > 0 {
            if level < line.length, text.character(at: line.location + level) == 0x20 { old += 1 }
            // "#tag" is a word, not a heading.
            else if level < line.length, text.character(at: line.location + level) != 0x0A { level = 0; old = 0 }
        }
        let new = level >= 3 ? "" : String(repeating: "#", count: level + 1) + " "
        return prefix(new, replacing: old, at: line.location, selection: selection)
    }

    /// Put "- " (or "- [ ] ") at the start of every selected line, or take it away if all have it.
    static func list(_ marker: String, in text: NSString, selection: NSRange) -> MarkdownEdit {
        let block = text.lineRange(for: selection)
        var body = text.substring(with: block)
        let ending = body.hasSuffix("\n")
        if ending { body.removeLast() }
        let lines = body.components(separatedBy: "\n")
        let indent = { (line: String) in String(line.prefix { $0 == " " || $0 == "\t" }) }
        let content = { (line: String) -> (marker: String, rest: String) in
            let rest = String(line.dropFirst(indent(line).count))
            for known in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "+ "] where rest.hasPrefix(known) { return (known, String(rest.dropFirst(known.count))) }
            return ("", rest)
        }
        let isTask = marker.contains("[")
        let filled = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let remove = !filled.isEmpty && filled.allSatisfy { let m = content($0).marker; return !m.isEmpty && m.contains("[") == isTask }
        let new = lines.map { line -> String in
            // Blank lines between paragraphs stay blank; a blank line by itself starts a list.
            if lines.count > 1, line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
            return indent(line) + (remove ? "" : marker) + content(line).rest
        }
        let replacement = new.joined(separator: "\n")
        let range = NSRange(location: block.location, length: block.length - (ending ? 1 : 0))
        let length = (replacement as NSString).length
        guard lines.count == 1 else { return .init(range: range, replacement: replacement, selection: NSRange(location: range.location, length: length)) }
        let moved = min(max(range.location, selection.location + length - range.length), range.location + length)
        return .init(range: range, replacement: replacement,
                     selection: NSRange(location: moved, length: min(selection.length, range.location + length - moved)))
    }

    private static func prefix(_ new: String, replacing old: Int, at start: Int, selection: NSRange) -> MarkdownEdit {
        let shift = (new as NSString).length - old
        // A selection that began inside the old marks loses that part.
        let from = max(start + (new as NSString).length, selection.location + shift)
        let to = max(from, NSMaxRange(selection) + shift)
        return .init(range: NSRange(location: start, length: old), replacement: new, selection: NSRange(location: from, length: to - from))
    }

    /// A file name from what was typed: a Markdown ending if it has none; nil if it can't be a name.
    static func fileName(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 200,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil else { return nil }
        let endings = ["md", "markdown", "mdown", "mkd", "mkdn", "mdx", "mdwn", "txt"]
        return endings.contains((name as NSString).pathExtension.lowercased()) ? name : name + ".md"
    }

    static func isBlank(_ typed: String) -> Bool { typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    static let badName = "That can’t be a file name. Leave out / : and \\, and don’t start it with a full stop."
}
