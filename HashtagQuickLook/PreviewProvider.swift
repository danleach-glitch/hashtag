import JavaScriptCore
#if os(macOS)
import QuickLookUI
#else
import QuickLook
#endif
import UniformTypeIdentifiers

/// Previews of Markdown in Finder (the space bar) and on iPhone (Files, Mail, Messages), rendered like the app (same CSS, same Markdown rules).
/// Quick Look shows HTML with scripts off, so the Markdown is rendered here with JavaScriptCore.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let html = try Renderer.page(for: request.fileURL)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 860, height: 1000)) { _ in
            Data(html.utf8)
        }
    }
}

nonisolated enum Renderer {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var context: JSContext?
    private static let limit = 1_000_000
    /// Where quicklook.js and reader.css live (the extension's own bundle; a test harness can point elsewhere).
    nonisolated(unsafe) static var resources = Bundle.main

    static func page(for url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var text = decode(data.prefix(limit))
        if data.count > limit { text += "\n\n*(Preview shows the first 1 MB.)*" }
        let body = render(text) ?? "<pre>\(escape(text))</pre>"
        let css = resources.url(forResource: "reader", withExtension: "css")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return """
        <!doctype html>
        <html data-theme="system" data-width="medium" data-font="sans">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'">
        <style>\(css)</style>
        <style>body { padding: 8px 0 40px; } .markdown img:not([src^="data:"]) { display: none; }</style>
        </head>
        <body><main id="content" class="markdown">\(body)</main></body>
        </html>
        """
    }

    private static func render(_ text: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if context == nil {
            guard let url = resources.url(forResource: "quicklook", withExtension: "js"),
                  let source = try? String(contentsOf: url, encoding: .utf8),
                  let ctx = JSContext() else { return nil }
            ctx.evaluateScript(source)
            context = ctx
        }
        guard let fn = context?.objectForKeyedSubscript("hashtagQuickLook"), !fn.isUndefined,
              let result = fn.call(withArguments: [text]), result.isString else { return nil }
        return result.toString()
    }

    /// UTF-8 (with or without a BOM), UTF-16 with a BOM, else Windows-1252: the app's rules.
    private static func decode(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        // The size cut can land inside a character: allow up to three bytes of a split one at the end.
        for drop in 0...3 where data.count >= drop {
            if let s = String(data: data.dropLast(drop), encoding: .utf8) { return s }
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    }
}
