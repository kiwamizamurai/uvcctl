import ArgumentParser
import XCTest
@testable import uvcctl

final class CLIParsingTests: XCTestCase {
    private func parse(_ args: [String]) throws -> ParsableCommand { try Uvcctl.parseAsRoot(args) }

    func testSetAcceptsNegativeValuesAndOptionsAfterThem() throws {
        let cmd = try XCTUnwrap(try parse(["set", "brightness", "-20", "-d", "OKIO", "--json"]) as? Uvcctl.Set)
        XCTAssertEqual(cmd.args, ["brightness", "-20"])
        XCTAssertEqual(cmd.opts.device, "OKIO")
        XCTAssertTrue(cmd.opts.json)
        XCTAssertFalse(cmd.force)
    }

    func testSetPanTiltWithTwoNegativeValues() throws {
        let cmd = try XCTUnwrap(try parse(["set", "pan-tilt", "-3600", "-7200"]) as? Uvcctl.Set)
        XCTAssertEqual(cmd.args, ["pan-tilt", "-3600", "-7200"])
    }

    func testStreamDefaultsToLoopback() throws {
        let s = try XCTUnwrap(try parse(["stream"]) as? StreamCommand)
        XCTAssertEqual(s.host, "127.0.0.1")
        XCTAssertEqual(s.port, 8080)
    }

    func testVersionIsExposed() {
        XCTAssertEqual(Uvcctl.configuration.version, uvcctlVersion)
        XCTAssertNotNil(uvcctlVersion.range(of: "^\\d+\\.\\d+\\.\\d+$", options: .regularExpression))
    }
}

final class PreviewMenuTests: XCTestCase {
    private let handled: Set<String> = [
        "quit", "about", "panel", "hud", "c1", "c2", "c3", "c4", "grid", "help", "full", "float", "snap", "ask", "detect", "home",
        "zoom+", "zoom-", "left", "right", "up", "down",
    ]

    func testEveryMenuActionIsHandledByThePreview() {
        XCTAssertEqual(previewActions.subtracting(handled), [])
    }

    func testShortcutKeysAreUnique() {
        var seen = Set<String>()
        for section in previewMenu {
            for case let e? in section.entries where !e.key.isEmpty {
                XCTAssertTrue(seen.insert(e.key).inserted, "duplicate key \(e.key)")
            }
        }
    }

    func testKeyBindingsComeFromTheMenuAndKeepTheAliases() {
        XCTAssertEqual(previewKeyBindings["q"], "quit")
        XCTAssertEqual(previewKeyBindings["h"], "home")
        XCTAssertEqual(previewKeyBindings["+"], "zoom+")
        XCTAssertEqual(previewKeyBindings["="], "zoom+")
        XCTAssertEqual(previewKeyBindings["\u{1b}"], "quit")
        XCTAssertEqual(previewKeyBindings["/"], "help")
        XCTAssertEqual(previewKeyBindings[String(UnicodeScalar(NSLeftArrowFunctionKey)!)], "left")
    }

    @objc func noop(_ s: NSMenuItem) {}
}

final class HardwareTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["UVCCTL_HW"] == "1", "set UVCCTL_HW=1 to run tests against a connected camera")
    }

    func testCameraIsListed() throws {
        XCTAssertFalse(cameras().isEmpty)
    }

    func testZoomRoundTrip() throws {
        let cam = try selectCamera(nil)
        let (def, unit) = try resolveControl("zoom", on: cam)
        let original = try cam.read(.getCur, def, unit)
        defer { try? cam.write(def, unit, values: original) }
        let limits = cam.limits(def, unit)
        let target = (limits.max?.first ?? 1) > (original.first ?? 0) ? (original.first ?? 0) + 1 : max((original.first ?? 1) - 1, 0)
        try cam.setValue(def, unit, [target])
        XCTAssertEqual(try cam.read(.getCur, def, unit), [target])
    }

    func testOutOfRangeValueIsRejectedBeforeReachingTheCamera() throws {
        let cam = try selectCamera(nil)
        let (def, unit) = try resolveControl("zoom", on: cam)
        XCTAssertThrowsError(try cam.setValue(def, unit, [100_000]))
    }
}
