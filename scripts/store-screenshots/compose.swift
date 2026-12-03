// compose.swift <shots dir> <out dir>: frames window snapshots as 2880×1800 Mac App Store screenshots.
// Run by scripts/store-screenshots.sh.
import AppKit

let args = CommandLine.arguments
let shots = URL(filePath: args[1]), out = URL(filePath: args[2])
let W: CGFloat = 2880, H: CGFloat = 1800

func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}

struct Theme { let top: NSColor, bottom: NSColor, title: NSColor, sub: NSColor, accent: NSColor }
let light = Theme(top: hex(0xF4F7FF), bottom: hex(0xDCE5FF), title: hex(0x111A33), sub: hex(0x4A5677), accent: hex(0x5B86F5))
let dark = Theme(top: hex(0x1A2240), bottom: hex(0x0B1020), title: hex(0xF2F5FF), sub: hex(0xA8B4D8), accent: hex(0x8FB0FF))

func load(_ name: String) -> NSBitmapImageRep {
    let src = NSBitmapImageRep(data: try! Data(contentsOf: shots.appending(path: name)))!
    // A fresh, writable copy: drawing into a PNG-backed rep doesn't stick.
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: src.pixelsWide, pixelsHigh: src.pixelsHigh, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = src.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    src.draw(in: NSRect(origin: .zero, size: src.size))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// The snapshot's traffic lights are grey (the window wasn't key on a headless Mac): find them and
/// paint them in their real colours.
func paintTrafficLights(_ rep: NSBitmapImageRep) {
    let colours: [(NSColor, NSColor)] = [(hex(0xFF5F57), hex(0xE14640)), (hex(0xFEBC2E), hex(0xDFA023)), (hex(0x28C840), hex(0x1AAB29))]
    // Top-left band: columns whose pixels differ from the background.
    let bg = rep.colorAt(x: 30, y: 30)!.usingColorSpace(.sRGB)!
    func differs(_ x: Int, _ y: Int) -> Bool {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
        return abs(c.redComponent - bg.redComponent) + abs(c.greenComponent - bg.greenComponent) + abs(c.blueComponent - bg.blueComponent) > 0.04
    }
    var spans: [(Int, Int)] = []   // x ranges
    var start: Int? = nil
    var rows = Set<Int>()
    for x in 28..<200 {
        var hit = false
        for y in 28..<78 where differs(x, y) { hit = true; rows.insert(y) }
        if hit, start == nil { start = x }
        if !hit, let s = start { spans.append((s, x - 1)); start = nil }
    }
    // A window in the background keeps its grey lights.
    guard spans.count >= 3 else { return }
    let ys = rows.filter { y in (spans[0].0...spans[0].1).contains { differs($0, y) } }
    let cy = CGFloat(ys.min()! + ys.max()!) / 2
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    for (i, span) in spans.prefix(3).enumerated() {
        let cx = CGFloat(span.0 + span.1) / 2, r = CGFloat(span.1 - span.0 + 1) / 2
        // Bitmap rows run top-down; the context's y runs bottom-up.
        let rect = NSRect(x: cx - r, y: CGFloat(rep.pixelsHigh) - cy - r - 0.5, width: 2 * r, height: 2 * r)
        let scaleX = rep.size.width / CGFloat(rep.pixelsWide)
        let pt = NSRect(x: rect.minX * scaleX, y: rect.minY * scaleX, width: rect.width * scaleX, height: rect.height * scaleX)
        colours[i].0.setFill(); NSBezierPath(ovalIn: pt).fill()
        colours[i].1.setStroke(); let p = NSBezierPath(ovalIn: pt.insetBy(dx: 0.25, dy: 0.25)); p.lineWidth = 0.5; p.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
}

/// Draws a window snapshot with rounded corners, a hairline edge and a soft shadow.
func drawWindow(_ rep: NSBitmapImageRep, in rect: NSRect, darkEdge: Bool) {
    let radius = 26 * rect.width / CGFloat(rep.pixelsWide) * 2
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    let s1 = NSShadow(); s1.shadowBlurRadius = 90; s1.shadowOffset = NSSize(width: 0, height: -40)
    s1.shadowColor = NSColor.black.withAlphaComponent(darkEdge ? 0.55 : 0.22); s1.set()
    NSColor.black.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGraphicsContext.current?.imageInterpolation = .high
    rep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    (darkEdge ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.14)).setStroke()
    path.lineWidth = 2; path.stroke()
}

func text(_ s: String, size: CGFloat, weight: NSFont.Weight, colour: NSColor, centreX: CGFloat, top: CGFloat, width: CGFloat = 2400, tracking: CGFloat = 0) -> CGFloat {
    let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineHeightMultiple = 1.05
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attr = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: para, .kern: tracking])
    let bounds = attr.boundingRect(with: NSSize(width: width, height: 1000), options: [.usesLineFragmentOrigin])
    attr.draw(with: NSRect(x: centreX - width / 2, y: H - top - bounds.height, width: width, height: bounds.height), options: [.usesLineFragmentOrigin])
    return top + bounds.height
}

