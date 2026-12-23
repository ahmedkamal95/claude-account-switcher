// Draws the installer window's background. Usage: swift scripts/make-dmg-background.swift <output folder>
// The icon centres here must match the positions in make-dmg-layout.py.
import AppKit

let out = URL(filePath: CommandLine.arguments[1])
let size = NSSize(width: 660, height: 420)
// Larger than the window, so nothing white shows when Finder opens it wider or as a tab.
let canvas = NSSize(width: 1280, height: 800)
let icons = [NSPoint(x: 180, y: 232), NSPoint(x: 480, y: 232)]

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func text(_ s: String, _ font: NSFont, _ c: NSColor, y: CGFloat) {
    let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: c]
    let w = (s as NSString).size(withAttributes: a).width
    (s as NSString).draw(at: NSPoint(x: (size.width - w) / 2, y: y), withAttributes: a)
}

func glow(_ c: NSColor, at p: NSPoint, radius: CGFloat) {
    NSGradient(starting: c, ending: c.withAlphaComponent(0))!.draw(fromCenter: p, radius: 0, toCenter: p, radius: radius, options: [])
}

func draw(scale: Int) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width) * scale, pixelsHigh: Int(canvas.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = canvas
    // Top-left origin, the same as Finder's icon positions.
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    g.cgContext.translateBy(x: 0, y: canvas.height)
    g.cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)

    color(0x6A60DA).setFill()
    NSRect(origin: .zero, size: canvas).fill()
    glow(color(0x3A2F9E, 0.85), at: NSPoint(x: 330, y: -60), radius: 330)
    glow(color(0x1D9E75, 0.45), at: NSPoint(x: 690, y: 450), radius: 230)
    glow(color(0xB65FD8, 0.40), at: NSPoint(x: -30, y: 450), radius: 230)

    text("Install Claude Switcher", .systemFont(ofSize: 25, weight: .bold), .white, y: 42)
    text("Drag the app onto the Applications folder", .systemFont(ofSize: 14, weight: .medium), color(0xFFFFFF, 0.88), y: 78)

    for p in icons {
        let tile = NSBezierPath(roundedRect: NSRect(x: p.x - 92, y: p.y - 86, width: 184, height: 190), xRadius: 28, yRadius: 28)
        // Finder writes the names in black over a picture, even in dark mode, so keep the panels light.
        color(0xFFFFFF, 0.34).setFill()
        tile.fill()
        color(0xFFFFFF, 0.45).setStroke()
        tile.lineWidth = 1
        tile.stroke()
    }

    // Three chevrons that brighten toward Applications.
    for (i, alpha) in [0.35, 0.65, 1.0].enumerated() {
        let x = 311 + CGFloat(i) * 15, y = icons[0].y + 9
        let c = NSBezierPath()
        c.move(to: NSPoint(x: x, y: y - 12))
        c.line(to: NSPoint(x: x + 11, y: y))
        c.line(to: NSPoint(x: x, y: y + 12))
        c.lineWidth = 4.5
        c.lineCapStyle = .round
        c.lineJoinStyle = .round
        color(0xFFFFFF, alpha).setStroke()
        c.stroke()
    }
    text("Then open it from Applications. It lives in your menu bar.", .systemFont(ofSize: 12), color(0xFFFFFF, 0.88), y: 370)
    try rep.representation(using: .png, properties: [:])!.write(to: out.appending(path: scale == 1 ? "background.png" : "background@2x.png"))
}

try draw(scale: 1)
try draw(scale: 2)
