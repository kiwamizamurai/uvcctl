import XCTest
@testable import uvcctl

final class ValidationTests: XCTestCase {
    private func def(_ name: String) -> ControlDef { controlDef(named: name)! }

    func testAcceptsValueInsideRange() {
        let l = Limits(min: [0], max: [4], step: [1])
        XCTAssertNil(validateValues(def("zoom"), [0], limits: l))
        XCTAssertNil(validateValues(def("zoom"), [4], limits: l))
    }

    func testRejectsBelowMinimumAndAboveMaximum() {
        let l = Limits(min: [0], max: [4], step: [1])
        XCTAssertEqual(validateValues(def("zoom"), [9], limits: l), "zoom: 9 is above the maximum 4")
        XCTAssertEqual(validateValues(def("zoom"), [-1], limits: l), "zoom: -1 is below the minimum 0")
    }

    func testRejectsWrongNumberOfValues() {
        let l = Limits(min: [-216000, -216000], max: [216000, 216000], step: [3600, 3600])
        XCTAssertEqual(validateValues(def("pan-tilt"), [3600], limits: l), "pan-tilt takes 2 value(s), got 1")
        XCTAssertEqual(validateValues(def("zoom"), [1, 2], limits: Limits()), "zoom takes 1 value(s), got 2")
    }

    func testStepMismatchSuggestsNeighbours() {
        let l = Limits(min: [-216000, -216000], max: [216000, 216000], step: [3600, 3600])
        XCTAssertEqual(validateValues(def("pan-tilt"), [100, 0], limits: l),
                       "pan-tilt: 100 is not a multiple of step 3600 (nearest: 0, 3600)")
        XCTAssertEqual(validateValues(def("pan-tilt"), [-100, 0], limits: l),
                       "pan-tilt: -100 is not a multiple of step 3600 (nearest: -3600, 0)")
        XCTAssertNil(validateValues(def("pan-tilt"), [7200, -3600], limits: l))
    }

    func testEachFieldOfPanTiltIsCheckedAgainstItsOwnLimit() {
        let l = Limits(min: [-100, -50], max: [100, 50], step: [1, 1])
        XCTAssertNil(validateValues(def("pan-tilt"), [100, -50], limits: l))
        XCTAssertNotNil(validateValues(def("pan-tilt"), [0, 51], limits: l))
    }

    func testAEModeUsesTheSupportedModeBitmask() {
        let l = Limits(min: nil, max: nil, step: [9])
        XCTAssertNil(validateValues(def("ae-mode"), [1], limits: l))
        XCTAssertNil(validateValues(def("ae-mode"), [8], limits: l))
        XCTAssertEqual(validateValues(def("ae-mode"), [3], limits: l), "ae-mode=3 is not supported (supported: 1, 8)")
        XCTAssertNotNil(validateValues(def("ae-mode"), [2], limits: l))
        XCTAssertNotNil(validateValues(def("ae-mode"), [0], limits: l))
    }

    func testMissingLimitsDoNotBlockTheValue() {
        XCTAssertNil(validateValues(def("zoom"), [123], limits: Limits()))
    }

    func testAutomaticControlsAreOrderedAfterManualOnes() {
        XCTAssertTrue(isAutoControl(def("white-balance-auto")))
        XCTAssertTrue(isAutoControl(def("ae-mode")))
        XCTAssertTrue(isAutoControl(def("autofocus")))
        XCTAssertFalse(isAutoControl(def("white-balance")))
        XCTAssertFalse(isAutoControl(def("exposure-time")))
    }

    func testEveryPrerequisiteRefersToAKnownAutomaticControl() {
        for (name, pre) in autoPrerequisites {
            XCTAssertNotNil(controlDef(named: name), name)
            XCTAssertNotNil(controlDef(named: pre.auto), pre.auto)
            XCTAssertTrue(isAutoControl(controlDef(named: pre.auto)!), pre.auto)
        }
    }

    func testRequestErrorTextsAreDescriptive() {
        for raw in UInt8(0)...8 {
            XCTAssertFalse(UVCRequestError(rawValue: raw)!.text.isEmpty)
        }
        XCTAssertNil(UVCRequestError(rawValue: 9))
    }

    func testUVCErrorMentionsControlAndReason() {
        let e = UVCError(control: "focus", request: .setCur, reason: .wrongState)
        XCTAssertTrue(e.description.contains("focus"))
        XCTAssertTrue(e.description.contains("automatic control"))
    }
}

final class DurationAndSizeTests: XCTestCase {
    func testParseDuration() {
        XCTAssertEqual(parseDuration("500ms"), 0.5)
        XCTAssertEqual(parseDuration("2s"), 2)
        XCTAssertEqual(parseDuration("1.5"), 1.5)
        XCTAssertEqual(parseDuration("2m"), 120)
        XCTAssertEqual(parseDuration(" 3S "), 3)
        XCTAssertNil(parseDuration("soon"))
        XCTAssertNil(parseDuration(""))
    }

    func testSizePresets() throws {
        let hd = try XCTUnwrap(dimensionsForSize("1080"))
        XCTAssertEqual(hd.0, 1920)
        XCTAssertEqual(hd.1, 1080)
        let uhd = try XCTUnwrap(dimensionsForSize("4k"))
        XCTAssertEqual(uhd.0, 3840)
        XCTAssertNil(try dimensionsForSize("high"))
        XCTAssertThrowsError(try dimensionsForSize("8k"))
    }

    func testTimestampName() {
        let n = timestampName(ext: "png")
        XCTAssertTrue(n.hasPrefix("uvcctl-"))
        XCTAssertTrue(n.hasSuffix(".png"))
        XCTAssertEqual(n.count, "uvcctl-20260101-120000.png".count)
    }

    func testImageFormatMime() {
        XCTAssertEqual(ImageFormat.jpg.mime, "image/jpeg")
        XCTAssertEqual(ImageFormat.png.mime, "image/png")
    }

    func testShellQuoteEscapesSingleQuotes() {
        XCTAssertEqual(shellQuote("a b"), "'a b'")
        XCTAssertEqual(shellQuote("it's"), "'it'\\''s'")
    }
}
