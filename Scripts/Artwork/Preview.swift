import AppKit

/// Render the packaged icon through macOS's workspace icon service and draw
/// the production template paths at menu size. Never launch the audio app.
@main
struct Preview {
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let path = root.appendingPathComponent("build/MicRouter.app").path
        let icon = NSWorkspace.shared.icon(forFile: path)
        let cases = SplitSymbol.allCases
        let titles = ["Ready", "Roblox", "Discord", "Custom", "Multiple", "Muted", "Off"]
        let badges = Array(repeating: "", count: cases.count)
        let width = 720, height = 350
        for scale in [1, 2] {
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale,
                pixelsHigh: height * scale, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = NSSize(width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
            NSGraphicsContext.current = graphics
            func label(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false) {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                                                          .foregroundColor: NSColor(white: 0.15, alpha: 1)]
                let text = string as NSString
                text.draw(at: NSPoint(x: x - text.size(withAttributes: attrs).width / 2, y: y), withAttributes: attrs)
            }
            NSColor(white: 0.95, alpha: 1).setFill()
            NSRect(origin: .zero, size: bitmap.size).fill()
            for (size, x) in zip([160, 64, 32, 16], [110, 275, 365, 430]) {
                icon.draw(in: NSRect(x: x - size / 2, y: 253 - size / 2, width: size, height: size))
            }
            label("MicRouter", x: 570, y: 251, size: 26, bold: true)
            label("White on graphite", x: 570, y: 228, size: 14)
            for y in [97, 33] {
                let dark = y == 33
                NSColor(white: dark ? 0.13 : 1, alpha: 1).setFill()
                NSBezierPath(roundedRect: NSRect(x: 24, y: y, width: 672, height: 44), xRadius: 12, yRadius: 12).fill()
                for (index, symbol) in cases.enumerated() {
                    let center = CGFloat(72 + 96 * index)
                    let x = center - (badges[index].isEmpty ? 9 : 19)
                    if !dark { label(titles[index], x: center, y: 148, size: 13, bold: true) }
                    let image = symbol.image(description: titles[index])
                    precondition(image.isTemplate && image.accessibilityDescription == titles[index])
                    let frame = NSRect(x: x, y: CGFloat(y + 13), width: 18, height: 18)
                    let ctx = graphics.cgContext
                    ctx.saveGState()
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    image.draw(in: frame)
                    ctx.setBlendMode(.sourceIn)
                    ctx.setFillColor((dark ? NSColor.white : NSColor.black).cgColor)
                    ctx.fill(frame)
                    ctx.endTransparencyLayer()
                    ctx.restoreGState()
                    label(badges[index], x: x + 30, y: CGFloat(y + 13), size: 14)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: root.appendingPathComponent("build/MicRouter-preview-\(scale)x.png"))
        }
    }
}
