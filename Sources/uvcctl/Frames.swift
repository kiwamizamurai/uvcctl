import ArgumentParser
import AVFoundation
import AppKit
import CoreImage

enum ImageFormat: String {
    case jpg, png
    var mime: String { self == .jpg ? "image/jpeg" : "image/png" }
}

func requestCameraAccess() throws {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
        return
    case .notDetermined:
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        AVCaptureDevice.requestAccess(for: .video) { granted = $0; sem.signal() }
        sem.wait()
        if !granted { throw CLIError("camera access was denied") }
    default:
        throw CLIError("camera access is denied; allow your terminal in System Settings > Privacy & Security > Camera")
    }
}

func dimensionsForSize(_ size: String) throws -> (Int32, Int32)? {
    switch size {
    case "480": return (640, 480)
    case "720": return (1280, 720)
    case "1080": return (1920, 1080)
    case "2160", "4k": return (3840, 2160)
    case "high": return nil
    default: throw ValidationError("--size must be one of 480, 720, 1080, 2160, high")
    }
}

func findAVDevice(spec: String?, uvc: UVCCamera?) throws -> AVCaptureDevice {
    let discovery = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified)
    let byName = spec.flatMap { Int($0) == nil && !$0.contains(":") ? $0 : nil }
    let want = byName ?? uvc?.usb.name
    if let want, let d = discovery.devices.first(where: { $0.localizedName.localizedCaseInsensitiveContains(want) }) { return d }
    guard let d = discovery.devices.first else { throw CLIError("no video device found") }
    return d
}

final class FrameHub: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let device: AVCaptureDevice
    let session = AVCaptureSession()
    let context = CIContext()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "uvcctl.frames", qos: .userInitiated)
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var count = 0
    private var times: [CFTimeInterval] = []
    private var size = CGSize.zero

    private let sizeName: String

    var onDisconnect: (() -> Void)? {
        didSet { watcher = onDisconnect.map { handler in DisconnectWatcher.forDevice(device, session: session, handler: handler) } }
    }
    private var watcher: DisconnectWatcher?

    init(device: AVCaptureDevice, size: String) throws {
        self.device = device
        self.sizeName = size
        _ = try dimensionsForSize(size)
        super.init()
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        guard session.canAddInput(input) else { throw CLIError("cannot attach the camera input") }
        session.addInput(input)
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CLIError("cannot attach the frame output") }
        session.addOutput(output)
        session.commitConfiguration()
    }

    func applyFormat() throws {
        guard let (w, h) = try dimensionsForSize(sizeName) else { return }
        let candidates = device.formats.filter {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return d.width == w && d.height == h
        }
        let best = candidates.max { a, b in
            (a.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0) < (b.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
        }
        guard let format = best else { throw CLIError("the camera has no \(w)x\(h) mode (run `uvcctl doctor` to list modes)") }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        let ranges = format.videoSupportedFrameRateRanges
        if let r = ranges.first(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 29.9 }) {
            device.activeVideoMinFrameDuration = r.maxFrameRate > 30.5 ? CMTime(value: 1, timescale: 30) : r.minFrameDuration
        } else if let r = ranges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) {
            device.activeVideoMinFrameDuration = r.minFrameDuration
        }
    }

    func start() throws {
        guard !session.isRunning else { return }
        session.startRunning()
        try applyFormat()
    }
    func stop() { if session.isRunning { session.stopRunning() } }

    var frameCount: Int { lock.lock(); defer { lock.unlock() }; return count }
    var dimensions: CGSize { lock.lock(); defer { lock.unlock() }; return size }

    var fps: Double {
        lock.lock(); defer { lock.unlock() }
        let now = CACurrentMediaTime()
        let recent = times.filter { now - $0 <= 1.0 }
        guard recent.count >= 2, let first = recent.first, let last = recent.last, last > first else { return 0 }
        return Double(recent.count - 1) / (last - first)
    }

    func latestFrame() -> CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latest }

    func waitForFrame(skipping skip: Int, timeout: TimeInterval) -> CVPixelBuffer? {
        let startCount = frameCount
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if frameCount >= startCount + skip + 1, let f = latestFrame() { return f }
            usleep(20_000)
        }
        return latestFrame()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        latest = pb
        count += 1
        size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        let now = CACurrentMediaTime()
        times.append(now)
        if times.count > 120 { times.removeFirst(times.count - 120) }
        lock.unlock()
    }

    func image(_ pb: CVPixelBuffer, maxWidth: Int?) -> CIImage {
        var img = CIImage(cvPixelBuffer: pb)
        if let w = maxWidth, CGFloat(w) < img.extent.width {
            let s = CGFloat(w) / img.extent.width
            img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }
        return img
    }

    func encode(_ pb: CVPixelBuffer, format: ImageFormat = .jpg, quality: Double = 0.85, maxWidth: Int? = nil) -> Data? {
        let img = image(pb, maxWidth: maxWidth)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        switch format {
        case .jpg:
            let key = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            return context.jpegRepresentation(of: img, colorSpace: cs, options: [key: quality])
        case .png:
            return context.pngRepresentation(of: img, format: .RGBA8, colorSpace: cs, options: [:])
        }
    }
}

func makeHub(spec: String?, size: String) throws -> (FrameHub, UVCCamera?) {
    try requestCameraAccess()
    let cams = cameras()
    let uvc: UVCCamera? = spec == nil ? cams.first : pickOrNil(cams, spec!)
    let dev = try findAVDevice(spec: spec, uvc: uvc)
    let hub = try FrameHub(device: dev, size: size)
    hub.onDisconnect = {
        note("the camera was disconnected")
        exit(1)
    }
    return (hub, uvc)
}

func timestampName(ext: String) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss"
    return "uvcctl-\(f.string(from: Date())).\(ext)"
}

func parseDuration(_ s: String) -> TimeInterval? {
    let t = s.trimmingCharacters(in: .whitespaces).lowercased()
    if t.hasSuffix("ms"), let v = Double(t.dropLast(2)) { return v / 1000 }
    if t.hasSuffix("s"), let v = Double(t.dropLast()) { return v }
    if t.hasSuffix("m"), let v = Double(t.dropLast()) { return v * 60 }
    return Double(t)
}
