import AppKit

/// AppKit template images adapt to the menu bar behind them. Draw in points
/// with the origin at bottom left so the same paths work on Retina displays.
enum SplitSymbol: CaseIterable {
    case ready, left, right, custom, multiple, muted, off

    func image(description: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { context.endTransparencyLayer() }
            context.setLineCap(.round)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setFillColor(NSColor.black.cgColor)
            context.setLineWidth(1.8)
            if self == .off {
                context.addArc(center: CGPoint(x: 9, y: 8), radius: 6.2,
                               startAngle: .pi * 0.72, endAngle: .pi * 2.28, clockwise: false)
                context.move(to: CGPoint(x: 9, y: 16))
                context.addLine(to: CGPoint(x: 9, y: 9))
                context.strokePath()
                return true
            }

            for x: CGFloat in [3.5, 14.5] {
                let selected = self == .multiple || self == .custom || (x < 9 ? self == .left : self == .right)
                context.setAlpha(!selected && (self == .left || self == .right) ? 0.38 : 1)
                context.setLineWidth(selected ? 2.3 : 1.7)
                context.move(to: CGPoint(x: 9, y: 5))
                context.addCurve(to: CGPoint(x: x, y: 12),
                                 control1: CGPoint(x: 9, y: 9.5),
                                 control2: CGPoint(x: x, y: 8))
                context.strokePath()
                if selected {
                    context.fillEllipse(in: CGRect(x: x - 2.85, y: 11.15, width: 5.7, height: 5.7))
                } else {
                    context.setLineWidth(1.4)
                    context.strokeEllipse(in: CGRect(x: x - 2, y: 12, width: 4, height: 4))
                }
            }
            context.setAlpha(1)
            context.fillEllipse(in: CGRect(x: 6.5, y: 1, width: 5, height: 5))
            if self == .multiple {
                // Connect both filled endpoints to distinguish multiple live
                // routes from the unconnected symbol for one custom route.
                context.setLineWidth(1.6)
                context.move(to: CGPoint(x: 3.5, y: 14))
                context.addLine(to: CGPoint(x: 14.5, y: 14))
                context.strokePath()
            }
            if self == .muted {
                for width: CGFloat in [4, 1.8] {
                    context.setBlendMode(width == 4 ? .clear : .normal)
                    context.setLineWidth(width)
                    context.move(to: CGPoint(x: 1.75, y: 16.25))
                    context.addLine(to: CGPoint(x: 16.25, y: 1.75))
                    context.strokePath()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
