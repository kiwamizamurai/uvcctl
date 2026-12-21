import ArgumentParser
import AVFoundation
import CoreImage
import Foundation
import AppKit
import Vision

struct OverlayBox {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var label: String?
    var original: String?
    var score: Double?
    var polygon: [[Double]] = []
    var color: String?

    var json: [String: Any] {
        var d: [String: Any] = ["x": x, "y": y, "w": w, "h": h]
        if !polygon.isEmpty { d["polygon"] = polygon }
        if let color { d["color"] = color }
        if let label { d["label"] = label }
        if let original { d["original"] = original }
        if let score { d["score"] = score }
        return d
    }
}

struct OverlayText {
    var at: String
    var value: String
    var json: [String: Any] { ["at": at, "value": value] }
}

struct Overlay {
    var boxes: [OverlayBox] = []
    var text: [OverlayText] = []

    var isEmpty: Bool { boxes.isEmpty && text.isEmpty }
    var json: [String: Any] { ["boxes": boxes.map(\.json), "text": text.map(\.json)] }

    static func parse(_ data: Data, frame: CGSize) -> Overlay {
        let lastJSON = String(data: data, encoding: .utf8)?.split(whereSeparator: \.isNewline).reversed().lazy
            .compactMap { line -> Data? in
                let d = Data(line.utf8)
                return (try? JSONSerialization.jsonObject(with: d)) is [Any] || (try? JSONSerialization.jsonObject(with: d)) is [String: Any] ? d : nil
            }.first
        if (try? JSONSerialization.jsonObject(with: data)) == nil, let tail = lastJSON { return parse(tail, frame: frame) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.isEmpty ? Overlay() : Overlay(text: [OverlayText(at: "bottom", value: s)])
        }
        var out = Overlay()
        if let dict = obj as? [String: Any] {
            if dict["boxes"] != nil || dict["text"] != nil {
                out.boxes = detections(dict["boxes"], frame: frame)
                if let t = dict["text"] as? [[String: Any]] {
                    out.text = t.compactMap { item in
                        (item["value"] as? String).map { OverlayText(at: item["at"] as? String ?? "bottom", value: $0) }
                    }
                } else if let s = dict["text"] as? String {
                    out.text = [OverlayText(at: "bottom", value: s)]
                }
                return out
            }
            for key in ["detections", "predictions", "results", "objects"] where dict[key] != nil {
                out.boxes = detections(dict[key], frame: frame)
                return out
            }
            return out
        }
        out.boxes = detections(obj, frame: frame)
        return out
    }

    private static func numbers(_ v: Any?) -> [Double]? {
        guard let a = v as? [Any] else { return nil }
        let n = a.compactMap { ($0 as? NSNumber)?.doubleValue }
        return n.count == a.count ? n : nil
    }

    private static func polygon(_ d: [String: Any]) -> [[Double]] {
        for key in ["polygon", "segments", "segment", "points", "mask"] {
            guard let v = d[key] else { continue }
            if let m = v as? [String: Any], let xs = numbers(m["x"]), let ys = numbers(m["y"]), xs.count == ys.count {
                return zip(xs, ys).map { [$0, $1] }
            }
            if let pairs = v as? [[Any]] {
                let pts = pairs.compactMap { p -> [Double]? in
                    let n = p.compactMap { ($0 as? NSNumber)?.doubleValue }
                    return n.count == 2 ? n : nil
                }
                if pts.count >= 3 { return pts }
            }
            if let flat = numbers(v), flat.count >= 6, flat.count % 2 == 0 {
                return stride(from: 0, to: flat.count, by: 2).map { [flat[$0], flat[$0 + 1]] }
            }
        }
        return []
    }

