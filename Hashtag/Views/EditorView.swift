import AppKit
import SwiftUI

/// Marker class so menu commands can tell the Markdown editor apart from other text fields.
final class MarkdownTextView: NSTextView {
    var onEscape: (() -> Bool)?
    // Esc in a text view means "complete"; in Focus Mode it should leave Focus Mode instead.
    override func cancelOperation(_ sender: Any?) {
        if onEscape?() != true { super.cancelOperation(sender) }
    }
}

struct EditorView: NSViewRepresentable {
    let workspace: Workspace
    let fontSize: Double

    func makeCoordinator() -> EditorController { EditorController(workspace: workspace) }

    func makeNSView(context: Context) -> NSScrollView {
        let controller = context.coordinator
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        // Lay out only what's on screen, so long documents stay quick to edit.
        layout.allowsNonContiguousLayout = true
        storage.delegate = controller
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = MarkdownTextView(frame: .zero, textContainer: container)
        tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 28, height: 24)
        tv.delegate = controller
        tv.onEscape = { [weak workspace] in
            guard let workspace, workspace.focusMode else { return false }
            workspace.focusMode = false
            return true
        }

        scroll.documentView = tv
        controller.textView = tv
        controller.fontSize = fontSize
        controller.setText(workspace.text)
        workspace.editor = controller

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            controller, selector: #selector(EditorController.didScroll(_:)),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let controller = context.coordinator
        if controller.fontSize != fontSize {
            controller.fontSize = fontSize
            controller.highlightAll()
        }
        if controller.textView?.string != workspace.text {
            controller.setText(workspace.text)
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: EditorController) {
        NotificationCenter.default.removeObserver(coordinator)
    }
}

final class EditorController: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
    let workspace: Workspace
    weak var textView: NSTextView?
    var fontSize: Double = 13
    private var lineStarts: [Int] = [0]
    private var ignoreScrollUntil = Date.distantPast
    private var highlightTask: Task<Void, Never>?
    /// Characters edited since the last restyle (in current coordinates), or nil when nothing is pending.
    private var dirty: NSRange?
    /// The editor's own undo history, so it never mixes with other views' and can be reset per document.
    private let undo = UndoManager()
    private var blockMarkers = 0

    init(workspace: Workspace) { self.workspace = workspace }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    /// Replaces the whole text: a different file, or the file changed on disk. Undo can't step
    /// back across that (its ranges would point into the old text), so the history starts again.
    /// Take `text` now if the view is showing something else (the view update that would bring it
    /// may not have run yet).
    func sync(to text: String) {
        if let textView, textView.string != text { setText(text) }
    }

    func setText(_ text: String) {
        guard let tv = textView else { return }
        undo.removeAllActions()
        let selection = tv.selectedRanges
        tv.string = text
        let length = (text as NSString).length
        tv.selectedRanges = selection.map { value in
            let r = value.rangeValue
            return NSValue(range: NSRange(location: min(r.location, length), length: 0))
        }
        rebuildLineStarts()
        dirty = nil
        highlightAll()
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                     range edited: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        if var d = dirty {
            // Shift the earlier range by this edit, then merge.
            if d.location >= edited.location { d.location = max(edited.location, d.location + delta) }
            d.length = max(0, min(d.length, storage.length - d.location))
            dirty = NSUnionRange(d, edited)
        } else {
            dirty = edited
        }
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = textView else { return }
        workspace.userEdited(tv.string)
        rebuildLineStarts()
        highlightTask?.cancel()
        highlightTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let self else { return }
            // Never restyle mid-composition (Japanese, Chinese, accents): it breaks the marked text.
            if self.textView?.hasMarkedText() == true { return }
            self.highlightEdited()
        }
    }

    private func highlightEdited() {
        guard let tv = textView, let storage = tv.textStorage, let edited = dirty else { return }
        dirty = nil
        let markers = MarkdownHighlighter.blockMarkers(storage.string)
        if markers != blockMarkers {
            highlightAll()
            return
        }
        let s = storage.string as NSString
        let range = s.paragraphRange(for: NSRange(location: min(edited.location, s.length),
                                                  length: min(edited.length, s.length - min(edited.location, s.length))))
        MarkdownHighlighter.apply(to: storage, baseFont: editorFont, paragraph: paragraphStyle, in: range)
    }

    // MARK: Scroll sync

    private func rebuildLineStarts() {
        guard let s = textView?.string as NSString? else { return }
        var starts = [0]
        var i = 0
        let len = s.length
        while i < len {
            let r = s.range(of: "\n", options: .literal, range: NSRange(location: i, length: len - i))
            if r.location == NSNotFound { break }
            starts.append(r.location + 1)
            i = r.location + 1
        }
        lineStarts = starts
    }

    @objc func didScroll(_ note: Notification) {
        guard Date() > ignoreScrollUntil, let tv = textView, let layout = tv.layoutManager,
              let container = tv.textContainer else { return }
        let top = tv.visibleRect.origin.y - tv.textContainerInset.height + 4
        let glyph = layout.glyphIndex(for: NSPoint(x: 0, y: max(top, 0)), in: container)
        let char = layout.characterIndexForGlyph(at: glyph)
        workspace.editorScrolled(toLine: lineIndex(for: char))
    }

    private func lineIndex(for char: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= char { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func scroll(toLine line: Int) {
        guard let tv = textView, let layout = tv.layoutManager, let container = tv.textContainer,
              line < lineStarts.count else { return }
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: lineStarts[line], length: 0), actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyphs.location, length: 1), in: container)
        ignoreScrollUntil = Date().addingTimeInterval(0.2)
        tv.scroll(NSPoint(x: 0, y: rect.minY + tv.textContainerInset.height - 8))
    }

    /// Scroll to a line and select the first match of `query` on it.
    func reveal(line: Int, matching query: String) {
        guard let tv = textView, line >= 0, line < lineStarts.count else { return }
        scroll(toLine: max(line - 3, 0))
        let s = tv.string as NSString
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] : s.length
        let lineRange = NSRange(location: lineStarts[line], length: end - lineStarts[line])
        let match = s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: lineRange)
        tv.setSelectedRange(match.location == NSNotFound ? NSRange(location: lineStarts[line], length: 0) : match)
        tv.window?.makeFirstResponder(tv)
        tv.showFindIndicator(for: match.location == NSNotFound ? lineRange : match)
    }

    // MARK: Syntax colouring

    private var editorFont: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    private let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.3
        return style
    }()

    func highlightAll() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let font = editorFont
        tv.font = font
        tv.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraphStyle]
        blockMarkers = MarkdownHighlighter.blockMarkers(storage.string)
        MarkdownHighlighter.apply(to: storage, baseFont: font, paragraph: paragraphStyle,
                                  in: NSRange(location: 0, length: storage.length))
    }
}

