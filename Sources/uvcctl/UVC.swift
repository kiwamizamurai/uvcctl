import Foundation

enum UnitKind { case camera, processing }

struct ControlDef {
    let name: String
    let kind: UnitKind
    let bit: Int           
    let selector: UInt8
    let fields: [Int]      
    let signed: Bool
    let help: String
}

let controlTable: [ControlDef] = [
    .init(name: "scanning-mode", kind: .camera, bit: 0, selector: 0x01, fields: [1], signed: false, help: "0=interlaced 1=progressive"),
    .init(name: "ae-mode", kind: .camera, bit: 1, selector: 0x02, fields: [1], signed: false, help: "1=manual 2=auto 4=shutter-priority 8=aperture-priority"),
    .init(name: "ae-priority", kind: .camera, bit: 2, selector: 0x03, fields: [1], signed: false, help: "0=constant frame rate 1=variable"),
    .init(name: "exposure-time", kind: .camera, bit: 3, selector: 0x04, fields: [4], signed: false, help: "Absolute exposure time (100 us units)"),
    .init(name: "exposure-time-rel", kind: .camera, bit: 4, selector: 0x05, fields: [1], signed: true, help: "Relative exposure time"),
    .init(name: "focus", kind: .camera, bit: 5, selector: 0x06, fields: [2], signed: false, help: "Absolute focus position"),
    .init(name: "focus-rel", kind: .camera, bit: 6, selector: 0x07, fields: [1, 1], signed: true, help: "Relative focus (direction, speed)"),
    .init(name: "iris", kind: .camera, bit: 7, selector: 0x09, fields: [2], signed: false, help: "Absolute iris"),
    .init(name: "iris-rel", kind: .camera, bit: 8, selector: 0x0A, fields: [1], signed: false, help: "Relative iris"),
    .init(name: "zoom", kind: .camera, bit: 9, selector: 0x0B, fields: [2], signed: false, help: "Absolute optical zoom"),
    .init(name: "zoom-rel", kind: .camera, bit: 10, selector: 0x0C, fields: [1, 1, 1], signed: true, help: "Relative zoom (direction, digital, speed)"),
    .init(name: "pan-tilt", kind: .camera, bit: 11, selector: 0x0D, fields: [4, 4], signed: true, help: "Absolute pan, tilt (1/3600 degree units)"),
    .init(name: "pan-tilt-rel", kind: .camera, bit: 12, selector: 0x0E, fields: [1, 1, 1, 1], signed: true, help: "Relative pan-tilt"),
    .init(name: "roll", kind: .camera, bit: 13, selector: 0x0F, fields: [2], signed: true, help: "Absolute roll"),
    .init(name: "roll-rel", kind: .camera, bit: 14, selector: 0x10, fields: [1, 1], signed: true, help: "Relative roll"),
    .init(name: "autofocus", kind: .camera, bit: 15, selector: 0x08, fields: [1], signed: false, help: "0=manual 1=autofocus"),
    .init(name: "privacy", kind: .camera, bit: 16, selector: 0x11, fields: [1], signed: false, help: "Privacy shutter (1=closed)"),
    .init(name: "focus-simple", kind: .camera, bit: 17, selector: 0x12, fields: [1], signed: false, help: "Simple focus 0=full range 1=macro 2=people 3=scene"),
    .init(name: "brightness", kind: .processing, bit: 0, selector: 0x02, fields: [2], signed: true, help: "Brightness"),
    .init(name: "contrast", kind: .processing, bit: 1, selector: 0x03, fields: [2], signed: false, help: "Contrast"),
    .init(name: "hue", kind: .processing, bit: 2, selector: 0x06, fields: [2], signed: true, help: "Hue"),
    .init(name: "saturation", kind: .processing, bit: 3, selector: 0x07, fields: [2], signed: false, help: "Saturation"),
    .init(name: "sharpness", kind: .processing, bit: 4, selector: 0x08, fields: [2], signed: false, help: "Sharpness"),
    .init(name: "gamma", kind: .processing, bit: 5, selector: 0x09, fields: [2], signed: false, help: "Gamma"),
    .init(name: "white-balance", kind: .processing, bit: 6, selector: 0x0A, fields: [2], signed: false, help: "White balance temperature (K)"),
    .init(name: "white-balance-component", kind: .processing, bit: 7, selector: 0x0C, fields: [2, 2], signed: false, help: "White balance components (blue, red)"),
    .init(name: "backlight-compensation", kind: .processing, bit: 8, selector: 0x01, fields: [2], signed: false, help: "Backlight compensation"),
    .init(name: "gain", kind: .processing, bit: 9, selector: 0x04, fields: [2], signed: false, help: "Gain"),
    .init(name: "power-line-frequency", kind: .processing, bit: 10, selector: 0x05, fields: [1], signed: false, help: "0=disabled 1=50Hz 2=60Hz 3=auto"),
    .init(name: "hue-auto", kind: .processing, bit: 11, selector: 0x10, fields: [1], signed: false, help: "Auto hue"),
    .init(name: "white-balance-auto", kind: .processing, bit: 12, selector: 0x0B, fields: [1], signed: false, help: "Auto white balance"),
    .init(name: "white-balance-component-auto", kind: .processing, bit: 13, selector: 0x0D, fields: [1], signed: false, help: "Auto white balance components"),
    .init(name: "contrast-auto", kind: .processing, bit: 18, selector: 0x13, fields: [1], signed: false, help: "Auto contrast"),
]

