import XCTest
@testable import uvcctl

final class UVCTests: XCTestCase {
    func testDecodeSignedPair() {
        let def = controlDef(named: "pan-tilt")!
        let bytes: [UInt8] = [0x00, 0x1C, 0xFF, 0xFF, 0xE0, 0xE3, 0xFF, 0xFF]
        XCTAssertEqual(decode(bytes, def: def), [-58368, -7200])
    }

    func testEncodeDecodeRoundTrip() {
        let def = controlDef(named: "pan-tilt")!
        let values = [-216000, 3600]
        let bytes = encode(values, def: def, length: 8)
        XCTAssertEqual(bytes.count, 8)
        XCTAssertEqual(decode(bytes, def: def), values)
    }

    func testUnsignedSingleField() {
        let def = controlDef(named: "zoom")!
        XCTAssertEqual(decode([0x04, 0x00], def: def), [4])
        XCTAssertEqual(encode([4], def: def, length: 2), [0x04, 0x00])
    }

    func testControlTableHasUniqueNames() {
        let names = controlTable.map(\.name)
        XCTAssertEqual(names.count, Set(names).count)
    }

    func testControlTableBitsAreUniquePerUnit() {
        for kind in [UnitKind.camera, .processing] {
            let bits = controlTable.filter { $0.kind == kind }.map(\.bit)
            XCTAssertEqual(bits.count, Set(bits).count)
        }
    }

    func testPrivacyUsesBit16() {
        XCTAssertEqual(controlDef(named: "privacy")?.bit, 16)
        XCTAssertEqual(controlDef(named: "focus-simple")?.bit, 17)
    }

    func testParseTopology() {
        let camera: [UInt8] = [18, 0x24, 0x02, 1, 0x01, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0x00, 0x02, 0x00]
        let processing: [UInt8] = [11, 0x24, 0x05, 3, 1, 0, 0, 2, 0x01, 0x00, 0x00]
        let iface: [UInt8] = [9, 0x04, 2, 0, 1, 0x0E, 0x01, 0x00, 0]
        let topo = parseTopology(iface + camera + processing)
        XCTAssertNotNil(topo)
        XCTAssertEqual(topo?.interfaceNumber, 2)
        XCTAssertEqual(topo?.units.count, 2)
        XCTAssertEqual(topo?.units.first?.id, 1)
        XCTAssertTrue(topo?.units.first?.supports(bit: 9) ?? false)
        XCTAssertFalse(topo?.units.first?.supports(bit: 0) ?? true)
        XCTAssertTrue(topo?.units.last?.supports(bit: 0) ?? false)
    }

    func testParseTopologyWithoutVideoControlInterface() {
        XCTAssertNil(parseTopology([9, 0x04, 0, 0, 1, 0x03, 0x01, 0x00, 0]))
    }
}
