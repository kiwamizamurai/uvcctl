import Foundation

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

func note(_ msg: String) {
    FileHandle.standardError.write(Data(("note: " + msg + "\n").utf8))
}

func printJSON(_ obj: Any) {
    let data = try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    print(String(data: data, encoding: .utf8)!)
}

func hex(_ v: Int) -> String { String(format: "%04x", v) }

func cameras() -> [UVCCamera] { USBDevice.all().compactMap { UVCCamera($0) } }

func pickOrNil(_ cams: [UVCCamera], _ spec: String) -> UVCCamera? {
    if let n = Int(spec), n >= 0, n < cams.count { return cams[n] }
    if spec.contains(":") {
        let p = spec.split(separator: ":")
        if p.count == 2, let v = Int(p[0], radix: 16), let pid = Int(p[1], radix: 16),
           let c = cams.first(where: { $0.usb.vendorID == v && $0.usb.productID == pid }) { return c }
    }
    return cams.first { $0.usb.name.localizedCaseInsensitiveContains(spec) }
}

func selectCamera(_ spec: String?) throws -> UVCCamera {
    let cams = cameras()
    guard !cams.isEmpty else { throw CLIError("no UVC camera found") }
    guard let spec else { return cams[0] }
    guard let c = pickOrNil(cams, spec) else {
        throw CLIError("device '\(spec)' not found (run `uvcctl list`)")
    }
    return c
}

let autoPrerequisites: [String: (auto: String, manual: Int)] = [
    "white-balance": ("white-balance-auto", 0),
    "white-balance-component": ("white-balance-component-auto", 0),
    "hue": ("hue-auto", 0),
    "contrast": ("contrast-auto", 0),
    "focus": ("autofocus", 0),
]

struct Limits {
    var min: [Int]?
    var max: [Int]?
    var step: [Int]?
}

func validateValues(_ def: ControlDef, _ values: [Int], limits l: Limits) -> String? {
    if values.count != def.fields.count {
        return "\(def.name) takes \(def.fields.count) value(s), got \(values.count)"
    }
    if def.name == "ae-mode" {
        if let m = l.step?.first, values[0] <= 0 || values[0] & (values[0] - 1) != 0 || m & values[0] == 0 {
            let modes = [1, 2, 4, 8].filter { m & $0 != 0 }.map(String.init).joined(separator: ", ")
            return "ae-mode=\(values[0]) is not supported (supported: \(modes))"
        }
        return nil
    }
    for (i, v) in values.enumerated() {
        if let mn = l.min, i < mn.count, v < mn[i] {
            return "\(def.name): \(v) is below the minimum \(mn[i])"
        }
        if let mx = l.max, i < mx.count, v > mx[i] {
            return "\(def.name): \(v) is above the maximum \(mx[i])"
        }
        if let mn = l.min, let st = l.step, i < mn.count, i < st.count, st[i] > 1, (v - mn[i]) % st[i] != 0 {
            let lower = v - ((v - mn[i]) % st[i] + st[i]) % st[i]
            return "\(def.name): \(v) is not a multiple of step \(st[i]) (nearest: \(lower), \(lower + st[i]))"
        }
    }
    return nil
}

extension UVCCamera {
    func limits(_ def: ControlDef, _ unit: UVCUnit) -> Limits {
        Limits(min: try? read(.getMin, def, unit),
               max: try? read(.getMax, def, unit),
               step: try? read(.getRes, def, unit))
    }

    func validate(_ def: ControlDef, _ unit: UVCUnit, _ values: [Int]) -> String? {
        validateValues(def, values, limits: limits(def, unit))
    }

    func setValue(_ def: ControlDef, _ unit: UVCUnit, _ values: [Int], force: Bool = false, quiet: Bool = false) throws {
        if !force, let msg = validate(def, unit, values) { throw CLIError(msg) }
        if let pre = autoPrerequisites[def.name], let adef = controlDef(named: pre.auto), let aunit = self.unit(for: adef),
           let cur = try? read(.getCur, adef, aunit), cur.first != pre.manual {
            try write(adef, aunit, values: [pre.manual])
            if !quiet { note("set \(pre.auto) to \(pre.manual) so that \(def.name) can be changed") }
        }
        if def.name == "exposure-time", let adef = controlDef(named: "ae-mode"), let aunit = self.unit(for: adef),
           let cur = try? read(.getCur, adef, aunit), let m = cur.first, m != 1 && m != 4 {
            try write(adef, aunit, values: [1])
            if !quiet { note("set ae-mode to 1 (manual) so that exposure-time can be changed; restore with `uvcctl reset ae-mode`") }
        }
        try write(def, unit, values: values)
    }
}