func controlDef(named name: String) -> ControlDef? {
    controlTable.first { $0.name == name }
}
enum UVCRequest: UInt8 {
    case setCur = 0x01
    case getCur = 0x81, getMin = 0x82, getMax = 0x83, getRes = 0x84, getLen = 0x85, getInfo = 0x86, getDef = 0x87
}

struct UVCUnit {
    let id: UInt8
    let kind: UnitKind
    let bitmap: [UInt8]
    func supports(bit: Int) -> Bool {
        let byte = bit / 8
        return byte < bitmap.count && (bitmap[byte] >> UInt8(bit % 8)) & 1 == 1
    }
}

struct UVCTopology {
    var interfaceNumber: UInt8 = 0
    var units: [UVCUnit] = []
    var extensionUnitIDs: [UInt8] = []
}
func parseTopology(_ d: [UInt8]) -> UVCTopology? {
    var topo = UVCTopology()
    var inVC = false
    var found = false
    var i = 0
    while i + 2 <= d.count {
        let len = Int(d[i])
        if len < 2 || i + len > d.count { break }
        let type = d[i + 1]
        if type == 0x04, len >= 9 {
            let cls = d[i + 5], sub = d[i + 6]
            inVC = (cls == 0x0E && sub == 0x01)
            if inVC && !found { topo.interfaceNumber = d[i + 2]; found = true }
        } else if type == 0x24, inVC, len >= 4 {
            let sub = d[i + 2]
            if sub == 0x02, len >= 15 {
                let termType = UInt16(d[i + 4]) | UInt16(d[i + 5]) << 8
                if termType == 0x0201 {
                    let size = Int(d[i + 14])
                    let end = min(i + 15 + size, i + len)
                    topo.units.append(UVCUnit(id: d[i + 3], kind: .camera, bitmap: Array(d[(i + 15)..<end])))
                }
            } else if sub == 0x05, len >= 8 {
                let size = Int(d[i + 7])
                let end = min(i + 8 + size, i + len)
                topo.units.append(UVCUnit(id: d[i + 3], kind: .processing, bitmap: Array(d[(i + 8)..<end])))
            } else if sub == 0x06 {
                topo.extensionUnitIDs.append(d[i + 3])
            }
        }
        i += len
    }
    return found ? topo : nil
}
final class UVCCamera {
    let usb: USBDevice
    let topology: UVCTopology
    private let lock = NSRecursiveLock()

    init?(_ usb: USBDevice) {
        guard let desc = try? usb.configurationDescriptor(), let topo = parseTopology(desc) else { return nil }
        self.usb = usb
        self.topology = topo
    }

    func unit(for def: ControlDef) -> UVCUnit? {
        topology.units.first { $0.kind == def.kind && $0.supports(bit: def.bit) }
    }

    func supported() -> [(ControlDef, UVCUnit)] {
        controlTable.compactMap { def in unit(for: def).map { (def, $0) } }
    }

