import CoreImage
import CoreVideo
import Foundation

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

func convexHull(_ pts: [(Double, Double)]) -> [(Double, Double)] {
    let p = pts.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
    guard p.count > 2 else { return p }
    func cross(_ o: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
        (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0)
    }
    var lower: [(Double, Double)] = []
    for q in p {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }
        lower.append(q)
    }
    var upper: [(Double, Double)] = []
    for q in p.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }
        upper.append(q)
    }
    return Array(lower.dropLast() + upper.dropLast())
}

func detectAnomalies(_ pb: CVPixelBuffer, sensitivity: Double? = nil) -> Overlay {
    let threshold = sensitivity ?? Double(ProcessInfo.processInfo.environment["UVCCTL_ANOMALY_SENSITIVITY"] ?? "") ?? 3
    let w = 256
    let source = CIImage(cvPixelBuffer: pb)
    let h = max(Int((Double(w) * source.extent.height / source.extent.width).rounded()), 1)
    var rgb = [UInt8](repeating: 0, count: w * h * 4)
    let extent = CGRect(x: 0, y: 0, width: w, height: h)
    let resized = source.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / source.extent.width, y: CGFloat(h) / source.extent.height))
    let scaled = resized.clampedToExtent().applyingGaussianBlur(sigma: 2.2).cropped(to: extent)
    var sharp = [UInt8](repeating: 0, count: w * h * 4)
    CIContext().render(resized.cropped(to: extent), toBitmap: &sharp, rowBytes: w * 4, bounds: extent, format: .BGRA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    CIContext().render(scaled, toBitmap: &rgb, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .BGRA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))

    let foreground = foregroundMask(rgb: rgb, width: w, height: h)
    let indices = (0..<(w * h)).filter { foreground[$0] }
    guard indices.count > w * h / 100 else { return Overlay() }
    let center = (median(indices.map { Double(rgb[$0 * 4 + 2]) }), median(indices.map { Double(rgb[$0 * 4 + 1]) }), median(indices.map { Double(rgb[$0 * 4]) }))
    let texture = localTexture(sharp, width: w, height: h)
    let textureMedian = median(indices.map { texture[$0] })
    var distance = [Double](repeating: 0, count: w * h)
    for i in indices {
        let dr = Double(rgb[i * 4 + 2]) - center.0, dg = Double(rgb[i * 4 + 1]) - center.1, db = Double(rgb[i * 4]) - center.2
        let colour = (dr * dr + dg * dg + db * db).squareRoot() / 255
        let rough = max(texture[i] - textureMedian, 0) / 255 * 3
        distance[i] = (colour * colour + rough * rough).squareRoot()
    }
    let values = indices.map { distance[$0] }
    let med = median(values)
    let mad = median(values.map { abs($0 - med) }) * 1.4826 + 0.02
    var abnormal = [Bool](repeating: false, count: w * h)
    var zscore = [Double](repeating: 0, count: w * h)
    for i in indices {
        zscore[i] = (distance[i] - med) / mad
        abnormal[i] = zscore[i] > threshold && distance[i] > 0.15
    }

    var out = Overlay()
    let minArea = max(w * h / 1200, 5)
    for blob in components(of: abnormal, width: w, height: h) where blob.count >= minArea {
        if let box = overlayBox(for: blob, width: w, height: h, label: "anomaly", color: "red",
                                score: min(blob.map { zscore[$0] }.reduce(0, +) / Double(blob.count) / 12, 0.99)) {
            out.boxes.append(box)
        }
    }
    var normal = foreground
    for i in 0..<(w * h) where abnormal[i] { normal[i] = false }
    for blob in components(of: normal, width: w, height: h) where blob.count >= minArea && blob.count <= w * h / 20 {
        if let box = overlayBox(for: blob, width: w, height: h, label: nil, color: "green", score: nil) { out.boxes.append(box) }
    }
    return out
}

