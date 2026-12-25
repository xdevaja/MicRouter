import AppKit

// Draw the approved 100-unit Split design on the standard 824 px macOS tile.
let output = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
let context = NSGraphicsContext.current!.cgContext
context.translateBy(x: 100, y: 100)
context.scaleBy(x: 8.24, y: 8.24)
let tile = NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                        xRadius: 23, yRadius: 23)
let top = NSColor(srgbRed: 48/255, green: 52/255, blue: 56/255, alpha: 1)
let bottom = NSColor(srgbRed: 21/255, green: 23/255, blue: 25/255, alpha: 1)
NSGradient(starting: top, ending: bottom)!.draw(in: tile, angle: 270)
context.setFillColor(NSColor.white.cgColor)
context.setStrokeColor(NSColor.white.cgColor)
context.setLineWidth(7.5)
context.setLineCap(.round)
for side: CGFloat in [25, 75] {
    context.move(to: CGPoint(x: 50, y: 25))
    context.addLine(to: CGPoint(x: 50, y: 38))
    context.addCurve(to: CGPoint(x: side, y: 74), control1: CGPoint(x: 50, y: 59),
                     control2: CGPoint(x: side, y: 53))
    context.strokePath()
    context.fillEllipse(in: CGRect(x: side - 8.5, y: 65.5, width: 17, height: 17))
}
context.fillEllipse(in: CGRect(x: 41.5, y: 16.5, width: 17, height: 17))
NSGraphicsContext.restoreGraphicsState()
try output.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
