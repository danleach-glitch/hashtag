import SwiftUI
import UIKit

/// The Markdown itself, to change.
struct EditorView: UIViewRepresentable {
    let model: ReaderModel
    let fontSize: Double

    func makeCoordinator() -> EditorController { EditorController(model) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: false)
        view.layoutManager.allowsNonContiguousLayout = true
        // What is typed is what is saved: no curly quotes or long dashes, which break code and front matter.
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.isFindInteractionEnabled = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 14, bottom: 40, right: 14)
        view.accessibilityLabel = "Markdown text"
        context.coordinator.start(view, fontSize: fontSize)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let controller = context.coordinator
        if controller.fontSize != fontSize { controller.fontSize = fontSize; controller.colourAll() }
        // The file changed elsewhere, or the other version was chosen.
        if let text = model.text, view.text != text { controller.replaceAll(text) }
    }

    static func dismantleUIView(_ view: UITextView, coordinator: EditorController) { coordinator.stop() }
}

final class EditorController: NSObject, UITextViewDelegate, NSTextStorageDelegate {
    private let model: ReaderModel
    private weak var view: UITextView?
    var fontSize = 17.0
    /// Characters edited since the last colouring, or nil when nothing is pending.
    private var edited: NSRange?
    private var blockMarkers = 0
    private var colouring: Task<Void, Never>?
    /// Past this, colouring the text costs more than it helps.
    private static let colourLimit = 400_000

    init(_ model: ReaderModel) { self.model = model }

    func start(_ view: UITextView, fontSize: Double) {
        self.view = view
        self.fontSize = fontSize
        view.text = model.text
        colourAll()
        view.delegate = self
        view.textStorage.delegate = self
        view.inputAccessoryView = bar()
        model.editor = self
        let line = model.pageLine
        Task { [weak self] in
            // Once it is on screen and has its width.
            try? await Task.sleep(for: .milliseconds(50))
            guard let self, let view = self.view else { return }
            scroll(toLine: line)
            // An empty file is there to be typed in; otherwise the keyboard waits for a tap, so more text shows.
            if view.text.isEmpty { view.becomeFirstResponder() }
        }
    }

    func stop() {
        colouring?.cancel()
        if model.editor === self { model.editor = nil }
    }

    /// Undo can't step back across this (its ranges point into the old text), so it starts again.
    func replaceAll(_ text: String) {
        guard let view else { return }
        let place = view.contentOffset, cursor = view.selectedRange.location
        view.text = text
        view.undoManager?.removeAllActions()
        view.selectedRange = NSRange(location: min(cursor, (text as NSString).length), length: 0)
        colourAll()
        view.setContentOffset(place, animated: false)
        noteUndo()
    }

    // MARK: Typing

