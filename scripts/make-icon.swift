// Draws the app icon and writes it into both AppIcon.appiconsets: every size on the macOS icon grid,
// and one full square for iPhone (iOS rounds the corners itself, and wants no transparency).
// Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
func icon(fullBleed: Bool) -> NSImage { NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let ctx = NSGraphicsContext.current!.cgContext
    if fullBleed {
        // The plate, with square corners, enlarged to fill the picture.
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.translateBy(x: size / 2, y: size / 2)
        ctx.scaleBy(x: size / 824, y: size / 824)
        ctx.translateBy(x: -size / 2, y: -size / 2)
    }
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: fullBleed ? 0 : 186, cornerHeight: fullBleed ? 0 : 186, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor.black.withAlphaComponent(0.22).cgColor)
    ctx.addPath(shape); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.displayP3), colors: [
        NSColor(displayP3Red: 1, green: 1, blue: 1, alpha: 1).cgColor,
        NSColor(displayP3Red: 0.925, green: 0.94, blue: 0.975, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

    // The hash: four rounded bars, slanted, filled with the accent gradient.
    let hash = CGMutablePath()
    let w: CGFloat = 74, len: CGFloat = 520, gap: CGFloat = 190
    let c = CGPoint(x: 512, y: 512)
    for dx in [-gap / 2, gap / 2] {
        var t = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: c.x + dx, ty: c.y)
        hash.addPath(CGPath(roundedRect: CGRect(x: -w / 2, y: -len / 2, width: w, height: len), cornerWidth: w / 2, cornerHeight: w / 2, transform: &t))
    }
    for dy in [-gap / 2, gap / 2] {
        var t = CGAffineTransform(translationX: c.x, y: c.y + dy)
        hash.addPath(CGPath(roundedRect: CGRect(x: -len / 2, y: -w / 2, width: len, height: w), cornerWidth: w / 2, cornerHeight: w / 2, transform: &t))
    }
    ctx.addPath(hash); ctx.clip()
    let accent = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.displayP3), colors: [
        NSColor(displayP3Red: 0.55, green: 0.71, blue: 0.98, alpha: 1).cgColor,
        NSColor(displayP3Red: 0.45, green: 0.56, blue: 0.95, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(accent, start: CGPoint(x: 240, y: 800), end: CGPoint(x: 800, y: 220), options: [])
    ctx.restoreGState()
    return true
} }
let image = icon(fullBleed: false)

let dir = URL(filePath: "Hashtag/Assets.xcassets/AppIcon.appiconset")
var entries: [String] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: px, height: px)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try! rep.representation(using: .png, properties: [:])!.write(to: dir.appending(path: name))
        entries.append(#"{"idiom":"mac","size":"\#(base)x\#(base)","scale":"\#(scale)x","filename":"\#(name)"}"#)
    }
}
try! #"{"images":[\#(entries.joined(separator: ","))],"info":{"version":1,"author":"xcode"}}"#.write(to: dir.appending(path: "Contents.json"), atomically: true, encoding: .utf8)

// iPhone: drawn without an alpha channel, which App Store Connect refuses.
let flat = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: flat, flipped: false)
icon(fullBleed: true).draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
NSGraphicsContext.current = nil
try! NSBitmapImageRep(cgImage: flat.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(filePath: "HashtagMobile/Assets.xcassets/AppIcon.appiconset/icon.png"))
print("icon written")
