import ArgumentParser
import Foundation

struct DeviceOptions: ParsableArguments {
    @Option(name: [.short, .customLong("device")],
            help: "Target camera: list index, part of the name, or VID:PID in hex. Defaults to the first camera.")
    var device: String?

    @Flag(help: "Print machine-readable JSON.")
    var json = false
}

@main
struct Uvcctl: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uvcctl",
        abstract: "Control UVC camera settings (zoom, pan/tilt, focus, exposure, white balance, ...) on macOS.",
        discussion: "Options such as -d and --json go after the subcommand, e.g. `uvcctl get zoom -d OKIOCAM --json`.",
        version: uvcctlVersion,
        subcommands: [List.self, Controls.self, Get.self, Set.self, Reset.self, Names.self, PreviewCommand.self,
                      Capture.self, StreamCommand.self, Timelapse.self, Record.self, Watch.self, Analyze.self, DetectorCommand.self, Ask.self, EndpointCommand.self, PresetCommand.self,
                      Agent.self, Doctor.self, MCP.self])

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List connected UVC cameras.")
        @Flag(help: "Print machine-readable JSON.") var json = false

        func run() throws {
            let cams = cameras()
            if json {
                printJSON(cams.enumerated().map { i, c in
                    ["index": i, "name": c.usb.name, "vendorId": c.usb.vendorID, "productId": c.usb.productID,
                     "serial": c.usb.serial, "controls": c.usable().map { $0.0.name }] as [String: Any]
                })
            } else if cams.isEmpty {
                print("no UVC camera found")
            } else {
                for (i, c) in cams.enumerated() {
                    print("[\(i)] \(c.usb.name)  (\(hex(c.usb.vendorID)):\(hex(c.usb.productID)))  \(c.usable().count) controls")
                }
            }
        }
    }

    struct Names: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List all known control names.")

        func run() {
            for d in controlTable { print("\(d.name.padding(toLength: 30, withPad: " ", startingAt: 0)) \(d.help)") }
        }
    }

    struct Controls: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show supported controls with current value and limits.")
        @OptionGroup var opts: DeviceOptions

        func run() throws {
            let cam = try selectCamera(opts.device)
            let rows = controlRows(cam)
            if opts.json {
                printJSON(["device": cam.usb.name, "controls": rows] as [String: Any])
                return
            }
            print("\(cam.usb.name)  (\(hex(cam.usb.vendorID)):\(hex(cam.usb.productID)))")
            func f(_ v: Any?) -> String {
                guard let a = v as? [Int] else { return "-" }
                return a.map(String.init).joined(separator: ",")
            }
            for r in rows {
                let name = (r["name"] as! String).padding(toLength: 30, withPad: " ", startingAt: 0)
                let acc = ((r["canGet"] as? Bool) == true ? "r" : "-") + ((r["canSet"] as? Bool) == true ? "w" : "-")
                print("\(name) \(acc)  cur=\(f(r["cur"]))  min=\(f(r["min"]))  max=\(f(r["max"]))  step=\(f(r["step"]))  def=\(f(r["default"]))")
            }
        }
    }

    struct Get: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Read the current value of a control.")
        @Argument(help: "Control name (see `uvcctl names`).") var name: String
        @OptionGroup var opts: DeviceOptions

        func run() throws {
            let cam = try selectCamera(opts.device)
            let (def, unit) = try resolveControl(name, on: cam)
            let v = try cam.read(.getCur, def, unit)
            if opts.json { printJSON(["name": def.name, "value": v] as [String: Any]) }
            else { print(v.map(String.init).joined(separator: " ")) }
        }
    }

    struct Set: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Set a control value.",
            discussion: """
            Values are validated against the camera's reported minimum, maximum and step. \
            Controls that depend on an automatic mode (white balance, focus, hue, contrast, exposure time) \
            switch that mode off first and report it on stderr. pan-tilt takes two values in 1/3600 degree units.
            """)
        @Argument(parsing: .allUnrecognized, help: "NAME VALUE...") var args: [String] = []
        @Flag(help: "Skip validation and send the value to the camera as is.") var force = false
        @OptionGroup var opts: DeviceOptions

        func run() throws {
            guard args.count >= 2 else { throw ValidationError("usage: uvcctl set NAME VALUE...") }
            let ints = args.dropFirst().compactMap { Int($0) }
            guard ints.count == args.count - 1 else { throw ValidationError("values must be integers") }
            let cam = try selectCamera(opts.device)
            let (def, unit) = try resolveControl(args[0], on: cam)
            try cam.setValue(def, unit, ints, force: force)
            let now = try cam.read(.getCur, def, unit)
            if opts.json {
                printJSON(["name": def.name, "value": now, "requested": ints] as [String: Any])
            } else {
                print("\(def.name) = \(now.map(String.init).joined(separator: " "))")
                if now != ints { note("the camera reported a different value than requested; it may have rounded it") }
            }
        }
    }

    struct Reset: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Restore controls to their default values.")
        @Argument(help: "Control names to reset.") var names: [String] = []
        @Flag(help: "Reset every writable control.") var all = false
        @OptionGroup var opts: DeviceOptions

        func run() throws {
            let cam = try selectCamera(opts.device)
            if !all && names.isEmpty { throw ValidationError("give control names or --all") }
            _ = try resetControls(cam, names: names, all: all, report: { print($0) })
        }
    }
}
