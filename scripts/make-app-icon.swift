// Renders the Cadence app icon: a rhythmic teal-mint cadence pulse wave with two
// bilingual cadence dots over an emerald-teal to deep-slate squircle.
// Usage: swift scripts/make-app-icon.swift Resources/AppIcon.icns
//
// Draws every size of a macOS .iconset on Apple's icon grid (an 824 pt body on a 1024 pt canvas)
// and packs them with iconutil.
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

/// Draws the icon on a 1024 x 1024 canvas; the caller scales the context.
func drawIcon() {
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    // Soft drop shadow matching system icons.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor.black.setFill()
    squircle.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Emerald-teal to deep-slate gradient, lit from the top.
    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()
    NSGradient(colors: [
        NSColor(srgbRed: 0.08, green: 0.72, blue: 0.65, alpha: 1),
        NSColor(srgbRed: 0.06, green: 0.42, blue: 0.48, alpha: 1),
        NSColor(srgbRed: 0.06, green: 0.14, blue: 0.22, alpha: 1),
    ])!.draw(in: body, angle: -90)

    // Subtle radial glow behind the center wave.
    NSGradient(
        starting: NSColor(srgbRed: 0.45, green: 0.96, blue: 0.85, alpha: 0.22),
        ending: NSColor(srgbRed: 0.06, green: 0.20, blue: 0.28, alpha: 0.0)
    )!.draw(fromCenter: NSPoint(x: 512, y: 540), radius: 20, toCenter: NSPoint(x: 512, y: 512), radius: 380, options: [])

    // Broad top glass sheen.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.24), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Thin light rim.
    NSColor.white.withAlphaComponent(0.30).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 3, dy: 3), xRadius: 182, yRadius: 182)
    rim.lineWidth = 6
    rim.stroke()

    // Secondary echo curve for depth.
    let echo = NSBezierPath()
    echo.lineWidth = 22
    echo.lineCapStyle = .round
    echo.lineJoinStyle = .round

    let wave = NSBezierPath()
    wave.lineWidth = 46
    wave.lineCapStyle = .round
    wave.lineJoinStyle = .round

    let minX: CGFloat = 228
    let maxX: CGFloat = 796
    let midY: CGFloat = 512
    let steps = 120
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let x = minX + (maxX - minX) * t
        let envelope = pow(sin(CGFloat.pi * t), 0.85)
        let primaryY = midY + sin(t * CGFloat.pi * 2.5 - CGFloat.pi * 0.25) * 195 * envelope
        let secondaryY = midY - sin(t * CGFloat.pi * 2.5 - CGFloat.pi * 0.25) * 125 * envelope
        if i == 0 {
            wave.move(to: NSPoint(x: x, y: primaryY))
            echo.move(to: NSPoint(x: x, y: secondaryY))
        } else {
            wave.line(to: NSPoint(x: x, y: primaryY))
            echo.line(to: NSPoint(x: x, y: secondaryY))
        }
    }

    NSColor(srgbRed: 0.65, green: 0.98, blue: 0.92, alpha: 0.28).setStroke()
    echo.stroke()

    NSGraphicsContext.saveGraphicsState()
    let waveShadow = NSShadow()
    waveShadow.shadowColor = NSColor(srgbRed: 0.02, green: 0.12, blue: 0.16, alpha: 0.45)
    waveShadow.shadowBlurRadius = 20
    waveShadow.shadowOffset = NSSize(width: 0, height: -10)
    waveShadow.set()
    NSColor.white.withAlphaComponent(0.96).setStroke()
    wave.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // Two luminous bilingual cadence dots balancing the curve.
    func drawDot(center: NSPoint, radius: CGFloat, color: NSColor) {
        let rect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let dot = NSBezierPath(ovalIn: rect)
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = NSColor(srgbRed: 0.02, green: 0.12, blue: 0.16, alpha: 0.4)
        glow.shadowBlurRadius = 14
        glow.shadowOffset = NSSize(width: 0, height: -6)
        glow.set()
        color.setFill()
        dot.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    drawDot(center: NSPoint(x: 274, y: 690), radius: 34, color: NSColor(srgbRed: 0.72, green: 0.99, blue: 0.92, alpha: 0.95))
    drawDot(center: NSPoint(x: 750, y: 334), radius: 34, color: NSColor(srgbRed: 0.98, green: 0.99, blue: 1.00, alpha: 0.95))
}

let sizes: [(name: String, pixels: Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
    ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024),
]
for (name, pixels) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let scale = CGFloat(pixels) / 1024
    NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!
        .write(to: iconset.appendingPathComponent("icon_\(name).png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output]
try! iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
