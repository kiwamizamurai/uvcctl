import AVFoundation
import CoreVideo
import Foundation

final class VideoRecorder {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var started = false
    private var origin = CFAbsoluteTimeGetCurrent()
    private(set) var frames = 0
    let url: URL

    init(url: URL, width: Int, height: Int, bitrate: Int) throws {
        self.url = url
        try? FileManager.default.removeItem(at: url)
        let type: AVFileType = url.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        writer = try AVAssetWriter(outputURL: url, fileType: type)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: 30],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
    }

    func append(_ pb: CVPixelBuffer) {
        if !started {
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: .zero)
            origin = CFAbsoluteTimeGetCurrent()
            started = true
        }
        guard input.isReadyForMoreMediaData, writer.status == .writing else { return }
        let t = CMTime(seconds: CFAbsoluteTimeGetCurrent() - origin, preferredTimescale: 600)
        if adaptor.append(pb, withPresentationTime: t) { frames += 1 }
    }

    func finish() throws {
        guard started else { throw CLIError("no frames were recorded") }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw CLIError("could not finish the video: \(writer.error?.localizedDescription ?? "unknown error")") }
    }
}

func notificationScript(title: String, message: String) -> String {
    func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
    return "display notification \"\(esc(message))\" with title \"\(esc(title))\""
}

func notifyEvent(_ event: [String: Any]) {
    let boxes = event["boxes"] as? [[String: Any]] ?? []
    let labels = boxes.compactMap { $0["original"] as? String ?? $0["label"] as? String }
    let message = labels.isEmpty ? "Event" : Array(labels.prefix(3)).joined(separator: ", ")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", notificationScript(title: "uvcctl", message: message)]
    try? p.run()
}