    private static func detections(_ value: Any?, frame: CGSize) -> [OverlayBox] {
        guard let list = value as? [[String: Any]] else { return [] }
        var raw: [(Double, Double, Double, Double, String?, Double?, [[Double]], String?)] = []
        for d in list {
            var rect: (Double, Double, Double, Double)?
            let poly = polygon(d)
            if let b = d["box"] as? [String: Any], let x1 = (b["x1"] as? NSNumber)?.doubleValue, let y1 = (b["y1"] as? NSNumber)?.doubleValue,
               let x2 = (b["x2"] as? NSNumber)?.doubleValue, let y2 = (b["y2"] as? NSNumber)?.doubleValue {
                rect = (x1, y1, x2 - x1, y2 - y1)
            } else if let n = numbers(d["xyxy"]), n.count == 4 {
                rect = (n[0], n[1], n[2] - n[0], n[3] - n[1])
            } else if let n = numbers(d["bbox"]) ?? numbers(d["box"]), n.count == 4 {
                rect = (n[0], n[1], n[2], n[3])
            } else if let x = (d["x"] as? NSNumber)?.doubleValue, let y = (d["y"] as? NSNumber)?.doubleValue,
                      let w = ((d["w"] ?? d["width"]) as? NSNumber)?.doubleValue, let h = ((d["h"] ?? d["height"]) as? NSNumber)?.doubleValue {
                rect = d["class"] != nil && d["width"] != nil ? (x - w / 2, y - h / 2, w, h) : (x, y, w, h)
            } else if !poly.isEmpty {
                let xs = poly.map { $0[0] }, ys = poly.map { $0[1] }
                rect = (xs.min()!, ys.min()!, xs.max()! - xs.min()!, ys.max()! - ys.min()!)
            }
            guard let r = rect else { continue }
            let label = (d["label"] ?? d["name"] ?? d["class_name"] ?? d["class"]) .flatMap { "\($0)" }
            let score = ((d["score"] ?? d["confidence"] ?? d["conf"]) as? NSNumber)?.doubleValue
            raw.append((r.0, r.1, r.2, r.3, label, score, poly, d["color"] as? String))
        }
        let pixel = raw.contains { r in
            r.0 > 1.5 || r.1 > 1.5 || r.2 > 1.5 || r.3 > 1.5 || r.6.contains { $0[0] > 1.5 || $0[1] > 1.5 }
        }
        return raw.map { r in
            let sx = pixel && frame.width > 0 ? 1 / Double(frame.width) : 1
            let sy = pixel && frame.height > 0 ? 1 / Double(frame.height) : 1
            return OverlayBox(x: r.0 * sx, y: r.1 * sy, w: r.2 * sx, h: r.3 * sy, label: r.4, original: nil, score: r.5,
                              polygon: r.6.map { [$0[0] * sx, $0[1] * sy] }, color: r.7)
        }
    }
}

let labelPalette: [(Double, Double, Double)] = [
    (0.94, 0.33, 0.31), (0.51, 0.85, 0.25), (0.25, 0.60, 0.95), (0.98, 0.78, 0.18), (0.70, 0.40, 0.90),
    (0.15, 0.80, 0.75), (0.98, 0.55, 0.15), (0.95, 0.40, 0.70),
]

let namedColors: [String: NSColor] = [
    "red": NSColor(srgbRed: 0.94, green: 0.23, blue: 0.20, alpha: 1), "green": NSColor(srgbRed: 0.35, green: 0.85, blue: 0.25, alpha: 1),
    "blue": NSColor(srgbRed: 0.25, green: 0.50, blue: 0.95, alpha: 1), "yellow": NSColor(srgbRed: 0.98, green: 0.80, blue: 0.15, alpha: 1),
    "orange": NSColor(srgbRed: 0.98, green: 0.55, blue: 0.15, alpha: 1), "purple": NSColor(srgbRed: 0.65, green: 0.40, blue: 0.90, alpha: 1),
    "cyan": NSColor(srgbRed: 0.15, green: 0.80, blue: 0.80, alpha: 1), "pink": NSColor(srgbRed: 0.95, green: 0.40, blue: 0.70, alpha: 1),
    "white": .white, "black": .black,
]