func resolveControl(_ name: String, on cam: UVCCamera) throws -> (ControlDef, UVCUnit) {
    guard let def = controlDef(named: name) else {
        let near = controlTable.map(\.name).filter { $0.contains(name) || name.contains($0) }.prefix(5)
        throw CLIError("unknown control '\(name)'" + (near.isEmpty ? " (run `uvcctl names`)" : " (did you mean: \(near.joined(separator: ", "))?)"))
    }
    guard let unit = cam.unit(for: def) else { throw CLIError("this camera does not support \(name)") }
    return (def, unit)
}

func controlRows(_ cam: UVCCamera) -> [[String: Any]] {
    var rows: [[String: Any]] = []
    for (def, unit) in cam.supported() {
        var row: [String: Any] = ["name": def.name, "help": def.help]
        if let info = try? cam.info(def, unit) { row["canGet"] = info & 1 != 0; row["canSet"] = info & 2 != 0 }
        if let v = try? cam.read(.getCur, def, unit) { row["cur"] = v }
        if let v = try? cam.read(.getMin, def, unit) { row["min"] = v }
        if let v = try? cam.read(.getMax, def, unit) { row["max"] = v }
        if let v = try? cam.read(.getRes, def, unit) { row["step"] = v }
        if let v = try? cam.read(.getDef, def, unit) { row["default"] = v }
        if let pre = autoPrerequisites[def.name] { row["requires"] = "\(pre.auto)=\(pre.manual)" }
        rows.append(row)
    }
    return rows
}

func isAutoControl(_ d: ControlDef) -> Bool {
    d.name.hasSuffix("-auto") || d.name == "ae-mode" || d.name == "autofocus"
}

func resetControls(_ cam: UVCCamera, names: [String], all: Bool, report: (String) -> Void) throws -> [String] {
    var targets: [(ControlDef, UVCUnit)]
    if all {
        targets = cam.supported().filter { d, u in
            guard let info = try? cam.info(d, u), info & 3 == 3 else { return false }
            return (try? cam.read(.getDef, d, u)) != nil
        }
    } else {
        targets = try names.map { try resolveControl($0, on: cam) }
    }
    targets.sort { !isAutoControl($0.0) && isAutoControl($1.0) }
    var done: [String] = []
    for (def, unit) in targets {
        do {
            let d = try cam.read(.getDef, def, unit)
            try cam.setValue(def, unit, d, force: true, quiet: true)
            report("\(def.name) = \(d.map(String.init).joined(separator: " "))")
            done.append(def.name)
        } catch {
            if all { note("\(def.name): skipped (\(error))") } else { throw error }
        }
    }
    return done
}

func savePreset(_ cam: UVCCamera) -> [String: [Int]] {
    var values: [String: [Int]] = [:]
    for (def, unit) in cam.usable() {
        guard let info = try? cam.info(def, unit), info & 3 == 3, !def.name.hasSuffix("-rel"),
              let cur = try? cam.read(.getCur, def, unit) else { continue }
        values[def.name] = cur
    }
    return values
}

func applyPreset(_ cam: UVCCamera, _ values: [String: [Int]]) {
    let ordered = values.keys.compactMap { controlDef(named: $0) }.sorted { !isAutoControl($0) && isAutoControl($1) }
    for def in ordered {
        guard let unit = cam.unit(for: def), let v = values[def.name] else { continue }
        do { try cam.setValue(def, unit, v, force: true, quiet: true) } catch { note("\(def.name): skipped (\(error))") }
    }
}

func waitForCamera(_ spec: String?, seconds: Double) throws -> UVCCamera {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        if let c = try? selectCamera(spec) { return c }
        if Date() >= deadline { throw CLIError("camera did not appear within \(Int(seconds))s") }
        Thread.sleep(forTimeInterval: 0.5)
    }
}