    func usable() -> [(ControlDef, UVCUnit)] {
        supported().filter { (try? info($0.0, $0.1)) != nil }
    }

    private func transfer(_ req: UVCRequest, def: ControlDef, unit: UVCUnit, data: inout [UInt8]) throws {
        lock.lock()
        defer { lock.unlock() }
        let isIn = req != .setCur
        do {
            try usb.controlTransfer(
                requestType: isIn ? 0xA1 : 0x21,
                request: req.rawValue,
                value: UInt16(def.selector) << 8,
                index: UInt16(unit.id) << 8 | UInt16(topology.interfaceNumber),
                data: &data)
        } catch let e as USBError where e.isStall {
            var code = [UInt8](repeating: 0, count: 1)
            try? usb.controlTransfer(requestType: 0xA1, request: UVCRequest.getCur.rawValue,
                                     value: 0x02 << 8, index: UInt16(topology.interfaceNumber), data: &code)
            throw UVCError(control: def.name, request: req, reason: UVCRequestError(rawValue: code[0]))
        }
    }
    func length(_ def: ControlDef, _ unit: UVCUnit) throws -> Int {
        def.fields.reduce(0, +)
    }

    func info(_ def: ControlDef, _ unit: UVCUnit) throws -> UInt8 {
        var b = [UInt8](repeating: 0, count: 1)
        try transfer(.getInfo, def: def, unit: unit, data: &b)
        return b[0]
    }

    func read(_ req: UVCRequest, _ def: ControlDef, _ unit: UVCUnit) throws -> [Int] {
        let len = try length(def, unit)
        var b = [UInt8](repeating: 0, count: len)
        try transfer(req, def: def, unit: unit, data: &b)
        return decode(b, def: def)
    }

    func write(_ def: ControlDef, _ unit: UVCUnit, values: [Int]) throws {
        let len = try length(def, unit)
        var b = encode(values, def: def, length: len)
        try transfer(.setCur, def: def, unit: unit, data: &b)
    }
}

private func fieldWidths(_ def: ControlDef, length: Int) -> [Int] {
    def.fields.reduce(0, +) == length ? def.fields : [length]
}

func decode(_ bytes: [UInt8], def: ControlDef) -> [Int] {
    var out: [Int] = []
    var pos = 0
    for w in fieldWidths(def, length: bytes.count) {
        var v: UInt64 = 0
        for k in 0..<w { v |= UInt64(bytes[pos + k]) << UInt64(8 * k) }
        pos += w
        if def.signed {
            let shift = UInt64(64 - 8 * w)
            out.append(Int(Int64(bitPattern: v << shift) >> Int64(shift)))
        } else {
            out.append(Int(v))
        }
    }
    return out
}

func encode(_ values: [Int], def: ControlDef, length: Int) -> [UInt8] {
    var out: [UInt8] = []
    for (idx, w) in fieldWidths(def, length: length).enumerated() {
        let v = UInt64(bitPattern: Int64(idx < values.count ? values[idx] : 0))
        for k in 0..<w { out.append(UInt8((v >> UInt64(8 * k)) & 0xFF)) }
    }
    return out
}
enum UVCRequestError: UInt8 {
    case noError = 0, notReady, wrongState, power, outOfRange, invalidUnit, invalidControl, invalidRequest, invalidValue

    var text: String {
        switch self {
        case .noError: return "the camera reported no reason"
        case .notReady: return "the camera is not ready"
        case .wrongState: return "not allowed in the current mode (an automatic control may be enabled)"
        case .power: return "unavailable in the current power state"
        case .outOfRange: return "the value is out of range"
        case .invalidUnit, .invalidControl: return "the camera does not accept this control (it may be advertised in the descriptor but not implemented)"
        case .invalidRequest: return "this request is not supported"
        case .invalidValue: return "the value is within range but cannot be applied"
        }
    }
}

struct UVCError: Error, CustomStringConvertible {
    let control: String
    let request: UVCRequest
    let reason: UVCRequestError?
    var description: String {
        "\(control): the camera rejected the request (STALL): " + (reason?.text ?? "reason unavailable")
    }
}
