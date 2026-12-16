#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

/// Markdown colouring for the editors (Mac and iPhone).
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

    static func apply(to storage: NSTextStorage, baseFont: PlatformFont, paragraph: NSParagraphStyle, in target: NSRange) {
        let text = storage.string
        let length = (text as NSString).length
        let full = NSIntersectionRange(target, NSRange(location: 0, length: length))
        let whole = NSRange(location: 0, length: length)
        let size = baseFont.pointSize
        let bold = PlatformFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let semibold = PlatformFont.monospacedSystemFont(ofSize: size, weight: .semibold)
        #if os(macOS)
        let italic = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        let body = NSColor.textColor, accent = NSColor.controlAccentColor
        let secondary = NSColor.secondaryLabelColor, tertiary = NSColor.tertiaryLabelColor
        #else
        let italic = baseFont.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: size) } ?? baseFont
        let body = UIColor.label, accent = UIColor.tintColor
        let secondary = UIColor.secondaryLabel, tertiary = UIColor.tertiaryLabel
        #endif
        let code = PlatformColor.systemPink

        storage.beginEditing()
        storage.setAttributes([.font: baseFont, .foregroundColor: body, .paragraphStyle: paragraph], range: full)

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
        block(math, [.foregroundColor: PlatformColor.systemPurple])
        storage.endEditing()
    }
}
