import AppKit

enum LogoGeometry {
    static let canvas: CGFloat = 512
    static let borderWidth: CGFloat = 14
    static let cornerRadius: CGFloat = 105
    static let strokeWidth: CGFloat = 52
    static let ink = NSColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1)

    static func letter() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 156, y: 130))
        p.line(to: NSPoint(x: 156, y: 280))
        p.curve(to: NSPoint(x: 256, y: 380), controlPoint1: NSPoint(x: 156, y: 335.2), controlPoint2: NSPoint(x: 200.8, y: 380))
        p.curve(to: NSPoint(x: 356, y: 280), controlPoint1: NSPoint(x: 311.2, y: 380), controlPoint2: NSPoint(x: 356, y: 335.2))
        p.line(to: NSPoint(x: 356, y: 130))
        p.lineWidth = strokeWidth
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        return p
    }
}

func logoImage(size: CGFloat = 512) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
        let g = LogoGeometry.self
        let scale = NSAffineTransform()
        scale.scaleX(by: rect.width / g.canvas, yBy: rect.height / g.canvas)
        scale.concat()

        let inset = g.borderWidth / 2
        let tile = NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: g.canvas - g.borderWidth, height: g.canvas - g.borderWidth),
                                xRadius: g.cornerRadius, yRadius: g.cornerRadius)
        NSColor.white.setFill()
        tile.fill()
        g.ink.setStroke()
        tile.lineWidth = g.borderWidth
        tile.stroke()
        g.letter().stroke()
        return true
    }
}

func pngData(_ image: NSImage, pixels: Int) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}