func parseColor(_ s: String?) -> NSColor? {
    guard let s = s?.lowercased(), !s.isEmpty else { return nil }
    if let c = namedColors[s] { return c }
    let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
    guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

func labelColor(_ label: String?) -> NSColor {
    guard let label, !label.isEmpty else { return NSColor(srgbRed: 0.98, green: 0.78, blue: 0.18, alpha: 1) }
    var h: UInt64 = 1469598103934665603
    for b in label.lowercased().utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    let c = labelPalette[Int(h % UInt64(labelPalette.count))]
    return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
}

enum VisionKind: String, CaseIterable {
    case faces, humans, animals, text, classify, anomalies, masks, foreground, barcodes, hands, poses, documents, rectangles, saliency
}

func runVision(_ kind: VisionKind, _ pb: CVPixelBuffer) throws -> Overlay {
    let handler = VNImageRequestHandler(cvPixelBuffer: pb, options: [:])
    var out = Overlay()
    func box(_ r: CGRect, _ label: String?, _ score: Float?) -> OverlayBox {
        OverlayBox(x: r.minX, y: 1 - r.maxY, w: r.width, h: r.height, label: label, original: nil, score: score.map(Double.init))
    }
    func bounds(_ points: [CGPoint]) -> CGRect? {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let pad = 0.02
        return CGRect(x: max(minX - pad, 0), y: max(minY - pad, 0), width: min(maxX - minX + 2 * pad, 1), height: min(maxY - minY + 2 * pad, 1))
    }
    func instanceBoxes(_ observations: [VNInstanceMaskObservation], label: String) throws -> [OverlayBox] {
        var boxes: [OverlayBox] = []
        for o in observations {
            for index in o.allInstances {
                let mask = try o.generateScaledMaskForImage(forInstances: IndexSet(integer: index), from: handler)
                let contours = VNDetectContoursRequest()
                contours.contrastAdjustment = 1
                contours.detectsDarkOnLight = false
                try VNImageRequestHandler(cvPixelBuffer: mask, options: [:]).perform([contours])
                guard let top = contours.results?.first?.topLevelContours.max(by: { $0.pointCount < $1.pointCount }) else { continue }
                let simple = (try? top.polygonApproximation(epsilon: 0.004)) ?? top
                let pts = simple.normalizedPoints.map { [Double($0.x), 1 - Double($0.y)] }
                guard pts.count >= 3 else { continue }
                let xs = pts.map { $0[0] }, ys = pts.map { $0[1] }
                var b = OverlayBox(x: xs.min()!, y: ys.min()!, w: xs.max()! - xs.min()!, h: ys.max()! - ys.min()!, label: label, original: nil, score: nil)
                b.polygon = pts
                boxes.append(b)
            }
        }
        return boxes
    }
    switch kind {
    case .anomalies:
        out = detectAnomalies(pb)
    case .masks:
        let req = VNGeneratePersonInstanceMaskRequest()
        try handler.perform([req])
        out.boxes = try instanceBoxes(req.results ?? [], label: "person")
    case .foreground:
        let req = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([req])
        out.boxes = try instanceBoxes(req.results ?? [], label: "object")
    case .barcodes:
        let req = VNDetectBarcodesRequest()
        try handler.perform([req])
        out.boxes = (req.results ?? []).map { o in
            let payload = o.payloadStringValue ?? o.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")
            return box(o.boundingBox, payload, o.confidence)
        }
    case .hands:
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 4
        try handler.perform([req])
        out.boxes = (req.results ?? []).compactMap { o in
            guard let all = try? o.recognizedPoints(.all) else { return nil }
            let pts = all.values.filter { $0.confidence > 0.3 }.map(\.location)
            guard pts.count >= 5, let r = bounds(pts) else { return nil }
            let side = o.chirality == .left ? "left hand" : o.chirality == .right ? "right hand" : "hand"
            return box(r, side, o.confidence)
        }
    case .poses:
        let req = VNDetectHumanBodyPoseRequest()
        try handler.perform([req])
        out.boxes = (req.results ?? []).compactMap { o in
            guard let all = try? o.recognizedPoints(.all) else { return nil }
            let pts = all.values.filter { $0.confidence > 0.3 }.map(\.location)
            guard pts.count >= 4, let r = bounds(pts) else { return nil }
            return box(r, "pose", o.confidence)
        }
    case .documents:
        let req = VNDetectDocumentSegmentationRequest()
        try handler.perform([req])
        out.boxes = (req.results ?? []).map { box($0.boundingBox, "document", $0.confidence) }
    case .rectangles:
        let req = VNDetectRectanglesRequest()
        req.maximumObservations = 8
        req.minimumConfidence = 0.6
        req.minimumSize = 0.1
        try handler.perform([req])
        out.boxes = (req.results ?? []).map { box($0.boundingBox, "rectangle", $0.confidence) }
    case .saliency:
        let req = VNGenerateAttentionBasedSaliencyImageRequest()
        try handler.perform([req])
        out.boxes = (req.results?.first?.salientObjects ?? []).map { box($0.boundingBox, "salient", $0.confidence) }
    case .faces:
        let req = VNDetectFaceRectanglesRequest()
        try handler.perform([req])
        out.boxes = (req.results ?? []).map { box($0.boundingBox, "face", $0.confidence) }
    case .humans:
        let req = VNDetectHumanRectanglesRequest()
        req.upperBodyOnly = false
        try handler.perform([req])
        out.boxes = (req.results ?? []).map { box($0.boundingBox, "person", $0.confidence) }
    case .animals:
        let req = VNRecognizeAnimalsRequest()
        try handler.perform([req])
        out.boxes = (req.results ?? []).map { box($0.boundingBox, $0.labels.first?.identifier, $0.labels.first?.confidence) }
    case .text:
        let req = VNRecognizeTextRequest()
        let env = ProcessInfo.processInfo.environment
        req.recognitionLevel = env["UVCCTL_OCR_LEVEL"] == "fast" ? .fast : .accurate
        req.recognitionLanguages = (env["UVCCTL_OCR_LANGS"] ?? "en-US,ja-JP").split(separator: ",").map(String.init)
        req.usesLanguageCorrection = true
        try handler.perform([req])
        out.boxes = (req.results ?? []).compactMap { o in
            o.topCandidates(1).first.map { box(o.boundingBox, $0.string, $0.confidence) }
        }
    case .classify:
        let req = VNClassifyImageRequest()
        try handler.perform([req])
        let top = (req.results ?? []).filter { $0.confidence >= 0.15 }.sorted { $0.confidence > $1.confidence }.prefix(3)
        if !top.isEmpty {
            out.text = [OverlayText(at: "bottom", value: top.map { "\($0.identifier) \(String(format: "%.2f", $0.confidence))" }.joined(separator: "  "))]
        }
    }
    return out
}

func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

func runExec(_ command: String, jpeg: Data, frame: CGSize, timeout: TimeInterval) throws -> Overlay {
    signal(SIGPIPE, SIG_IGN)
    let path = NSTemporaryDirectory() + "uvcctl-\(getpid())-frame.jpg"
    try jpeg.write(to: URL(fileURLWithPath: path))
    let placeholder = command.contains("{frame}")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", command.replacingOccurrences(of: "{frame}", with: shellQuote(path))]
    var env = ProcessInfo.processInfo.environment
    env["UVCCTL_FRAME"] = path
    env["UVCCTL_FRAME_WIDTH"] = String(Int(frame.width))
    env["UVCCTL_FRAME_HEIGHT"] = String(Int(frame.height))
    p.environment = env
    let outPipe = Pipe()
    let inPipe = Pipe()
    p.standardOutput = outPipe
    p.standardInput = placeholder ? FileHandle.nullDevice : inPipe
    try p.run()
    if !placeholder {
        DispatchQueue.global().async {
            try? inPipe.fileHandleForWriting.write(contentsOf: jpeg)
            try? inPipe.fileHandleForWriting.close()
        }
    }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    killer.cancel()
    if p.terminationReason == .uncaughtSignal { throw CLIError("detector command timed out after \(Int(timeout))s") }
    guard p.terminationStatus == 0 else { throw CLIError("detector command exited with status \(p.terminationStatus)") }
    return Overlay.parse(data, frame: frame)
}

final class MotionDetector {
    private var previous: [UInt8]?
    let threshold: Double
    let context = CIContext()

    init(threshold: Double) { self.threshold = threshold }

    func analyze(_ pb: CVPixelBuffer) -> Overlay {
        let w = 64, h = 36
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let img = CIImage(cvPixelBuffer: pb)
        let scaled = img.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / img.extent.width, y: CGFloat(h) / img.extent.height))
        context.render(scaled, toBitmap: &buf, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        var luma = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let b = Int(buf[i * 4])
            let g = Int(buf[i * 4 + 1])
            let r = Int(buf[i * 4 + 2])
            let weighted: Int = b * 29 + g * 150 + r * 77
            luma[i] = UInt8(weighted >> 8)
        }
        defer { previous = luma }
        guard let prev = previous else { return Overlay() }
        var minX = w, minY = h, maxX = -1, maxY = -1, changed = 0
        for y in 0..<h {
            for x in 0..<w where abs(Int(luma[y * w + x]) - Int(prev[y * w + x])) > 24 {
                changed += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let ratio = Double(changed) / Double(w * h)
        guard ratio >= threshold, maxX >= 0 else { return Overlay() }
        let box = OverlayBox(x: Double(minX) / Double(w), y: Double(minY) / Double(h),
                             w: Double(maxX - minX + 1) / Double(w), h: Double(maxY - minY + 1) / Double(h),
                             label: "motion", original: nil, score: min(ratio * 4, 1))
        return Overlay(boxes: [box], text: [])
    }
}

enum DetectorSource {
    case vision(VisionKind)
    case exec(String)
    case live(LiveDetector)
    case motion(MotionDetector)

    static func parse(detect: String?, exec: String?, live: String? = nil, registered: [String: String] = [:], registeredLive: [String: String] = [:]) throws -> DetectorSource? {
        if let live { return .live(LiveDetector(command: live)) }
        if let exec { return .exec(exec) }
        guard let detect else { return nil }
        if let command = registeredLive[detect] { return .live(LiveDetector(command: command)) }
        if let command = registered[detect] { return .exec(command) }
        if detect == "motion" { return .motion(MotionDetector(threshold: 0.01)) }
        let name = detect.hasPrefix("vision:") ? String(detect.dropFirst(7)) : detect
        guard let k = VisionKind(rawValue: name) else {
            let known = VisionKind.allCases.map(\.rawValue) + ["motion"] + (Array(registered.keys) + Array(registeredLive.keys)).sorted()
            throw ValidationError("--detect must be one of \(known.joined(separator: ", "))")
        }
        return .vision(k)
    }
}

final class Analyzer {
    let hub: FrameHub
    let source: DetectorSource
    let interval: TimeInterval
    let timeout: TimeInterval
    var translator: CachedTranslator?
    var onResult: ((Overlay, TimeInterval, CGSize) -> Void)?
    var onError: ((String) -> Void)?
    private var running = false

    init(hub: FrameHub, source: DetectorSource, interval: TimeInterval, timeout: TimeInterval) {
        self.hub = hub
        self.source = source
        self.interval = interval
        self.timeout = timeout
    }

    func detect(_ pb: CVPixelBuffer) throws -> Overlay {
        let size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        switch source {
        case .vision(let k):
            return try runVision(k, pb)
        case .motion(let m):
            return m.analyze(pb)
        case .live(let detector):
            guard let jpeg = hub.encode(pb, format: .jpg, quality: 0.85, maxWidth: 1280) else { throw CLIError("could not encode the frame") }
            return try detector.detect(jpeg: jpeg, frame: size, timeout: timeout)
        case .exec(let cmd):
            guard let jpeg = hub.encode(pb, format: .jpg, quality: 0.9, maxWidth: 1920) else { throw CLIError("could not encode the frame") }
            return try runExec(cmd, jpeg: jpeg, frame: size, timeout: timeout)
        }
    }

    func needsTranslation(_ overlay: Overlay) -> Bool {
        translator != nil && overlay.boxes.contains { $0.label != nil }
    }

    func translated(_ overlay: Overlay) throws -> Overlay {
        guard let translator else { return overlay }
        var result = overlay
        let idx = result.boxes.indices.filter { result.boxes[$0].label != nil }
        guard !idx.isEmpty else { return result }
        let out = try translator.translate(idx.map { result.boxes[$0].label! })
        for (i, t) in zip(idx, out) {
            result.boxes[i].original = result.boxes[i].label
            result.boxes[i].label = t
        }
        return result
    }

    func analyze(_ pb: CVPixelBuffer) throws -> Overlay {
        try translated(try detect(pb))
    }

    func start() {
        running = true
        Thread.detachNewThread { [self] in
            while running {
                let t0 = Date()
                if let pb = hub.latestFrame() {
                    let size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
                    do {
                        let found = try detect(pb)
                        if needsTranslation(found) {
                            onResult?(found, Date().timeIntervalSince(t0), size)
                            do {
                                onResult?(try translated(found), Date().timeIntervalSince(t0), size)
                            } catch {
                                onError?("\(error)")
                            }
                        } else {
                            onResult?(found, Date().timeIntervalSince(t0), size)
                        }
                    } catch {
                        onError?("\(error)")
                    }
                }
                let rest = interval - Date().timeIntervalSince(t0)
                Thread.sleep(forTimeInterval: max(rest, 0.05))
            }
        }
    }

    func stop() { running = false }
}

final class Tracker {
    let camera: UVCCamera
    let label: String?
    let invertPan: Bool
    let invertTilt: Bool
    let gainDegrees: Double
    let deadband: Double

    init(camera: UVCCamera, label: String?, invertPan: Bool, invertTilt: Bool, gainDegrees: Double = 20, deadband: Double = 0.08) {
        self.camera = camera
        self.label = label
        self.invertPan = invertPan
        self.invertTilt = invertTilt
        self.gainDegrees = gainDegrees
        self.deadband = deadband
    }

    static func delta(error: Double, gainDegrees: Double, deadband: Double, step: Int) -> Int {
        guard abs(error) > deadband else { return 0 }
        let units = Int((error * gainDegrees * 3600).rounded())
        let snapped = (units / max(step, 1)) * max(step, 1)
        if snapped != 0 { return snapped }
        return error > 0 ? step : -step
    }

    func follow(_ overlay: Overlay) {
        let candidates = overlay.boxes.filter { b in
            guard let label else { return true }
            return (b.original ?? b.label ?? "").localizedCaseInsensitiveContains(label)
        }
        guard let target = candidates.max(by: { $0.w * $0.h < $1.w * $1.h }),
              let def = controlDef(named: "pan-tilt"), let unit = camera.unit(for: def),
              let cur = try? camera.read(.getCur, def, unit), cur.count == 2 else { return }
        let l = camera.limits(def, unit)
        let step = l.step?.first ?? 3600
        let ex = (target.x + target.w / 2) - 0.5
        let ey = (target.y + target.h / 2) - 0.5
        let dp = Tracker.delta(error: invertPan ? -ex : ex, gainDegrees: gainDegrees, deadband: deadband, step: step)
        let dt = Tracker.delta(error: invertTilt ? ey : -ey, gainDegrees: gainDegrees, deadband: deadband, step: step)
        guard dp != 0 || dt != 0 else { return }
        let p = min(max(cur[0] + dp, l.min?[0] ?? .min), l.max?[0] ?? .max)
        let t = min(max(cur[1] + dt, l.min?[1] ?? .min), l.max?[1] ?? .max)
        try? camera.write(def, unit, values: [p, t])
    }
}
