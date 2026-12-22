import AppKit

// Render every macOS icon size from the same vector paths as the menu bar.
for side in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let pixels = side * factor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        let ctx = NSGraphicsContext.current!.cgContext
        let scale = CGFloat(pixels) / 1024
        ctx.scaleBy(x: scale, y: scale)
        let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
        let background = NSBezierPath(roundedRect: tile, xRadius: 201, yRadius: 201)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12*scale), blur: 20*scale, color: NSColor.black.withAlphaComponent(0.18).cgColor)
        NSColor(srgbRed: 0.951, green: 0.916, blue: 0.878, alpha: 1).setFill()
        background.fill()
        ctx.restoreGState()
        drawCaptureSymbol(in: tile, template: false)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = factor == 2 ? "@2x" : ""
        let path = "AppIcon.iconset/icon_\(side)x\(side)\(suffix).png"
        let data = rep.representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: path))
        if pixels == 1024 { try data.write(to: URL(fileURLWithPath: "AppIcon.png")) }
    }
}
