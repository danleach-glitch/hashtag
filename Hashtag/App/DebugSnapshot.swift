#if DEBUG
import AppKit
import WebKit

/// Debug builds only: `HASHTAG_SNAPSHOT=/path/shot.png` saves a picture of the front window a few
/// seconds after launch (web content included), so the UI can be checked without screen recording access.
/// `HASHTAG_MODE=split|edit`, `HASHTAG_FIND=text`, `HASHTAG_FOCUS=1` and `HASHTAG_JS=<script>` set up the window first;
/// `HASHTAG_SNAPSHOT_SCALE=2` renders at Retina size on any screen (App Store screenshots).
enum DebugSnapshot {
    static func scheduleIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["HASHTAG_SNAPSHOT"] else { return }
        let delay = Double(env["HASHTAG_SNAPSHOT_DELAY"] ?? "") ?? 4
        let scale = Double(env["HASHTAG_SNAPSHOT_SCALE"] ?? "")
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if let ws = AppController.shared.controllers.last?.workspace {
                // A comma list switches modes in turn, a second apart (e.g. "split,preview").
                for name in (env["HASHTAG_MODE"] ?? "").split(separator: ",") {
                    if let mode = ViewMode(rawValue: String(name)) {
                        ws.mode = mode
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
                if let tab = env["HASHTAG_TAB"].flatMap(SidebarTab.init(rawValue:)) { ws.sidebarTab = tab }
                if let q = env["HASHTAG_PALETTE"] { ws.paletteVisible = true; PaletteView.debugQuery = q }
                if let q = env["HASHTAG_FIND"] { ws.findQuery = q; ws.showFind() }
                if let q = env["HASHTAG_FOLDER_SEARCH"] { ws.sidebarTab = .search; ws.folderQuery = q; ws.runFolderSearch() }
                if env["HASHTAG_FOCUS"] != nil { ws.focusMode = true }
            }
            if let path = env["HASHTAG_GRAPH"], let ws = AppController.shared.controllers.last?.workspace {
                GraphWindowController.show(for: ws)
                try? await Task.sleep(for: .seconds(delay + 3))
                if let frame = NSApp.windows.first(where: { $0.title == "Graph" })?.contentView?.superview,
                   let rep = bitmap(frame.bounds.size, scale: scale ?? frame.window?.backingScaleFactor ?? 2) {
                    frame.cacheDisplay(in: frame.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
                }
            }
            try? await Task.sleep(for: .seconds(delay))
            // `HASHTAG_JS` runs in the page (dispatch hovers, clicks, folds), then waits a second.
            if let js = env["HASHTAG_JS"], let web = AppController.shared.controllers.last?.workspace.rendererIfLoaded?.webView {
                do {
                    let result = try await web.callAsyncJavaScript(js, contentWorld: .page)
                    if let result { NSLog("HASHTAG_JS result: \(result)") }
                } catch { NSLog("HASHTAG_JS failed: \(error)") }
                try? await Task.sleep(for: .seconds(1.5))
            }
            if let pdf = env["HASHTAG_EXPORT_PDF"], let c = AppController.shared.controllers.last, let window = c.window {
                c.workspace.whenPreviewReady {
                    c.workspace.renderer.printOperation(savingTo: URL(filePath: pdf))
                        .runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
                }
                try? await Task.sleep(for: .seconds(3))
            }
            await capture(to: URL(filePath: path))
            if env["HASHTAG_SNAPSHOT_QUIT"] != nil { NSApp.terminate(nil) }
        }
    }

    /// A bitmap of `size` points at `scale` pixels per point.
    static func bitmap(_ size: NSSize, scale: Double) -> NSBitmapImageRep? {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()),
                                   pixelsHigh: Int((size.height * scale).rounded()), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        rep?.size = size
        return rep
    }

