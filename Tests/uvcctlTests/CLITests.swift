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

    func testGetAndReset() throws {
        let get = try XCTUnwrap(try parse(["get", "zoom", "-d", "342e:0010"]) as? Uvcctl.Get)
        XCTAssertEqual(get.name, "zoom")
        XCTAssertEqual(get.opts.device, "342e:0010")
        let reset = try XCTUnwrap(try parse(["reset", "--all"]) as? Uvcctl.Reset)
        XCTAssertTrue(reset.all)
    }

    func testCaptureDefaults() throws {
        let c = try XCTUnwrap(try parse(["capture"]) as? Capture)
        XCTAssertEqual(c.format, "jpg")
        XCTAssertEqual(c.cam.size, "1080")
        XCTAssertNil(c.output)
        let c2 = try XCTUnwrap(try parse(["capture", "-o", "-", "--width", "320", "--size", "720"]) as? Capture)
        XCTAssertEqual(c2.output, "-")
        XCTAssertEqual(c2.width, 320)
        XCTAssertEqual(c2.cam.size, "720")
    }

    func testStreamDefaultsToLoopback() throws {
        let s = try XCTUnwrap(try parse(["stream"]) as? StreamCommand)
        XCTAssertEqual(s.host, "127.0.0.1")
        XCTAssertEqual(s.port, 8080)
    }

    func testTimelapseOptions() throws {
        let t = try XCTUnwrap(try parse(["timelapse", "-o", "frames", "--interval", "2s", "--count", "4", "--format", "png"]) as? Timelapse)
        XCTAssertEqual(t.output, "frames")
        XCTAssertEqual(t.interval, "2s")
        XCTAssertEqual(t.count, 4)
        XCTAssertEqual(t.format, "png")
        let d = try XCTUnwrap(try parse(["timelapse"]) as? Timelapse)
        XCTAssertEqual(d.output, "timelapse")
        XCTAssertEqual(d.interval, "5s")
    }

    func testRecordOptions() throws {
        let r = try XCTUnwrap(try parse(["record", "-o", "a.mp4", "--duration", "10s", "--fps", "24"]) as? Record)
        XCTAssertEqual(r.output, "a.mp4")
        XCTAssertEqual(r.duration, "10s")
        XCTAssertEqual(r.fps, 24)
        XCTAssertTrue(try XCTUnwrap(try parse(["watch", "--detect", "faces", "--when", "face", "--notify"]) as? Watch).notify)
    }

    func testWatchOptions() throws {
        let w = try XCTUnwrap(try parse(["watch", "--detect", "text", "--every", "2s", "--translate-to", "ja",
                                         "--track", "person", "--when", "person", "--run", "echo hi", "--count", "3"]) as? Watch)
        XCTAssertEqual(w.detect, "text")
        XCTAssertEqual(w.every, "2s")
        XCTAssertEqual(w.translateTo, "ja")
        XCTAssertEqual(w.track, "person")
        XCTAssertEqual(w.runCommand, "echo hi")
        XCTAssertEqual(w.count, 3)
    }

    func testAskTakesAPromptAndEndpoint() throws {
        let a = try XCTUnwrap(try parse(["ask", "What is this?", "--endpoint", "home", "--image", "-"]) as? Ask)
        XCTAssertEqual(a.prompt, "What is this?")
        XCTAssertEqual(a.endpoint, "home")
        XCTAssertEqual(a.image, "-")
    }

    func testEndpointAdd() throws {
        let e = try XCTUnwrap(try parse(["endpoint", "add", "local", "--preset", "ollama", "--model", "qwen2.5vl", "--make-default"]) as? EndpointCommand.Add)
        XCTAssertEqual(e.name, "local")
        XCTAssertEqual(e.preset, "ollama")
        XCTAssertTrue(e.makeDefault)
    }

    func testPreviewOptions() throws {
        let p = try XCTUnwrap(try parse(["preview", "--detect", "humans", "--no-hud", "--size", "720"]) as? PreviewCommand)
        XCTAssertEqual(p.detect, "humans")
        XCTAssertTrue(p.noHud)
        XCTAssertEqual(p.cam.size, "720")
    }

    func testAgentAndPresetSubcommands() throws {
        XCTAssertTrue(try parse(["agent", "install", "desk", "--dry-run"]) is Agent.Install)
        XCTAssertTrue(try parse(["preset", "save", "desk"]) is PresetCommand.Save)
        XCTAssertTrue(try parse(["doctor", "--json"]) is Doctor)
        XCTAssertTrue(try parse(["mcp"]) is MCP)
    }

    func testUnknownCommandsAndOptionsFail() {
        XCTAssertThrowsError(try parse(["frobnicate"]))
        XCTAssertThrowsError(try parse(["capture", "--bogus"]))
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

    func testMenuHasTheStandardSections() {
        XCTAssertEqual(previewMenu.map(\.title), ["uvcctl", "View", "Camera", "Help"])
        XCTAssertTrue(previewMenu[0].entries.contains { $0?.action == "about" })
        XCTAssertTrue(previewMenu[0].entries.contains { $0?.action == "quit" })
    }

    func testAboutPanelShowsTheVersion() {
        let o = aboutOptions()
        XCTAssertEqual(o[.applicationVersion] as? String, uvcctlVersion)
        XCTAssertEqual(o[.applicationName] as? String, "uvcctl")
    }

    func testMenuBarBuildsOneItemPerEntry() {
        let bar = buildMenuBar(target: self, selector: #selector(noop(_:)))
        XCTAssertEqual(bar.items.map(\.title), ["uvcctl", "View", "Camera", "Help"])
        let counts = previewMenu.map { $0.entries.count }
        XCTAssertEqual(bar.items.map { $0.submenu?.items.count ?? 0 }, counts)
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