func canvas(_ theme: Theme, _ body: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: theme.top, ending: theme.bottom)!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
    // A soft glow of the accent behind the window.
    let glow = NSGradient(colors: [theme.accent.withAlphaComponent(0.28), theme.accent.withAlphaComponent(0)])!
    glow.draw(fromCenter: NSPoint(x: W / 2, y: H * 0.35), radius: 0, toCenter: NSPoint(x: W / 2, y: H * 0.35), radius: 1500, options: [])
    body()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func save(_ rep: NSBitmapImageRep, _ name: String) {
    // App Store Connect wants opaque RGB: no alpha channel.
    let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: W, height: H))
    let dest = CGImageDestinationCreateWithURL(out.appending(path: name) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(name)")
}

struct Slide { let shot: String, theme: Theme, title: String, sub: String, file: String }

let slides = [
    Slide(shot: "s1.png", theme: light, title: "Markdown, beautifully read.",
          sub: "A light, fast, native Mac app for notes, docs and READMEs.", file: "01-hero.png"),
    Slide(shot: "s2.png", theme: light, title: "Diagrams, code and maths. Built in.",
          sub: "Mermaid, KaTeX and code in about 190 languages, loaded only when a page needs them.", file: "02-diagrams.png"),
    Slide(shot: "s3.png", theme: light, title: "Jump anywhere with ⌘K.",
          sub: "Any file or heading in your folder is a few letters away.", file: "03-palette.png"),
    Slide(shot: "s4.png", theme: light, title: "Read and write, side by side.",
          sub: "Split view with Markdown colouring and a preview that keeps up.", file: "04-split.png"),
    Slide(shot: "s5.png", theme: dark, title: "Focus on the words.",
          sub: "Light or dark, three fonts, adjustable width and a distraction-free Focus Mode.", file: "05-focus.png"),
]

for slide in slides {
    let shot = load(slide.shot)
    paintTrafficLights(shot)
    let rep = canvas(slide.theme) {
        let t = text(slide.title, size: 112, weight: .bold, colour: slide.theme.title, centreX: W / 2, top: 120, tracking: -1.5)
        _ = text(slide.sub, size: 50, weight: .regular, colour: slide.theme.sub, centreX: W / 2, top: t + 28)
        let w: CGFloat = 2240, h = w * CGFloat(shot.pixelsHigh) / CGFloat(shot.pixelsWide)
        drawWindow(shot, in: NSRect(x: (W - w) / 2, y: H - 430 - h, width: w, height: h), darkEdge: slide.theme.title == dark.title)
    }
    save(rep, slide.file)
}

// 6: the folder, with the graph window in front.
do {
    let main = load("s6.png"), graph = load("s6graph.png")
    paintTrafficLights(main); paintTrafficLights(graph)
    let rep = canvas(light) {
        let t = text("See how your notes connect.", size: 112, weight: .bold, colour: light.title, centreX: W / 2, top: 120, tracking: -1.5)
        _ = text("Tags, a link graph and Link Check across the whole folder.", size: 50, weight: .regular, colour: light.sub, centreX: W / 2, top: t + 28)
        let w: CGFloat = 1900, h = w * CGFloat(main.pixelsHigh) / CGFloat(main.pixelsWide)
        drawWindow(main, in: NSRect(x: 250, y: H - 440 - h, width: w, height: h), darkEdge: false)
        let gw: CGFloat = 1240, gh = gw * CGFloat(graph.pixelsHigh) / CGFloat(graph.pixelsWide)
        drawWindow(graph, in: NSRect(x: W - 230 - gw, y: 150, width: gw, height: gh), darkEdge: false)
    }
    save(rep, "06-graph.png")
}

// 7: light, fast, private — the feature list beside the app.
do {
    let shot = load("s7.png")
    paintTrafficLights(shot)
    let rep = canvas(dark) {
        let t = text("Small. Fast. Private.", size: 112, weight: .bold, colour: dark.title, centreX: W / 2, top: 120, tracking: -1.5)
        _ = text("A native Mac app in about 12 MB. No account and no tracking.", size: 50, weight: .regular, colour: dark.sub, centreX: W / 2, top: t + 28)
        let w: CGFloat = 1640, h = w * CGFloat(shot.pixelsHigh) / CGFloat(shot.pixelsWide)
        drawWindow(shot, in: NSRect(x: W - 170 - w, y: H - 450 - h, width: w, height: h), darkEdge: true)
        let chips = ["Opens files and folders instantly", "Live reload as files change", "Quick Look previews in Finder",
                     "Share menu and Services", "Open GitHub links with ⌘L", "Export to PDF and HTML",
                     "Copy as rich text or Markdown", "hashtag:// links for scripts", "Sandboxed, offline first"]
        var y = H - 470
        for chip in chips {
            let font = NSFont.systemFont(ofSize: 40, weight: .medium)
            let attr = NSAttributedString(string: chip, attributes: [.font: font, .foregroundColor: dark.title])
            let size = attr.size()
            let rect = NSRect(x: 170, y: y - 84, width: size.width + 110, height: 84)
            hex(0xFFFFFF, 0.08).setFill(); NSBezierPath(roundedRect: rect, xRadius: 42, yRadius: 42).fill()
            hex(0xFFFFFF, 0.14).setStroke(); let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 41, yRadius: 41); edge.lineWidth = 2; edge.stroke()
            dark.accent.setFill(); NSBezierPath(ovalIn: NSRect(x: rect.minX + 34, y: rect.midY - 9, width: 18, height: 18)).fill()
            attr.draw(at: NSPoint(x: rect.minX + 72, y: rect.midY - size.height / 2 + 2))
            y -= 112
        }
    }
    save(rep, "07-light-fast.png")
}
