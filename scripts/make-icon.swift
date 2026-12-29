// Draws the app icon and writes an .iconset folder.
// Usage: swift scripts/make-icon.swift <out.iconset>   (then: iconutil -c icns <out.iconset>)
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

// One phone, centered at the origin of the current transform.
func phone(_ size: NSSize, body: NSColor, screen: NSGradient) {
    let r = NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -10 * scale)
    shadow.set()
    body.setFill()
    NSBezierPath(roundedRect: r, xRadius: 56, yRadius: 56).fill()
    NSGraphicsContext.restoreGraphicsState()
    screen.draw(in: NSBezierPath(roundedRect: r.insetBy(dx: 20, dy: 20), xRadius: 38, yRadius: 38), angle: -90)
}

func tilted(x: CGFloat, y: CGFloat, degrees: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform()
    t.translateX(by: x, yBy: y)
    t.rotate(byDegrees: degrees)
    t.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

var scale: CGFloat = 1   // shadows ignore the transform, so they are scaled by hand

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    scale = CGFloat(px) / 1024
    let t = NSAffineTransform(); t.scale(by: scale); t.concat()

    // macOS icon grid: 824 pt tile on a 1024 pt canvas.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0x3B82F6), ending: color(0x1E2A78))!.draw(in: tile, angle: -90)
    tile.addClip()

    let dim = NSGradient(starting: color(0xC7DBFF), ending: color(0x8FB2F5))!
    tilted(x: 318, y: 500, degrees: 12) { phone(NSSize(width: 240, height: 450), body: color(0x16204F), screen: dim) }
    tilted(x: 706, y: 500, degrees: -12) { phone(NSSize(width: 240, height: 450), body: color(0x16204F), screen: dim) }
    tilted(x: 512, y: 512, degrees: 0) {
        phone(NSSize(width: 310, height: 590), body: color(0x0B1230), screen: NSGradient(starting: .white, ending: color(0xE3ECFF))!)
        color(0x0B1230).setFill()
        NSBezierPath(roundedRect: NSRect(x: -42, y: 222, width: 84, height: 24), xRadius: 12, yRadius: 12).fill()
        let play = NSBezierPath()
        play.move(to: NSPoint(x: -52, y: 82)); play.line(to: NSPoint(x: -52, y: -82)); play.line(to: NSPoint(x: 84, y: 0)); play.close()
        play.lineJoinStyle = .round; play.lineWidth = 28
        color(0x2563EB).set(); play.fill(); play.stroke()
    }
    NSGraphicsContext.current?.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

for pt in [16, 32, 128, 256, 512] {
    try render(pt).write(to: out.appendingPathComponent("icon_\(pt)x\(pt).png"))
    try render(pt * 2).write(to: out.appendingPathComponent("icon_\(pt)x\(pt)@2x.png"))
}
