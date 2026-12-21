import AppKit
import CoreImage
import CoreVideo

func drawChip(_ text: String, at p: NSPoint, color: NSColor, textColor: NSColor, size: CGFloat = 13, maxWidth: CGFloat) {
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .semibold), .foregroundColor: textColor]
    let rect = (text as NSString).boundingRect(with: NSSize(width: maxWidth, height: 400), options: [.usesLineFragmentOrigin], attributes: a)
    let bg = NSRect(x: p.x, y: p.y, width: rect.width + 12, height: rect.height + 8)
    color.setFill()
    NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
    (text as NSString).draw(in: NSRect(x: p.x + 6, y: p.y + 4, width: maxWidth, height: rect.height), withAttributes: a)
}

func drawBoxes(_ boxes: [OverlayBox], in area: NSRect, chipSize: CGFloat = 13) {
    for b in boxes {
        let r = NSRect(x: area.minX + b.x * area.width, y: area.minY + b.y * area.height, width: b.w * area.width, height: b.h * area.height)
        let color = parseColor(b.color) ?? labelColor(b.label)
        let hasLabel = !(b.label ?? "").isEmpty
        if b.polygon.count >= 3 {
            let shape = NSBezierPath()
            for (i, p) in b.polygon.enumerated() {
                let pt = NSPoint(x: area.minX + p[0] * area.width, y: area.minY + p[1] * area.height)
                if i == 0 { shape.move(to: pt) } else { shape.line(to: pt) }
            }
            shape.close()
            color.withAlphaComponent(0.5).setFill()
            shape.fill()
            if !hasLabel {
                color.withAlphaComponent(0.9).setStroke()
                shape.lineWidth = 1.5
                shape.stroke()
                continue
            }
        }
        color.setStroke()
        let path = NSBezierPath(rect: r)
        path.lineWidth = max(2, chipSize / 4)
        path.stroke()
        var label = b.label ?? ""
        if let s = b.score, !label.isEmpty { label += String(format: " %.2f", s) }
        if !label.isEmpty {
            drawChip(label, at: NSPoint(x: r.minX, y: max(r.minY - chipSize * 2, area.minY)), color: color, textColor: .white, size: chipSize, maxWidth: max(r.width, 200))
        }
    }
}

func loadPixelBuffer(path: String, crop: CGRect? = nil) throws -> (CVPixelBuffer, Data) {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    guard var image = CIImage(data: data) else { throw CLIError("cannot read an image from \(path)") }
    if let crop {
        let flipped = CGRect(x: crop.minX, y: image.extent.height - crop.maxY, width: crop.width, height: crop.height)
        let area = flipped.intersection(image.extent)
        guard !area.isNull, area.width >= 8, area.height >= 8 else { throw CLIError("--crop is outside the image") }
        image = image.cropped(to: area)
    }
    let w = Int(image.extent.width), h = Int(image.extent.height)
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    guard let buffer = pb else { throw CLIError("cannot allocate a frame buffer") }
    CIContext().render(image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY)), to: buffer)
    return (buffer, try encodedPNG(buffer) ?? data)
}

func encodedPNG(_ pb: CVPixelBuffer) -> Data? {
    let image = CIImage(cvPixelBuffer: pb)
    return CIContext().pngRepresentation(of: image, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
}

func renderOverlay(_ overlay: Overlay, onto pb: CVPixelBuffer) -> Data? {
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
    let base = CIImage(cvPixelBuffer: pb)
    guard let cg = CIContext().createCGImage(base, from: base.extent) else { return nil }
    let chip = max(12, CGFloat(h) / 45)
    let image = NSImage(size: NSSize(width: w, height: h), flipped: true) { rect in
        NSGraphicsContext.current?.cgContext.saveGState()
        NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: rect.height)
        NSGraphicsContext.current?.cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current?.cgContext.draw(cg, in: rect)
        NSGraphicsContext.current?.cgContext.restoreGState()
        drawBoxes(overlay.boxes, in: rect, chipSize: chip)
        for t in overlay.text {
            drawChip(t.value, at: NSPoint(x: rect.width * 0.05, y: rect.height - chip * 3), color: NSColor.black.withAlphaComponent(0.7), textColor: .white, size: chip, maxWidth: rect.width * 0.9)
        }
        return true
    }
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}