    static func capture(to url: URL) async {
        guard let controller = AppController.shared.controllers.last, let window = controller.window,
              let content = window.contentView?.superview ?? window.contentView else { return }
        if ProcessInfo.processInfo.environment["HASHTAG_SNAPSHOT_SCALE"] != nil {
            // Caching can't draw the sidebar's selection material (it comes out as a black bar), so
            // store screenshots show the rows unhighlighted. Only the row views change, not the selection.
            func unhighlight(_ view: NSView) {
                if let row = view as? NSTableRowView { row.isSelected = false }
                view.subviews.forEach(unhighlight)
            }
            unhighlight(content)
            try? await Task.sleep(for: .seconds(0.3))
        }
        let bounds = content.bounds
        // `HASHTAG_SNAPSHOT_SCALE=2` renders at Retina size on a 1x screen (App Store screenshots).
        let scale = Double(ProcessInfo.processInfo.environment["HASHTAG_SNAPSHOT_SCALE"] ?? "") ?? window.backingScaleFactor
        guard let rep = bitmap(bounds.size, scale: scale), let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        content.cacheDisplay(in: bounds, to: rep)

        let web = controller.workspace.renderer.webView
        if web.window != nil, !web.isHidden {
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = NSNumber(value: web.bounds.width * scale / window.backingScaleFactor)
            if let shot = try? await web.takeSnapshot(configuration: config) {
                let frame = web.convert(web.bounds, to: content)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                shot.draw(in: content.isFlipped ? NSRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        // Child panels (the ⌘K palette) sit over the window.
        for child in window.childWindows ?? [] {
            guard let view = child.contentView, let r = bitmap(view.bounds.size, scale: scale) else { continue }
            view.cacheDisplay(in: view.bounds, to: r)
            let origin = NSPoint(x: child.frame.minX - window.frame.minX, y: child.frame.minY - window.frame.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            let frame = NSRect(origin: origin, size: child.frame.size)
            // Caching draws neither the palette's glass nor its shadow: draw the card's shadow and edge
            // (PaletteView's values) so it doesn't melt into the page.
            let card = NSBezierPath(roundedRect: frame.insetBy(dx: PalettePanel.margin, dy: PalettePanel.margin), xRadius: 14, yRadius: 14)
            if child is PalettePanel {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowBlurRadius = 24
                shadow.shadowOffset = NSSize(width: 0, height: -10)
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
                shadow.set()
                NSColor.windowBackgroundColor.setFill()
                card.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            if child is PalettePanel { card.addClip() }   // its shadow margin caches as an opaque block
            r.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            if child is PalettePanel {
                NSColor.black.withAlphaComponent(0.1).setStroke()
                card.lineWidth = 1
                card.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        context.flushGraphics()
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        NSLog("Hashtag snapshot written to \(url.path)")
    }
}
#endif

#if DEBUG
import SwiftUI

extension DebugSnapshot {
    /// `HASHTAG_SNAPSHOT_ABOUT=/path.png` opens About (with acknowledgements) and snapshots it.
    static func captureAboutIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["HASHTAG_SNAPSHOT_ABOUT"] else { return }
        AboutWindowController.shared.show()
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard let frame = AboutWindowController.shared.window?.contentView?.superview,
                  let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
    }

    /// `HASHTAG_SNAPSHOT_WHATSNEW=/path.png` opens What's New for this version and snapshots it.
    static func captureWhatsNewIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["HASHTAG_SNAPSHOT_WHATSNEW"] else { return }
        guard WhatsNewWindowController.shared.show() else { NSLog("Hashtag: no release notes for this version"); return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if let window = WhatsNewWindowController.shared.window {
                NSLog("Hashtag What's New frame %@ on screen %@", NSStringFromRect(window.frame),
                      NSStringFromRect(window.screen?.visibleFrame ?? .zero))
            }
            guard let frame = WhatsNewWindowController.shared.window?.contentView?.superview,
                  let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
    }

    /// `HASHTAG_SNAPSHOT_SETTINGS=/path.png` opens Settings and snapshots its window.
    static func captureSettingsIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["HASHTAG_SNAPSHOT_SETTINGS"] else { return }
        SettingsWindowController.shared.show(.reading)
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard let frame = SettingsWindowController.shared.window?.contentView?.superview else { return }
            guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            NSLog("Hashtag settings snapshot written")
        }
    }

    /// `HASHTAG_MENU_CHECK=1` logs the File menu (titles and shortcuts), then presses ⌘W through the
    /// menu bar and logs how many document windows are left, so Close can be checked without a screen.
    static func checkMenusIfRequested() {
        guard ProcessInfo.processInfo.environment["HASHTAG_MENU_CHECK"] != nil else { return }
        Task {
            try? await Task.sleep(for: .seconds(3))
            let file = NSApp.mainMenu?.items.first { $0.title == "File" }?.submenu
            for item in file?.items ?? [] where !item.isSeparatorItem {
                NSLog("Hashtag menu: File › \(item.title) [\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)]")
            }
            let before = AppController.shared.controllers.count
            NSApp.activate()
            AppController.shared.controllers.last?.window?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(0.5))
            NSLog("Hashtag menu: key window \(NSApp.keyWindow?.title ?? "none"), main \(NSApp.mainWindow?.title ?? "none")")
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                            windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil,
                                            characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13) {
                let handled = NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
                try? await Task.sleep(for: .seconds(1))
                NSLog("Hashtag menu: ⌘W handled \(handled), windows \(before) → \(AppController.shared.controllers.count), visible \(NSApp.windows.filter(\.isVisible).map(\.title))")
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