    func textViewDidChange(_ view: UITextView) {
        model.edited(view.text)
        noteUndo()
        colouring?.cancel()
        colouring = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            // Never restyle mid-composition (Japanese, Chinese, accents): it breaks the marked text.
            guard !Task.isCancelled, let self, self.view?.markedTextRange == nil else { return }
            colourEdited()
        }
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorage.EditActions,
                     range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        guard var earlier = edited else { edited = range; return }
        // Shift the earlier range by this edit, then merge.
        if earlier.location >= range.location { earlier.location = max(range.location, earlier.location + delta) }
        earlier.length = max(0, min(earlier.length, storage.length - earlier.location))
        edited = NSUnionRange(earlier, range)
    }

    private func noteUndo() {
        model.canUndo = view?.undoManager?.canUndo ?? false
        model.canRedo = view?.undoManager?.canRedo ?? false
    }

    func undo() { view?.undoManager?.undo(); if let view { textViewDidChange(view) } }
    func redo() { view?.undoManager?.redo(); if let view { textViewDidChange(view) } }

    // MARK: The bar above the keyboard

    private func bar() -> UIToolbar {
        func item(_ title: String, _ symbol: String, _ make: @escaping (NSString, NSRange) -> MarkdownEdit) -> UIBarButtonItem {
            let item = UIBarButtonItem(title: title, image: UIImage(systemName: symbol), primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in self?.apply(make) })
            item.accessibilityLabel = title
            return item
        }
        // Six fit on every iPhone. Dragging the text down hides the keyboard, so it needs no button.
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [
            item("Heading", "number") { MarkdownEdit.heading(in: $0, selection: $1) },
            item("Bold", "bold") { MarkdownEdit.wrap("**", in: $0, selection: $1) },
            item("Italic", "italic") { MarkdownEdit.wrap("*", in: $0, selection: $1) },
            item("List", "list.bullet") { MarkdownEdit.list("- ", in: $0, selection: $1) },
            item("Task", "checklist") { MarkdownEdit.list("- [ ] ", in: $0, selection: $1) },
            item("Link", "link") { MarkdownEdit.link(in: $0, selection: $1) },
        ]
        bar.sizeToFit()
        return bar
    }

    func apply(_ make: (NSString, NSRange) -> MarkdownEdit) {
        guard let view, view.markedTextRange == nil else { return }
        let edit = make(view.text as NSString, view.selectedRange)
        swap(edit.range, for: edit.replacement, selecting: edit.selection)
    }

    /// One undo step of its own: the text view's would join it to the typing before it.
    private func swap(_ range: NSRange, for new: String, selecting selection: NSRange) {
        guard let view, NSMaxRange(range) <= view.textStorage.length else { return }
        let old = (view.text as NSString).substring(with: range), before = view.selectedRange
        view.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                controller.swap(NSRange(location: range.location, length: (new as NSString).length), for: old, selecting: before)
            }
        }
        view.inputDelegate?.textWillChange(view)
        view.textStorage.replaceCharacters(in: range, with: new)
        view.inputDelegate?.textDidChange(view)
        view.selectedRange = selection
        textViewDidChange(view)
    }

    // MARK: Colour

    private var font: UIFont { .monospacedSystemFont(ofSize: (fontSize * 0.9).rounded(), weight: .regular) }
    private let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.25
        return style
    }()

    func colourAll() {
        guard let view else { return }
        edited = nil
        let storage = view.textStorage, all = NSRange(location: 0, length: storage.length)
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
        if storage.length > Self.colourLimit {
            storage.setAttributes(plain, range: all)
        } else {
            blockMarkers = MarkdownHighlighter.blockMarkers(storage.string)
            MarkdownHighlighter.apply(to: storage, baseFont: font, paragraph: paragraph, in: all)
        }
        view.typingAttributes = plain
    }

    private func colourEdited() {
        guard let view, let range = edited else { return }
        let storage = view.textStorage
        guard storage.length <= Self.colourLimit else { edited = nil; return }
        if MarkdownHighlighter.blockMarkers(storage.string) != blockMarkers { colourAll(); return }
        edited = nil
        let text = storage.string as NSString, start = min(range.location, text.length)
        MarkdownHighlighter.apply(to: storage, baseFont: font, paragraph: paragraph,
                                  in: text.paragraphRange(for: NSRange(location: start, length: min(range.length, text.length - start))))
    }

    // MARK: Keeping the place between the page and the text

    var topLine: Int {
        guard let view else { return 0 }
        let y = view.contentOffset.y + view.adjustedContentInset.top - view.textContainerInset.top + 14
        guard view.textStorage.length > 0 else { return 0 }
        let glyph = view.layoutManager.glyphIndex(for: CGPoint(x: 0, y: max(y, 0)), in: view.textContainer)
        let character = view.layoutManager.characterIndexForGlyph(at: glyph)
        return (view.text as NSString).substring(to: character).utf16.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
    }

    private func scroll(toLine line: Int) {
        guard let view, line > 0 else { return }
        let text = view.text as NSString
        var start = 0
        for _ in 0..<line {
            let end = text.range(of: "\n", options: .literal, range: NSRange(location: start, length: text.length - start))
            guard end.location != NSNotFound else { break }
            start = end.location + 1
        }
        guard start < text.length else { return }
        let glyph = view.layoutManager.glyphIndexForCharacter(at: start)
        view.layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: start + 1))
        let top = view.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        view.layoutIfNeeded()
        let most = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        view.setContentOffset(CGPoint(x: 0, y: max(-view.adjustedContentInset.top, min(top, most) - view.adjustedContentInset.top)), animated: false)
    }
}
