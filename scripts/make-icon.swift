// Draws the app icon. Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let out = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()
    color(0x26215C).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
    // Two usage rings, one per account.
    for (x, hex, end) in [(400.0, 0xAFA9EC, 250.0), (624.0, 0x5DCAA5, 130.0)] {
        let c = NSPoint(x: x, y: 512)
        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: 176, startAngle: 0, endAngle: 360)
        track.lineWidth = 62
        color(0x3C3489).setStroke()
        track.stroke()
        let arc = NSBezierPath()
        arc.appendArc(withCenter: c, radius: 176, startAngle: 90, endAngle: 90 - end, clockwise: true)
        arc.lineWidth = 62
        arc.lineCapStyle = .round
        color(hex).setStroke()
        arc.stroke()
    }
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appending(path: "icon_\(size)x\(size)@2x.png"))
}
