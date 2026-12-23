// Draws the README's header and install pictures from the app's own pictures, icon and installer background.
// Usage: swift scripts/make-readme-images.swift <snapshots folder> <installer background.png> <AppIcon.icns> <output folder>
import AppKit

let a = CommandLine.arguments
let (shots, background, iconFile, out) = (URL(filePath: a[1]), a[2], a[3], URL(filePath: a[4]))
let icon = NSImage(contentsOfFile: iconFile)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// Draws at twice the size, with the origin at the top left.
func save(_ name: String, _ size: NSSize, _ draw: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let base = NSGraphicsContext(bitmapImageRep: rep)!
    base.cgContext.translateBy(x: 0, y: size.height)
    base.cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: base.cgContext, flipped: true)
    NSGraphicsContext.current!.imageInterpolation = .high
    draw()
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appending(path: name + ".png"))
}

func place(_ image: NSImage, _ r: NSRect) { image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }

func shadowed(_ alpha: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    s.shadowColor = .black.withAlphaComponent(alpha)
    s.shadowBlurRadius = 60
    s.shadowOffset = NSSize(width: 0, height: -24)
    s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func text(_ s: String, _ font: NSFont, _ c: NSColor, center x: CGFloat, y: CGFloat) {
    let at: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: c]
    (s as NSString).draw(at: NSPoint(x: x - (s as NSString).size(withAttributes: at).width / 2, y: y), withAttributes: at)
}

save("icon", NSSize(width: 128, height: 128)) { place(icon, NSRect(x: 0, y: 0, width: 128, height: 128)) }

for dark in [false, true] {
    let mode = dark ? "dark" : "light"
    let size = NSSize(width: 1200, height: 700), full = NSRect(origin: .zero, size: size)
    save("header-\(mode)", size) {
        NSBezierPath(roundedRect: full, xRadius: 24, yRadius: 24).addClip()
        NSGradient(starting: color(dark ? 0x1B1830 : 0xE9E5FF), ending: color(dark ? 0x10221F : 0xDDF5EC))!.draw(in: full, angle: 30)
        let page = NSImage(contentsOf: shots.appending(path: "settings-accounts-\(mode).png"))!
        let menu = NSImage(contentsOf: shots.appending(path: "popover-\(mode).png"))!
        let w = 720.0, h = w * page.size.height / page.size.width
        shadowed(dark ? 0.6 : 0.22) { place(page, NSRect(x: 60, y: 64, width: w, height: h)) }
        let mw = 420.0, mh = mw * menu.size.height / menu.size.width
        shadowed(dark ? 0.7 : 0.3) { place(menu, NSRect(x: 720, y: 60, width: mw, height: mh)) }
    }
}

// The installer window: its real background, and the icons where scripts/make-dmg-layout.py puts them.
let window = NSSize(width: 660, height: 448), margin = 40.0
save("install", NSSize(width: window.width + margin * 2, height: window.height + margin * 2)) {
    let r = NSRect(x: margin, y: margin - 8, width: window.width, height: window.height)
    let shape = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
    shadowed(0.3) { color(0xF6F6F6).setFill(); shape.fill() }
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    let canvas = NSImage(contentsOfFile: background)!
    place(canvas, NSRect(x: r.minX, y: r.minY + 28, width: 1280, height: 800))
    color(0xF6F6F6).setFill()
    NSRect(x: r.minX, y: r.minY, width: r.width, height: 28).fill()
    for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        color(c).setFill()
        NSBezierPath(ovalIn: NSRect(x: r.minX + 10 + Double(i) * 20, y: r.minY + 8, width: 12, height: 12)).fill()
    }
    text("Claude Switcher", .systemFont(ofSize: 13, weight: .semibold), color(0x3C3C3C), center: r.midX, y: r.minY + 6)
    for (x, image, name) in [(180.0, icon, "Claude Switcher"), (480.0, NSWorkspace.shared.icon(forFile: "/Applications"), "Applications")] {
        image.size = NSSize(width: 512, height: 512)
        place(image, NSRect(x: r.minX + x - 56, y: r.minY + 28 + 232 - 56, width: 112, height: 112))
        text(name, .systemFont(ofSize: 13), color(0x1C1C1E), center: r.minX + x, y: r.minY + 28 + 232 + 62)
    }
    NSGraphicsContext.restoreGraphicsState()
}
