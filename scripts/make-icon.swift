// Renders the input-method menu icon: a monochrome rounded square holding a rhythmic
// cadence wave curve, matching the app icon at menu bar size.
// Usage: swift scripts/make-icon.swift Resources/InputIcon.pdf
//
// The page is 16 x 16 pt, the size macOS expects for an input source icon.
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "InputIcon.pdf"
var box = CGRect(x: 0, y: 0, width: 16, height: 16)

guard let context = CGContext(URL(fileURLWithPath: output) as CFURL, mediaBox: &box, nil) else {
    fatalError("cannot create PDF context at \(output)")
}
context.beginPDFPage(nil)
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

NSColor.black.setStroke()
let frame = NSBezierPath(roundedRect: box.insetBy(dx: 1.5, dy: 1.5), xRadius: 3.5, yRadius: 3.5)
frame.lineWidth = 1.05
frame.stroke()

// Smooth rhythmic cadence wave inside the rounded frame.
let wave = NSBezierPath()
wave.lineWidth = 1.35
wave.lineCapStyle = .round
wave.lineJoinStyle = .round

let minX: CGFloat = 3.4
let maxX: CGFloat = 12.6
let midY: CGFloat = 8.0
let steps = 48
for i in 0...steps {
    let t = CGFloat(i) / CGFloat(steps)
    let x = minX + (maxX - minX) * t
    // Windowed double-crest wave so ends taper cleanly to center.
    let envelope = sin(CGFloat.pi * t)
    let y = midY + sin(t * CGFloat.pi * 2.5 - CGFloat.pi * 0.25) * 3.1 * envelope
    let pt = NSPoint(x: x, y: y)
    if i == 0 { wave.move(to: pt) } else { wave.line(to: pt) }
}
wave.stroke()

// Subtle bilingual accent dots above/below the wave ends.
NSColor.black.setFill()
NSBezierPath(ovalIn: NSRect(x: 4.1, y: 10.7, width: 1.4, height: 1.4)).fill()
NSBezierPath(ovalIn: NSRect(x: 10.5, y: 3.9, width: 1.4, height: 1.4)).fill()

context.endPDFPage()
context.closePDF()