enum MarkdownHighlighter {
    private static func re(_ p: String, _ o: NSRegularExpression.Options = [.anchorsMatchLines]) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: o)
    }

    private static let frontMatter = re(#"\A---\n[\s\S]*?\n---$"#)
    private static let fence = re(#"^(```|~~~)[^\n]*\n[\s\S]*?^\1[ \t]*$"#)
    private static let heading = re(#"^#{1,6}[ \t].*$"#)
    private static let quote = re(#"^[ \t]*>.*$"#)
    private static let listMarker = re(#"^[ \t]*(?:[-*+]|\d+[.)])(?=[ \t])(?:[ \t]+\[[ xX]\])?"#)
    private static let inlineCode = re(#"`[^`\n]+`"#)
    private static let strong = re(#"(\*\*|__)(?=\S)[^\n]+?(?<=\S)\1"#)
    private static let emphasis = re(#"(?<![*_\w])([*_])(?=\S)[^*_\n]+?(?<=\S)\1(?![*_\w])"#)
    private static let link = re(#"!?\[[^\]\n]*\]\([^)\n]*\)"#)
    private static let math = re(#"\$\$[\s\S]+?\$\$|\$[^$\n]+\$"#)
    private static let rule = re(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#)

    /// Styles `range` (whole paragraphs). Line-level and inline rules only look inside it; block
    /// rules that span lines (code fences, front matter, display math) are found in the whole text
    /// but only painted where they overlap, so everything inside a fence stays grey. (Adding or removing
    /// a fence marker changes `blockMarkers`, and the controller restyles everything instead.)
    private static let marker = re(#"^(?:```|~~~|---[ \t]*$)|\$\$"#)

    /// How many lines open or close a block, so an edit that adds or removes one is noticed.
    static func blockMarkers(_ text: String) -> Int {
        marker.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    static func apply(to storage: NSTextStorage, baseFont: NSFont, paragraph: NSParagraphStyle, in target: NSRange) {
        let text = storage.string
        let length = (text as NSString).length
        let full = NSIntersectionRange(target, NSRange(location: 0, length: length))
        let whole = NSRange(location: 0, length: length)
        let size = baseFont.pointSize
        let bold = NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let semibold = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
        let italic = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        let accent = NSColor.controlAccentColor
        let secondary = NSColor.secondaryLabelColor
        let tertiary = NSColor.tertiaryLabelColor
        let code = NSColor.systemPink

        storage.beginEditing()
        storage.setAttributes([.font: baseFont, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph], range: full)

        func each(_ r: NSRegularExpression, _ body: (NSRange) -> Void) {
            r.enumerateMatches(in: text, range: full) { m, _, _ in if let m { body(m.range) } }
        }
        each(heading) { storage.addAttributes([.font: bold], range: $0) }
        each(strong) { storage.addAttributes([.font: semibold], range: $0) }
        each(emphasis) { storage.addAttributes([.font: italic], range: $0) }
        each(quote) { storage.addAttributes([.foregroundColor: secondary], range: $0) }
        each(listMarker) { storage.addAttributes([.foregroundColor: accent], range: $0) }
        each(rule) { storage.addAttributes([.foregroundColor: tertiary], range: $0) }
        each(link) { storage.addAttributes([.foregroundColor: accent], range: $0) }

        each(inlineCode) { storage.addAttributes([.foregroundColor: code], range: $0) }
        func block(_ r: NSRegularExpression, _ attrs: [NSAttributedString.Key: Any]) {
            r.enumerateMatches(in: text, range: whole) { m, _, stop in
                guard let m else { return }
                if m.range.location >= NSMaxRange(full) { stop.pointee = true; return }
                let overlap = NSIntersectionRange(m.range, full)
                if overlap.length > 0 { storage.addAttributes(attrs, range: overlap) }
            }
        }
        block(fence, [.foregroundColor: secondary, .font: baseFont])
        block(frontMatter, [.foregroundColor: tertiary, .font: baseFont])
        block(math, [.foregroundColor: NSColor.systemPurple])
        storage.endEditing()
    }
}
