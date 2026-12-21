import AVFoundation
import XCTest
import CoreVideo
@testable import uvcctl

final class OverlayParseTests: XCTestCase {
    private let frame = CGSize(width: 1280, height: 720)

    private func parse(_ json: String) -> Overlay { Overlay.parse(Data(json.utf8), frame: frame) }

    func testNativeFormatIsKeptAsIs() {
        let o = parse(#"{"boxes":[{"x":0.1,"y":0.2,"w":0.3,"h":0.4,"label":"cat","score":0.9}],"text":[{"at":"top-left","value":"hi"}]}"#)
        XCTAssertEqual(o.boxes.count, 1)
        XCTAssertEqual(o.boxes[0].x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].label, "cat")
        XCTAssertEqual(o.boxes[0].score ?? 0, 0.9, accuracy: 1e-9)
        XCTAssertEqual(o.text, [OverlayText(at: "top-left", value: "hi")])
    }

    func testUltralyticsPixelBoxesAreNormalized() {
        let o = parse(#"[{"name":"person","class":0,"confidence":0.91,"box":{"x1":640,"y1":72,"x2":1280,"y2":432}}]"#)
        XCTAssertEqual(o.boxes.count, 1)
        let b = o.boxes[0]
        XCTAssertEqual(b.label, "person")
        XCTAssertEqual(b.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(b.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(b.w, 0.5, accuracy: 1e-9)
        XCTAssertEqual(b.h, 0.5, accuracy: 1e-9)
        XCTAssertEqual(b.score ?? 0, 0.91, accuracy: 1e-9)
    }

    func testCocoBboxUsesTopLeftWidthHeight() {
        let o = parse(#"{"predictions":[{"label":"cup","bbox":[128,144,256,288],"score":0.5}]}"#)
        XCTAssertEqual(o.boxes.count, 1)
        XCTAssertEqual(o.boxes[0].x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].w, 0.2, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].h, 0.4, accuracy: 1e-9)
    }

    func testXyxyArrayIsConverted() {
        let o = parse(#"{"detections":[{"class_name":"dog","xyxy":[0,0,640,360],"conf":0.7}]}"#)
        XCTAssertEqual(o.boxes[0].label, "dog")
        XCTAssertEqual(o.boxes[0].w, 0.5, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].h, 0.5, accuracy: 1e-9)
    }

    func testCenterBasedRoboflowStyle() {
        let o = parse(#"{"predictions":[{"x":640,"y":360,"width":128,"height":72,"class":"box","confidence":0.8}]}"#)
        XCTAssertEqual(o.boxes[0].x, 0.45, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].y, 0.45, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].w, 0.1, accuracy: 1e-9)
    }

    func testNormalizedCoordinatesAreNotRescaled() {
        let o = parse(#"[{"label":"a","bbox":[0.25,0.25,0.5,0.5]}]"#)
        XCTAssertEqual(o.boxes[0].x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].w, 0.5, accuracy: 1e-9)
    }

    func testPlainTextBecomesACaption() {
        let o = parse("  A desk with a mug.\n")
        XCTAssertEqual(o.boxes.count, 0)
        XCTAssertEqual(o.text, [OverlayText(at: "bottom", value: "A desk with a mug.")])
    }

    func testEmptyAndUnknownShapesYieldNothing() {
        XCTAssertTrue(parse("").isEmpty)
        XCTAssertTrue(parse("[]").isEmpty)
        XCTAssertTrue(parse(#"{"something":"else"}"#).isEmpty)
        XCTAssertTrue(parse(#"[{"no":"box"}]"#).isEmpty)
    }

    func testTextOnlyStringField() {
        let o = parse(#"{"text":"caption"}"#)
        XCTAssertEqual(o.text.first?.value, "caption")
    }

    func testJSONRoundTrip() {
        let o = Overlay(boxes: [OverlayBox(x: 0.1, y: 0.2, w: 0.3, h: 0.4, label: "x", original: "y", score: 0.5)],
                        text: [OverlayText(at: "bottom", value: "v")])
        let data = try! JSONSerialization.data(withJSONObject: o.json)
        let back = Overlay.parse(data, frame: frame)
        XCTAssertEqual(back.boxes.first?.label, "x")
        XCTAssertEqual(back.text, o.text)
    }
}

extension OverlayText: Equatable {
    public static func == (a: OverlayText, b: OverlayText) -> Bool { a.at == b.at && a.value == b.value }
}

final class DetectorSourceTests: XCTestCase {
    func testParsesBuiltInDetectors() throws {
        for k in VisionKind.allCases {
            guard case .vision(let parsed)? = try DetectorSource.parse(detect: k.rawValue, exec: nil) else { return XCTFail(k.rawValue) }
            XCTAssertEqual(parsed, k)
        }
        guard case .vision(.text)? = try DetectorSource.parse(detect: "vision:text", exec: nil) else { return XCTFail() }
        guard case .motion? = try DetectorSource.parse(detect: "motion", exec: nil) else { return XCTFail() }
    }

    func testExecWinsAndNilWhenNothingGiven() throws {
        guard case .exec("cmd")? = try DetectorSource.parse(detect: "faces", exec: "cmd") else { return XCTFail() }
        XCTAssertNil(try DetectorSource.parse(detect: nil, exec: nil))
    }

    func testUnknownDetectorIsRejected() {
        XCTAssertThrowsError(try DetectorSource.parse(detect: "unicorns", exec: nil))
    }
}

final class TrackerTests: XCTestCase {
    func testInsideDeadbandDoesNotMove() {
        XCTAssertEqual(Tracker.delta(error: 0.05, gainDegrees: 20, deadband: 0.08, step: 3600), 0)
        XCTAssertEqual(Tracker.delta(error: -0.08, gainDegrees: 20, deadband: 0.08, step: 3600), 0)
    }

    func testMovesTowardsTheErrorInWholeSteps() {
        XCTAssertEqual(Tracker.delta(error: 0.3, gainDegrees: 20, deadband: 0.08, step: 3600), 6 * 3600)
        XCTAssertEqual(Tracker.delta(error: -0.3, gainDegrees: 20, deadband: 0.08, step: 3600), -6 * 3600)
    }

    func testAlwaysMovesAtLeastOneStepOutsideTheDeadband() {
        XCTAssertEqual(Tracker.delta(error: 0.09, gainDegrees: 5, deadband: 0.08, step: 3600), 3600)
        XCTAssertEqual(Tracker.delta(error: -0.09, gainDegrees: 5, deadband: 0.08, step: 3600), -3600)
    }

    func testDeltasAreMultiplesOfTheStep() {
        for e in stride(from: -0.5, through: 0.5, by: 0.037) {
            XCTAssertEqual(Tracker.delta(error: e, gainDegrees: 20, deadband: 0.08, step: 3600) % 3600, 0)
        }
    }
}

func makePixelBuffer(width: Int, height: Int, luma: (Int, Int) -> UInt8) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    let buffer = pb!
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<height {
        for x in 0..<width {
            let v = luma(x, y)
            let p = base + y * stride + x * 4
            p[0] = v; p[1] = v; p[2] = v; p[3] = 255
        }
    }
    return buffer
}

final class MotionDetectorTests: XCTestCase {
    private func frame(square: Bool) -> CVPixelBuffer {
        makePixelBuffer(width: 320, height: 180) { x, y in
            square && x >= 160 && x < 240 && y >= 45 && y < 90 ? 255 : 20
        }
    }

    func testFirstFrameHasNothingToCompareWith() {
        XCTAssertTrue(MotionDetector(threshold: 0.01).analyze(frame(square: false)).isEmpty)
    }

    func testStaticSceneReportsNoMotion() {
        let d = MotionDetector(threshold: 0.01)
        _ = d.analyze(frame(square: false))
        XCTAssertTrue(d.analyze(frame(square: false)).isEmpty)
    }

    func testMovingObjectProducesABoxAroundTheChange() throws {
        let d = MotionDetector(threshold: 0.01)
        _ = d.analyze(frame(square: false))
        let o = d.analyze(frame(square: true))
        let b = try XCTUnwrap(o.boxes.first)
        XCTAssertEqual(b.label, "motion")
        XCTAssertEqual(b.x, 0.5, accuracy: 0.06)
        XCTAssertEqual(b.y, 0.25, accuracy: 0.06)
        XCTAssertEqual(b.w, 0.25, accuracy: 0.06)
        XCTAssertEqual(b.h, 0.25, accuracy: 0.06)
    }

    func testChangeBelowThresholdIsIgnored() {
        let d = MotionDetector(threshold: 0.5)
        _ = d.analyze(frame(square: false))
        XCTAssertTrue(d.analyze(frame(square: true)).isEmpty)
    }
}

final class SegmentationOverlayTests: XCTestCase {
    private let frame = CGSize(width: 1000, height: 500)

    func testUltralyticsSegmentsAsXYObjectAreNormalized() {
        let o = Overlay.parse(Data(#"[{"name":"bus","confidence":0.81,"box":{"x1":0,"y1":0,"x2":500,"y2":250},"segments":{"x":[0,500,500],"y":[0,0,250]}}]"#.utf8), frame: frame)
        XCTAssertEqual(o.boxes[0].polygon, [[0, 0], [0.5, 0], [0.5, 0.5]])
    }

    func testPolygonAsPairsAndFlatLists() {
        let pairs = Overlay.parse(Data(#"[{"label":"a","polygon":[[0.1,0.1],[0.4,0.1],[0.4,0.3]]}]"#.utf8), frame: frame)
        XCTAssertEqual(pairs.boxes[0].polygon.count, 3)
        XCTAssertEqual(pairs.boxes[0].x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(pairs.boxes[0].w, 0.3, accuracy: 1e-9)
        let flat = Overlay.parse(Data(#"[{"label":"b","segments":[0.2,0.2,0.6,0.2,0.6,0.8]}]"#.utf8), frame: frame)
        XCTAssertEqual(flat.boxes[0].polygon.count, 3)
        XCTAssertEqual(flat.boxes[0].h, 0.6, accuracy: 1e-9)
    }

    func testBoxIsDerivedFromThePolygonWhenMissing() {
        let o = Overlay.parse(Data(#"{"boxes":[{"polygon":[[100,50],[300,50],[300,250]],"label":"p"}]}"#.utf8), frame: frame)
        XCTAssertEqual(o.boxes[0].x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(o.boxes[0].w, 0.2, accuracy: 1e-9)
    }

    func testColorSurvivesParsingAndJSON() throws {
        let o = Overlay.parse(Data(#"[{"label":"x","bbox":[0.1,0.1,0.2,0.2],"color":"red"}]"#.utf8), frame: frame)
        XCTAssertEqual(o.boxes[0].color, "red")
        XCTAssertEqual(o.boxes[0].json["color"] as? String, "red")
    }

    func testColorParsing() {
        XCTAssertNotNil(parseColor("red"))
        XCTAssertNotNil(parseColor("#ff8800"))
        XCTAssertNotNil(parseColor("ff8800"))
        XCTAssertNil(parseColor("nope"))
        XCTAssertNil(parseColor(nil))
    }

    func testLabelColorIsStableAndSeparatesClasses() {
        XCTAssertEqual(labelColor("person"), labelColor("Person"))
        XCTAssertNotEqual(labelColor("person"), labelColor("bus"))
    }
}

final class RegisteredDetectorTests: XCTestCase {
    func testRegisteredNameResolvesToItsCommand() throws {
        guard case .exec("python3 d.py {frame}")? = try DetectorSource.parse(detect: "mine", exec: nil, registered: ["mine": "python3 d.py {frame}"]) else { return XCTFail() }
    }

    func testBuiltInsStillWorkAndUnknownListsRegisteredNames() {
        XCTAssertNoThrow(try DetectorSource.parse(detect: "faces", exec: nil, registered: ["mine": "x"]))
        XCTAssertThrowsError(try DetectorSource.parse(detect: "zzz", exec: nil, registered: ["mine": "x"])) {
            XCTAssertTrue("\($0)".contains("mine"))
        }
    }

    func testConfigKeepsDetectors() throws {
        let path = NSTemporaryDirectory() + "uvcctl-det-\(UUID().uuidString).json"
        setenv("UVCCTL_CONFIG", path, 1)
        defer { unsetenv("UVCCTL_CONFIG"); try? FileManager.default.removeItem(atPath: path) }
        var c = Config()
        c.detectors = ["yolo": "python3 yolo.py {frame}"]
        try c.save()
        XCTAssertEqual(Config.load().detectors?["yolo"], "python3 yolo.py {frame}")
    }
}

final class AnomalyTests: XCTestCase {
    func testOddOneOutIsFlaggedAndTheRestAreNot() throws {
        let frame = makePixelBuffer(width: 512, height: 288) { x, y in
            let col = x / 64, row = y / 48
            let inCell = x % 64 >= 14 && x % 64 < 50 && y % 48 >= 10 && y % 48 < 38
            guard inCell else { return 20 }
            if col == 4 && row == 2 { return 235 }
            return UInt8(150 + (col * 7 + row * 3) % 10)
        }
        let o = detectAnomalies(frame)
        let bad = o.boxes.filter { $0.label == "anomaly" }
        XCTAssertEqual(bad.count, 1)
        let b = try XCTUnwrap(bad.first)
        XCTAssertEqual(b.x + b.w / 2, 4.5 * 64 / 512 + 0.0, accuracy: 0.03)
        XCTAssertEqual(b.y + b.h / 2, 2.5 * 48 / 288, accuracy: 0.04)
        XCTAssertEqual(b.color, "red")
        XCTAssertGreaterThan(b.score ?? 0, 0.1)
        XCTAssertGreaterThan(o.boxes.filter { $0.label == nil && $0.color == "green" }.count, 10)
        XCTAssertTrue(o.boxes.allSatisfy { $0.polygon.count >= 3 })
    }

    func testUniformObjectsProduceNoAnomaly() {
        let frame = makePixelBuffer(width: 512, height: 288) { x, y in
            let inCell = x % 64 >= 14 && x % 64 < 50 && y % 48 >= 10 && y % 48 < 38
            return inCell ? UInt8(150 + (x / 64 + y / 48) % 6) : 20
        }
        XCTAssertTrue(detectAnomalies(frame).boxes.filter { $0.label == "anomaly" }.isEmpty)
    }

    func testConvexHullOfASquare() {
        let hull = convexHull([(0, 0), (1, 0), (1, 1), (0, 1), (0.5, 0.5)])
        XCTAssertEqual(hull.count, 4)
    }

    func testMedian() {
        XCTAssertEqual(median([3, 1, 2]), 2)
        XCTAssertEqual(median([1, 2, 3, 4]), 2.5)
        XCTAssertEqual(median([]), 0)
    }
}

final class RecorderTests: XCTestCase {
    func testWritesAPlayableVideo() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "uvcctl-rec-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = try VideoRecorder(url: url, width: 320, height: 240, bitrate: 1_000_000)
        for i in 0..<20 {
            recorder.append(makePixelBuffer(width: 320, height: 240) { x, _ in UInt8((x + i * 10) % 255) })
            Thread.sleep(forTimeInterval: 0.03)
        }
        try recorder.finish()
        XCTAssertGreaterThan(recorder.frames, 10)
        let asset = AVURLAsset(url: url)
        XCTAssertGreaterThan(asset.duration.seconds, 0.3)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        XCTAssertEqual(track.naturalSize.width, 320)
        XCTAssertEqual(track.naturalSize.height, 240)
    }

    func testFinishWithoutFramesFails() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "uvcctl-empty-\(UUID().uuidString).mov")
        XCTAssertThrowsError(try VideoRecorder(url: url, width: 64, height: 64, bitrate: 100_000).finish())
    }

    func testNotificationScriptEscapesQuotes() {
        XCTAssertEqual(notificationScript(title: "uvcctl", message: #"say "hi""#), #"display notification "say \"hi\"" with title "uvcctl""#)
        XCTAssertEqual(notificationScript(title: "t", message: #"a\b"#), #"display notification "a\\b" with title "t""#)
    }
}

final class ControlsPanelTests: XCTestCase {
    private func def(_ n: String) -> ControlDef { controlDef(named: n)! }

    func testSingleRangeBecomesASlider() {
        let f = panelFields(for: def("zoom"), limits: Limits(min: [0], max: [4], step: [1]))
        XCTAssertEqual(f, [PanelField(control: "zoom", index: 0, label: "zoom", min: 0, max: 4, step: 1, kind: .slider)])
    }

    func testAutomaticControlsAreTogglesEvenWithoutLimits() {
        for name in ["white-balance-auto", "autofocus", "contrast-auto"] {
            XCTAssertEqual(panelFields(for: def(name), limits: Limits()).first?.kind, .toggle, name)
        }
    }

    func testZeroOneBecomesAToggle() {
        let f = panelFields(for: def("white-balance-auto"), limits: Limits(min: [0], max: [1], step: [1]))
        XCTAssertEqual(f.first?.kind, .toggle)
    }

    func testPanTiltGetsTwoLabelledSliders() {
        let f = panelFields(for: def("pan-tilt"), limits: Limits(min: [-216000, -216000], max: [216000, 216000], step: [3600, 3600]))
        XCTAssertEqual(f.map(\.label), ["pan-tilt pan", "pan-tilt tilt"])
        XCTAssertEqual(f.map(\.step), [3600, 3600])
    }

    func testControlsWithoutLimitsOrAeModeAreSkipped() {
        XCTAssertTrue(panelFields(for: def("zoom"), limits: Limits()).isEmpty)
        XCTAssertTrue(panelFields(for: def("ae-mode"), limits: Limits(min: [1], max: [8], step: [9])).isEmpty)
        XCTAssertTrue(panelFields(for: def("zoom"), limits: Limits(min: [3], max: [3], step: [1])).isEmpty)
    }

    func testSnapToStepRoundsAndClamps() {
        let f = PanelField(control: "pan-tilt", index: 0, label: "p", min: -216000, max: 216000, step: 3600, kind: .slider)
        XCTAssertEqual(snapToStep(1700, field: f), 0)
        XCTAssertEqual(snapToStep(1900, field: f), 3600)
        XCTAssertEqual(snapToStep(999_999, field: f), 216000)
        XCTAssertEqual(snapToStep(-999_999, field: f), -216000)
    }

    func testToggledAutosComeFirst() {
        let a = PanelField(control: "zoom", index: 0, label: "zoom", min: 0, max: 4, step: 1, kind: .slider)
        let b = PanelField(control: "white-balance-auto", index: 0, label: "wb auto", min: 0, max: 1, step: 1, kind: .toggle)
        XCTAssertEqual([a, b].sorted(by: panelOrder).first?.control, "white-balance-auto")
    }
}

final class LiveDetectorTests: XCTestCase {
    private let frame = CGSize(width: 640, height: 480)
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])

    func testKeepsOneProcessAndAnswersEveryFrame() throws {
        let d = LiveDetector(command: #"n=0; while read line; do n=$((n+1)); echo "{\"boxes\":[{\"x\":0.1,\"y\":0.1,\"w\":0.2,\"h\":0.2,\"label\":\"frame$n\"}]}"; done"#)
        defer { d.stop() }
        let labels = try (0..<3).map { _ in try d.detect(jpeg: jpeg, frame: frame, timeout: 5).boxes.first?.label }
        XCTAssertEqual(labels, ["frame1", "frame2", "frame3"])
    }

    func testRequestCarriesPathAndFrameSize() throws {
        let d = LiveDetector(command: #"while read line; do echo "{\"text\":\"$line\"}"; done"#)
        defer { d.stop() }
        let reply = try d.detect(jpeg: jpeg, frame: frame, timeout: 5)
        let text = try XCTUnwrap(reply.text.first?.value)
        XCTAssertTrue(text.contains("\"width\":640") || text.contains("width"))
        XCTAssertTrue(text.contains(".jpg"))
    }

    func testRestartsOnTheNextFrameAfterTheProcessExits() throws {
        let d = LiveDetector(command: #"read line; echo '{"boxes":[]}'; exit 0"#)
        defer { d.stop() }
        XCTAssertNoThrow(try d.detect(jpeg: jpeg, frame: frame, timeout: 5))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNoThrow(try d.detect(jpeg: jpeg, frame: frame, timeout: 5))
    }

    func testDyingMidRequestIsReportedQuickly() throws {
        let d = LiveDetector(command: #"read line; exit 1"#)
        defer { d.stop() }
        let t0 = Date()
        XCTAssertThrowsError(try d.detect(jpeg: jpeg, frame: frame, timeout: 20)) { XCTAssertTrue("\($0)".contains("exited")) }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }

    func testTimesOutAndRecovers() throws {
        let d = LiveDetector(command: #"read line; sleep 30"#)
        d.startupGrace = 0
        defer { d.stop() }
        let t0 = Date()
        XCTAssertThrowsError(try d.detect(jpeg: jpeg, frame: frame, timeout: 1)) { XCTAssertTrue("\($0)".contains("did not answer")) }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }

    func testStdoutNoiseBeforeTheJSONIsIgnored() {
        let data = Data("Downloading weights...\n  50%\n{\"boxes\":[{\"x\":0.1,\"y\":0.1,\"w\":0.2,\"h\":0.2,\"label\":\"ok\"}]}\n".utf8)
        XCTAssertEqual(Overlay.parse(data, frame: frame).boxes.first?.label, "ok")
    }

    func testRegisteredLiveNameResolvesToALiveSource() throws {
        guard case .live? = try DetectorSource.parse(detect: "fast", exec: nil, registeredLive: ["fast": "cat"]) else { return XCTFail() }
        guard case .live? = try DetectorSource.parse(detect: nil, exec: nil, live: "cat") else { return XCTFail() }
    }
}

final class DisconnectWatcherTests: XCTestCase {
    private let event = Notification.Name("uvcctl.tests.disconnect")

    func testFiresOnceForAMatchingNotification() {
        var count = 0
        let w = DisconnectWatcher(names: [event], matches: { ($0.object as? String) == "cam-1" }, handler: { count += 1 })
        NotificationCenter.default.post(name: event, object: "other")
        NotificationCenter.default.post(name: event, object: "cam-1")
        NotificationCenter.default.post(name: event, object: "cam-1")
        XCTAssertEqual(count, 1)
        withExtendedLifetime(w) {}
    }

    func testStopsListeningWhenReleased() {
        var count = 0
        var w: DisconnectWatcher? = DisconnectWatcher(names: [event], matches: { _ in true }, handler: { count += 1 })
        XCTAssertNotNil(w)
        w = nil
        NotificationCenter.default.post(name: event, object: nil)
        XCTAssertEqual(count, 0)
    }

    func testWatchesSeveralNotificationNames() {
        let other = Notification.Name("uvcctl.tests.runtime")
        var count = 0
        let w = DisconnectWatcher(names: [event, other], matches: { _ in true }, handler: { count += 1 })
        NotificationCenter.default.post(name: other, object: nil)
        XCTAssertEqual(count, 1)
        withExtendedLifetime(w) {}
    }
}
