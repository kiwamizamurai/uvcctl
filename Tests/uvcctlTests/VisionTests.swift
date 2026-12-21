import CoreImage
import CoreVideo
import XCTest
@testable import uvcctl

final class VisionDetectorTests: XCTestCase {
    private func qrBuffer(_ text: String) throws -> CVPixelBuffer {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let qr = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let canvas = CGRect(x: 0, y: 0, width: 640, height: 480)
        let placed = qr.transformed(by: CGAffineTransform(translationX: 300, y: 120))
        let image = placed.composited(over: CIImage(color: .white).cropped(to: canvas))
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &pb)
        CIContext().render(image, to: try XCTUnwrap(pb))
        return try XCTUnwrap(pb)
    }

    func testBarcodesDecodeAQRCodeAndLocateIt() throws {
        let o = try runVision(.barcodes, try qrBuffer("https://example.com/uvcctl"))
        let b = try XCTUnwrap(o.boxes.first)
        XCTAssertEqual(b.label, "https://example.com/uvcctl")
        XCTAssertGreaterThan(b.x, 0.4)
        XCTAssertLessThan(b.x, 0.6)
        XCTAssertGreaterThan(b.w, 0.15)
    }

    func testEveryDetectorHandlesAnEmptyFrameWithoutFailing() throws {
        let blank = makePixelBuffer(width: 320, height: 240) { _, _ in 128 }
        for kind in VisionKind.allCases where kind != .text {
            XCTAssertNoThrow(try runVision(kind, blank), kind.rawValue)
        }
    }

    func testBlankFrameHasNoPeopleOrCodes() throws {
        let blank = makePixelBuffer(width: 320, height: 240) { _, _ in 200 }
        for kind in [VisionKind.faces, .humans, .hands, .poses, .barcodes, .animals] {
            XCTAssertTrue(try runVision(kind, blank).boxes.isEmpty, kind.rawValue)
        }
    }

    func testBoxesStayInsideTheFrame() throws {
        let o = try runVision(.barcodes, try qrBuffer("inside"))
        for b in o.boxes {
            XCTAssertGreaterThanOrEqual(b.x, 0)
            XCTAssertGreaterThanOrEqual(b.y, 0)
            XCTAssertLessThanOrEqual(b.x + b.w, 1.001)
            XCTAssertLessThanOrEqual(b.y + b.h, 1.001)
        }
    }

    func testNewKindsAreSelectableByName() throws {
        for name in ["barcodes", "hands", "poses", "documents", "rectangles", "saliency"] {
            guard case .vision(let k)? = try DetectorSource.parse(detect: "vision:" + name, exec: nil) else { return XCTFail(name) }
            XCTAssertEqual(k.rawValue, name)
        }
    }
}
