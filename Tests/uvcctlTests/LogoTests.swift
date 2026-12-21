import AppKit
import XCTest
@testable import uvcctl

final class LogoTests: XCTestCase {
    func testRendersAtRequestedPixelSize() throws {
        let data = try XCTUnwrap(pngData(logoImage(), pixels: 256))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(rep.pixelsWide, 256)
        XCTAssertEqual(rep.pixelsHigh, 256)
    }

    func testCornersAreTransparentAndCenterIsOpaque() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(pngData(logoImage(), pixels: 512))))
        XCTAssertEqual(rep.colorAt(x: 2, y: 2)?.alphaComponent ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: 256, y: 256)?.alphaComponent ?? 0, 1, accuracy: 0.01)
    }

    func testIsStrictlyBlackOnWhite() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(pngData(logoImage(), pixels: 512))))
        let stem = try XCTUnwrap(rep.colorAt(x: 156, y: 220)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(stem.redComponent, 0.15)
        let inside = try XCTUnwrap(rep.colorAt(x: 256, y: 200)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(inside.redComponent, 0.95)
        XCTAssertEqual(stem.redComponent, stem.blueComponent, accuracy: 0.02)
    }

    func testSVGAssetsMatchTheGeometry() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let svg = try String(contentsOf: root.appendingPathComponent("assets/icon.svg"), encoding: .utf8)
        let g = LogoGeometry.self
        for needle in ["rx=\"\(Int(g.cornerRadius))\"", "stroke-width=\"\(Int(g.strokeWidth))\"", "stroke-width=\"\(Int(g.borderWidth))\""] {
            XCTAssertTrue(svg.contains(needle), needle)
        }
    }

    func testWritesPreviewWhenAsked() throws {
        guard let out = ProcessInfo.processInfo.environment["UVCCTL_LOGO_OUT"] else { throw XCTSkip("set UVCCTL_LOGO_OUT to export a PNG") }
        try XCTUnwrap(pngData(logoImage(), pixels: 512)).write(to: URL(fileURLWithPath: out))
    }
}
