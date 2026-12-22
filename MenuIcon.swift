import AppKit

// The four corners and pointer share a 330-unit artboard, with y increasing downwards.
func drawCaptureSymbol(in rect: CGRect, template: Bool) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    defer { context.restoreGState() }
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: rect.width / 330, y: -rect.height / 330)
    let ink = template ? NSColor.black : NSColor(srgbRed: 0.189, green: 0.185, blue: 0.18, alpha: 1)
    ink.setFill()
    let thickness: CGFloat = template ? 21 : 16.5
    for x: CGFloat in [1, -1] {
        for y: CGFloat in [1, -1] {
            context.saveGState()
            context.translateBy(x: 165, y: 165)
            context.scaleBy(x: x, y: y)
            let arm = NSBezierPath(roundedRect: CGRect(x: 44.5, y: 93 - thickness/2, width: 56.5, height: thickness), xRadius: 3.5, yRadius: 3.5)
            arm.fill()
            NSBezierPath(roundedRect: CGRect(x: 92.75 - thickness/2, y: 47, width: thickness, height: 54.25), xRadius: 3.5, yRadius: 3.5).fill()
            context.restoreGState()
        }
    }
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 114, y: 98))
    arrow.line(to: CGPoint(x: 226, y: 173))
    arrow.line(to: CGPoint(x: 182.5, y: 184))
    arrow.line(to: CGPoint(x: 211, y: 219))
    arrow.curve(to: CGPoint(x: 210.5, y: 223), controlPoint1: CGPoint(x: 212, y: 220.5), controlPoint2: CGPoint(x: 212, y: 222))
    arrow.line(to: CGPoint(x: 201, y: 230.5))
    arrow.curve(to: CGPoint(x: 197, y: 230), controlPoint1: CGPoint(x: 199.4, y: 232), controlPoint2: CGPoint(x: 198, y: 231.5))
    arrow.line(to: CGPoint(x: 168, y: 195.5))
    arrow.line(to: CGPoint(x: 143.5, y: 222.5))
    arrow.close()
    arrow.fill()
    if !template {
        let fold = NSBezierPath()
        fold.move(to: CGPoint(x: 114, y: 98))
        fold.line(to: CGPoint(x: 226, y: 173))
        fold.line(to: CGPoint(x: 188.5, y: 182.5))
        fold.close()
        NSColor(srgbRed: 0.557, green: 0.553, blue: 0.55, alpha: 1).setFill()
        fold.fill()
    }
}

func menuIcon() -> NSImage {
    let icon = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { rect in
        drawCaptureSymbol(in: CGRect(x: rect.midX - 13, y: rect.midY - 13, width: 26, height: 26), template: true)
        return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    return icon
}