func localTexture(_ rgb: [UInt8], width w: Int, height h: Int) -> [Double] {
    var luma = [Double](repeating: 0, count: w * h)
    for i in 0..<(w * h) { luma[i] = (Double(rgb[i * 4]) * 29 + Double(rgb[i * 4 + 1]) * 150 + Double(rgb[i * 4 + 2]) * 77) / 256 }
    var integral = [Double](repeating: 0, count: (w + 1) * (h + 1))
    var integral2 = integral
    for y in 0..<h {
        var row = 0.0, row2 = 0.0
        for x in 0..<w {
            row += luma[y * w + x]; row2 += luma[y * w + x] * luma[y * w + x]
            integral[(y + 1) * (w + 1) + x + 1] = integral[y * (w + 1) + x + 1] + row
            integral2[(y + 1) * (w + 1) + x + 1] = integral2[y * (w + 1) + x + 1] + row2
        }
    }
    func area(_ t: [Double], _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Double {
        t[y1 * (w + 1) + x1] - t[y0 * (w + 1) + x1] - t[y1 * (w + 1) + x0] + t[y0 * (w + 1) + x0]
    }
    let r = 3
    var out = [Double](repeating: 0, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            let x0 = max(x - r, 0), x1 = min(x + r + 1, w), y0 = max(y - r, 0), y1 = min(y + r + 1, h)
            let n = Double((x1 - x0) * (y1 - y0))
            let mean = area(integral, x0, y0, x1, y1) / n
            out[y * w + x] = max(area(integral2, x0, y0, x1, y1) / n - mean * mean, 0).squareRoot()
        }
    }
    return out
}

func foregroundMask(rgb: [UInt8], width w: Int, height h: Int, backgroundDistance: Double = 70) -> [Bool] {
    func luma(_ i: Int) -> Int { (Int(rgb[i * 4]) * 29 + Int(rgb[i * 4 + 1]) * 150 + Int(rgb[i * 4 + 2]) * 77) >> 8 }
    var histogram = [Int: Int]()
    for y in 0..<(h - 1) {
        for x in 0..<(w - 1) {
            let i = y * w + x
            guard abs(luma(i) - luma(i + 1)) + abs(luma(i) - luma(i + w)) <= 3 else { continue }
            let key = (Int(rgb[i * 4 + 2]) >> 4) << 8 | (Int(rgb[i * 4 + 1]) >> 4) << 4 | (Int(rgb[i * 4]) >> 4)
            histogram[key, default: 0] += 1
        }
    }
    if histogram.isEmpty {
        for i in 0..<(w * h) {
            let key = (Int(rgb[i * 4 + 2]) >> 4) << 8 | (Int(rgb[i * 4 + 1]) >> 4) << 4 | (Int(rgb[i * 4]) >> 4)
            histogram[key, default: 0] += 1
        }
    }
    guard let mode = histogram.max(by: { $0.value < $1.value })?.key else { return [Bool](repeating: false, count: w * h) }
    let bg = (Double((mode >> 8) & 15) * 16 + 8, Double((mode >> 4) & 15) * 16 + 8, Double(mode & 15) * 16 + 8)
    return (0..<(w * h)).map { i in
        let dr = Double(rgb[i * 4 + 2]) - bg.0, dg = Double(rgb[i * 4 + 1]) - bg.1, db = Double(rgb[i * 4]) - bg.2
        return (dr * dr + dg * dg + db * db).squareRoot() > backgroundDistance
    }
}

func components(of mask: [Bool], width w: Int, height h: Int) -> [[Int]] {
    var seen = [Bool](repeating: false, count: w * h)
    var result: [[Int]] = []
    for start in 0..<(w * h) where mask[start] && !seen[start] {
        var blob: [Int] = []
        var stack = [start]
        seen[start] = true
        while let i = stack.popLast() {
            blob.append(i)
            let x = i % w, y = i / w
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
                let j = ny * w + nx
                if mask[j] && !seen[j] { seen[j] = true; stack.append(j) }
            }
        }
        result.append(blob)
    }
    return result
}

func overlayBox(for blob: [Int], width w: Int, height h: Int, label: String?, color: String, score: Double?) -> OverlayBox? {
    let pts = blob.map { (Double($0 % w) / Double(w), Double($0 / w) / Double(h)) }
    let hull = convexHull(pts)
    guard hull.count >= 3 else { return nil }
    let xs = pts.map(\.0), ys = pts.map(\.1)
    var box = OverlayBox(x: xs.min()!, y: ys.min()!, w: xs.max()! - xs.min()! + 1 / Double(w), h: ys.max()! - ys.min()! + 1 / Double(h),
                         label: label, original: nil, score: score)
    box.polygon = hull.map { [$0.0, $0.1] }
    box.color = color
    return box
}
