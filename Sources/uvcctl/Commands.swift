import ArgumentParser
import AVFoundation
import Foundation

struct CameraOptions: ParsableArguments {
    @Option(name: [.short, .customLong("device")], help: "Target camera: list index, part of the name, or VID:PID in hex.")
    var device: String?

    @Option(help: "Capture size preset: 480, 720, 1080, 2160 or high.")
    var size: String = "1080"
}

func readAll(_ path: String) throws -> Data {
    if path == "-" { return FileHandle.standardInput.readDataToEndOfFile() }
    guard let d = FileManager.default.contents(atPath: path) else { throw CLIError("cannot read '\(path)'") }
    return d
}

struct Capture: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Capture a single frame to a file or stdout.",
        discussion: "Without -o the frame is saved as uvcctl-YYYYMMDD-HHMMSS.jpg in the current directory. Use -o - to write to stdout.")
    @OptionGroup var cam: CameraOptions
    @Option(name: .shortAndLong, help: "Output path, or - for stdout.") var output: String?
    @Option(help: "Image format: jpg or png.") var format: String = "jpg"
    @Option(help: "Scale down to this width in pixels.") var width: Int?
    @Option(help: "JPEG quality from 0 to 1.") var quality: Double = 0.9
    @Option(help: "Frames to discard first so auto exposure can settle.") var warmup: Int = 8

    func run() throws {
        guard let fmt = ImageFormat(rawValue: format) else { throw ValidationError("--format must be jpg or png") }
        let (hub, _) = try makeHub(spec: cam.device, size: cam.size)
        try hub.start()
        defer { hub.stop() }
        guard let pb = hub.waitForFrame(skipping: warmup, timeout: 8), let data = hub.encode(pb, format: fmt, quality: quality, maxWidth: width) else {
            throw CLIError("no frame received from the camera")
        }
        if output == "-" {
            FileHandle.standardOutput.write(data)
        } else {
            let path = output ?? timestampName(ext: fmt.rawValue)
            try data.write(to: URL(fileURLWithPath: path))
            print(path)
        }
    }
}

struct Record: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Record the camera to a video file.",
        discussion: "Writes H.264 to .mov or .mp4. Stop with Ctrl-C or --duration; the file is finalized either way.")
    @OptionGroup var cam: CameraOptions
    @Option(name: .shortAndLong, help: "Output file (.mov or .mp4).") var output: String?
    @Option(help: "Stop after this long, for example 30s or 5m.") var duration: String?
    @Option(help: "Frames per second written to the file.") var fps: Double = 30
    @Option(help: "Video bitrate in megabits per second.") var bitrate: Double = 8

    func run() throws {
        guard fps > 0, fps <= 120 else { throw ValidationError("--fps must be between 1 and 120") }
        var limit: TimeInterval?
        if let duration {
            guard let d = parseDuration(duration), d > 0 else { throw ValidationError("--duration must be a positive duration such as 30s") }
            limit = d
        }
        let (hub, _) = try makeHub(spec: cam.device, size: cam.size)
        try hub.start()
        defer { hub.stop() }
        guard let first = hub.waitForFrame(skipping: 8, timeout: 8) else { throw CLIError("no frame received from the camera") }
        let path = output ?? timestampName(ext: "mov")
        let recorder = try VideoRecorder(url: URL(fileURLWithPath: path), width: CVPixelBufferGetWidth(first), height: CVPixelBufferGetHeight(first),
                                         bitrate: Int(bitrate * 1_000_000))
        signal(SIGINT, SIG_IGN)
        let stop = DispatchSemaphore(value: 0)
        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        sigint.setEventHandler { stop.signal() }
        sigint.resume()
        hub.onDisconnect = {
            note("the camera was disconnected; finishing the file")
            stop.signal()
        }
        note("recording to \(path); press Ctrl-C to stop")
        let start = Date()
        let tick = 1 / fps
        while true {
            if let frame = hub.latestFrame() { recorder.append(frame) }
            if let limit, Date().timeIntervalSince(start) >= limit { break }
            if stop.wait(timeout: .now() + tick) == .success { break }
        }
        try recorder.finish()
        print(path)
        note("\(recorder.frames) frames, \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }
}

struct Timelapse: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Capture a frame at a fixed interval into a folder.",
        discussion: "Frames are named frame-00001.jpg and so on. Stop with Ctrl-C, --count or --duration. Turn the folder into a video with, for example: ffmpeg -framerate 30 -i frame-%05d.jpg timelapse.mp4")
    @OptionGroup var cam: CameraOptions
    @Option(name: .shortAndLong, help: "Output folder.") var output: String = "timelapse"
    @Option(help: "Time between frames, for example 5s or 2m.") var interval: String = "5s"
    @Option(help: "Stop after this many frames.") var count: Int?
    @Option(help: "Stop after this long, for example 1h.") var duration: String?
    @Option(help: "Image format: jpg or png.") var format: String = "jpg"
    @Option(help: "Scale down to this width in pixels.") var width: Int?
    @Option(help: "JPEG quality from 0 to 1.") var quality: Double = 0.9

    func run() throws {
        guard let fmt = ImageFormat(rawValue: format) else { throw ValidationError("--format must be jpg or png") }
        guard let every = parseDuration(interval), every > 0 else { throw ValidationError("--interval must be a positive duration such as 5s") }
        var limit: TimeInterval?
        if let duration {
            guard let d = parseDuration(duration), d > 0 else { throw ValidationError("--duration must be a positive duration such as 1h") }
            limit = d
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let (hub, _) = try makeHub(spec: cam.device, size: cam.size)
        try hub.start()
        defer { hub.stop() }
        let start = Date()
        var n = 0
        while true {
            let tick = Date()
            guard let pb = hub.waitForFrame(skipping: n == 0 ? 8 : 0, timeout: 8), let data = hub.encode(pb, format: fmt, quality: quality, maxWidth: width) else {
                throw CLIError("no frame received from the camera")
            }
            n += 1
            let path = (output as NSString).appendingPathComponent(String(format: "frame-%05d.%@", n, fmt.rawValue))
            try data.write(to: URL(fileURLWithPath: path))
            print(path)
            fflush(stdout)
            if let count, n >= count { break }
            if let limit, Date().timeIntervalSince(start) + every > limit { break }
            let wait = every - Date().timeIntervalSince(tick)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
    }
}

struct StreamCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stream",
        abstract: "Serve the camera as MJPEG over HTTP.",
        discussion: "Endpoints: / (viewer), /stream (multipart MJPEG), /snapshot.jpg. The server binds to 127.0.0.1 by default; binding to another address exposes the camera to that network.")
    @OptionGroup var cam: CameraOptions
    @Option(help: "Address to bind.") var host: String = "127.0.0.1"
    @Option(help: "Port to listen on.") var port: UInt16 = 8080
    @Option(help: "Frames per second sent to viewers.") var fps: Double = 15
    @Option(help: "JPEG quality from 0 to 1.") var quality: Double = 0.7
    @Option(help: "Scale down to this width in pixels.") var width: Int?

    func run() throws {
        let (hub, _) = try makeHub(spec: cam.device, size: cam.size)
        try hub.start()
        let server = try StreamServer(hub: hub, host: host, port: port, fps: fps, quality: quality, width: width)
        if !["127.0.0.1", "localhost", "::1"].contains(host) {
            note("anyone who can reach \(host):\(port) can watch this camera")
        }
        server.start { note("streaming on http://\(host):\(port)/") }
        withExtendedLifetime(server) { dispatchMain() }
    }
}

struct DetectorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "detector",
        abstract: "Register your own detectors under a name.",
        discussion: "Any command that prints JSON works, so YOLO, SAM, anomalib or a script of yours can be used as --detect NAME in watch, preview and analyze. uvcctl ships no models.",
        subcommands: [Add.self, List.self, Remove.self])

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Register or replace a detector.")
        @Argument(help: "Name to use with --detect.") var name: String
        @Option(help: "Shell command; {frame} is replaced by the image path, otherwise the JPEG is sent on stdin.") var exec: String
        @Flag(help: "Keep the command running: it receives one JSON line per frame and answers one JSON line, so its model loads once.") var live = false

        func run() throws {
            if VisionKind(rawValue: name) != nil || name == "motion" || name.hasPrefix("vision:") {
                throw ValidationError("'\(name)' is a built-in detector name")
            }
            guard name.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
                throw ValidationError("use letters, digits, dot, dash or underscore in the name")
            }
            var config = Config.load()
            if live {
                config.liveDetectors = (config.liveDetectors ?? [:]).merging([name: exec]) { _, new in new }
                config.detectors?[name] = nil
            } else {
                config.detectors = (config.detectors ?? [:]).merging([name: exec]) { _, new in new }
                config.liveDetectors?[name] = nil
            }
            try config.save()
            note("registered \(name); use it with --detect \(name)")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List built-in and registered detectors.")
        @Flag(help: "Print machine-readable JSON.") var json = false

        func run() throws {
            let registered = Config.load().detectors ?? [:]
            let liveRegistered = Config.load().liveDetectors ?? [:]
            let builtin = VisionKind.allCases.map(\.rawValue) + ["motion"]
            if json {
                printJSON(["builtin": builtin, "registered": registered, "live": liveRegistered] as [String: Any])
                return
            }
            print("built-in:   " + builtin.joined(separator: ", "))
            if registered.isEmpty && liveRegistered.isEmpty { print("registered: none (add one with `uvcctl detector add NAME --exec COMMAND`)") }
            for (k, v) in registered.sorted(by: { $0.key < $1.key }) { print("registered: \(k)  \(v)") }
            for (k, v) in liveRegistered.sorted(by: { $0.key < $1.key }) { print("live:       \(k)  \(v)") }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove a registered detector.")
        @Argument var name: String

        func run() throws {
            var config = Config.load()
            guard config.detectors?[name] != nil || config.liveDetectors?[name] != nil else { throw CLIError("no detector named '\(name)'") }
            config.detectors?[name] = nil
            config.liveDetectors?[name] = nil
            try config.save()
            note("removed \(name)")
        }
    }
}

struct Analyze: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run a detector on an image file and print the result as JSON.",
        discussion: "No camera is needed. Use --render to write the image with boxes, masks and labels drawn on it.")
    @Argument(help: "Image file (JPEG or PNG).") var image: String
    @Option(help: "Built-in detector.") var detect: String?
    @Option(help: "Shell command that analyzes the image, as for watch.") var exec: String?
    @Option(help: "Long-running command that answers one JSON line per frame.") var live: String?
    @Option(help: "Analyze only this region, in pixels from the top left: x,y,width,height.") var crop: String?
    @Option(help: "Write the annotated image to this PNG path.") var render: String?
    @Option(help: "Time limit for a custom command.") var timeout: String = "60s"

    func run() throws {
        guard let source = try DetectorSource.parse(detect: detect, exec: exec, live: live, registered: Config.load().detectors ?? [:], registeredLive: Config.load().liveDetectors ?? [:]) else { throw ValidationError("give --detect or --exec") }
        guard let limit = parseDuration(timeout) else { throw ValidationError("--timeout looks like 30s or 2m") }
        var region: CGRect?
        if let crop {
            let n = crop.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard n.count == 4, n[2] > 0, n[3] > 0 else { throw ValidationError("--crop looks like x,y,width,height in pixels") }
            region = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
        }
        let (pb, data) = try loadPixelBuffer(path: image, crop: region)
        let size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        let overlay: Overlay
        switch source {
        case .vision(let kind): overlay = try runVision(kind, pb)
        case .exec(let command): overlay = try runExec(command, jpeg: data, frame: size, timeout: limit)
        case .live(let detector): overlay = try detector.detect(jpeg: data, frame: size, timeout: limit)
        case .motion: throw ValidationError("motion needs a video stream; use watch")
        }
        var obj = overlay.json
        obj["frame"] = ["width": Int(size.width), "height": Int(size.height)]
        printJSON(obj)
        if let render {
            guard let png = renderOverlay(overlay, onto: pb) else { throw CLIError("cannot render the image") }
            try png.write(to: URL(fileURLWithPath: render))
            note("wrote \(render)")
        }
    }
}

struct Watch: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Analyze frames continuously and print one JSON line per result.",
        discussion: """
        Detectors: --detect faces|humans|animals|text|classify|masks|foreground|barcodes|hands|poses|documents|rectangles|saliency (Apple Vision, on device) or motion, \
        or --exec COMMAND to run your own model. The command receives the frame as a JPEG file path \
        ({frame} is replaced, also in $UVCCTL_FRAME) or on stdin when {frame} is absent. It prints JSON on stdout: \
        the uvcctl overlay format, a list of ultralytics-style detections, COCO bbox entries, or plain text. \
        Pixel coordinates are normalized with $UVCCTL_FRAME_WIDTH and $UVCCTL_FRAME_HEIGHT.
        """)
    @OptionGroup var cam: CameraOptions
    @Option(help: "Built-in detector.") var detect: String?
    @Option(help: "Shell command that analyzes a frame.") var exec: String?
    @Option(help: "Long-running command that keeps its model loaded and answers one JSON line per frame.") var live: String?
    @Option(help: "Time between analyses, for example 500ms or 2s.") var every: String = "1s"
    @Option(help: "Time limit for one analysis.") var timeout: String = "30s"
    @Option(help: "Stop after this many results.") var count: Int?
    @Option(help: "Move pan/tilt to keep the largest box whose label contains this text centered. Use * for any box.") var track: String?
    @Flag(help: "Invert the pan direction while tracking.") var invertPan = false
    @Flag(help: "Invert the tilt direction while tracking.") var invertTilt = false
    @Option(help: "Translate box labels (for example OCR text) into this language, such as ja or French.") var translateTo: String?
    @Option(help: "Translator: llm or libretranslate:URL.") var translator: String?
    @Option(help: "Endpoint name used by the llm translator.") var endpoint: String?
    @Option(help: "Fire an event when a box label contains this text.") var when: String?
    @Option(name: .customLong("run"), help: "Shell command run on an event. The event JSON is in $UVCCTL_EVENT.") var runCommand: String?
    @Option(help: "URL that receives the event JSON by POST.") var webhook: String?
    @Flag(help: "Show a macOS notification on an event.") var notify = false
    @Option(help: "Minimum time between events.") var cooldown: String = "30s"

    func run() throws {
        guard let source = try DetectorSource.parse(detect: detect, exec: exec, live: live, registered: Config.load().detectors ?? [:], registeredLive: Config.load().liveDetectors ?? [:]) else {
            throw ValidationError("give --detect or --exec")
        }
        guard let interval = parseDuration(every), let limit = parseDuration(timeout), let cool = parseDuration(cooldown) else {
            throw ValidationError("durations look like 500ms, 2s or 1m")
        }
        let config = Config.load()
        let (hub, uvc) = try makeHub(spec: cam.device, size: cam.size)
        try hub.start()
        guard hub.waitForFrame(skipping: 4, timeout: 8) != nil else { throw CLIError("no frame received from the camera") }
        let analyzer = Analyzer(hub: hub, source: source, interval: interval, timeout: limit)
        if let lang = translateTo {
            analyzer.translator = try makeTranslator(spec: translator, target: lang, config: config, endpointName: endpoint)
        }
        var tracker: Tracker?
        if let track {
            guard let uvc else { throw CLIError("tracking needs a UVC camera with pan/tilt") }
            let settings = config.hud
            tracker = Tracker(camera: uvc, label: track == "*" ? nil : track,
                              invertPan: invertPan || settings?.invertPan == true, invertTilt: invertTilt || settings?.invertTilt == true)
        }
        let iso = ISO8601DateFormatter()
        var emitted = 0
        var lastEvent = Date.distantPast
        let done = DispatchSemaphore(value: 0)
        analyzer.onError = { note($0) }
        analyzer.onResult = { overlay, latency, size in
            var obj = overlay.json
            obj["time"] = iso.string(from: Date())
            obj["latencyMs"] = Int(latency * 1000)
            obj["frame"] = ["width": Int(size.width), "height": Int(size.height)]
            if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]), let line = String(data: data, encoding: .utf8) {
                print(line)
                fflush(stdout)
            }
            tracker?.follow(overlay)
            if let when, overlay.boxes.contains(where: { ($0.original ?? $0.label ?? "").localizedCaseInsensitiveContains(when) }),
               Date().timeIntervalSince(lastEvent) >= cool {
                lastEvent = Date()
                fire(event: obj, run: runCommand, webhook: webhook, notify: notify)
            }
            emitted += 1
            if let count, emitted >= count { done.signal() }
        }
        analyzer.start()
        if count != nil { done.wait(); analyzer.stop(); hub.stop() } else { dispatchMain() }
    }
}

func fire(event: [String: Any], run: String?, webhook: String?, notify: Bool = false) {
    if notify { notifyEvent(event) }
    guard let data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) else { return }
    let json = String(data: data, encoding: .utf8) ?? "{}"
    if let run {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", run]
        var env = ProcessInfo.processInfo.environment
        env["UVCCTL_EVENT"] = json
        p.environment = env
        try? p.run()
    }
    if let webhook, let url = URL(string: webhook) {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        URLSession.shared.dataTask(with: req).resume()
    }
}

struct Ask: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Ask a vision language model about a frame.",
        discussion: "Works with any OpenAI-compatible server (Ollama, llama.cpp, LM Studio, mlx-vlm, vLLM, hosted APIs). Register one with `uvcctl endpoint add`. A frame is sent only to the endpoint you choose, and a note is printed when it is not on this machine.")
    @Argument(help: "Question for the model.") var prompt: String = defaultAskPrompt
    @OptionGroup var cam: CameraOptions
    @Option(help: "Use this image file (or - for stdin) instead of the camera.") var image: String?
    @Option(help: "Registered endpoint name.") var endpoint: String?
    @Option(help: "Endpoint URL, overriding the registered one.") var url: String?
    @Option(help: "Model name, overriding the registered one.") var model: String?
    @Option(help: "System prompt.") var system: String?
    @Option(help: "Scale the frame down to this width before sending.") var width: Int = 1024
    @Flag(help: "Print machine-readable JSON.") var json = false

    func run() throws {
        let config = Config.load()
        var ep: Endpoint
        if let url { ep = Endpoint(url: url, model: model, apiKeyEnv: nil) } else {
            ep = try config.endpoint(named: endpoint)
            if let model { ep.model = model }
        }
        var data: Data
        var mime = "image/jpeg"
        if let image {
            data = try readAll(image)
            if data.starts(with: [0x89, 0x50]) { mime = "image/png" }
        } else {
            let (hub, _) = try makeHub(spec: cam.device, size: cam.size)
            try hub.start()
            defer { hub.stop() }
            guard let pb = hub.waitForFrame(skipping: 8, timeout: 8), let d = hub.encode(pb, format: .jpg, quality: 0.85, maxWidth: width) else {
                throw CLIError("no frame received from the camera")
            }
            data = d
        }
        let client = ChatClient(endpoint: ep)
        client.noteSending(bytes: data.count)
        let t0 = Date()
        let answer = try client.complete(system: system, prompt: prompt, image: data, mime: mime)
        if json {
            var out: [String: Any] = ["answer": answer, "latencyMs": Int(Date().timeIntervalSince(t0) * 1000)]
            if let m = ep.model { out["model"] = m }
            printJSON(out)
        } else {
            print(answer)
        }
    }
}

struct EndpointCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "endpoint",
        abstract: "Manage vision language model endpoints.",
        subcommands: [Add.self, ListEndpoints.self, Remove.self, Models.self, Test.self, MakeDefault.self])

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Register an endpoint.",
            discussion: "Presets: \(endpointPresets.keys.sorted().joined(separator: ", ")). Example: uvcctl endpoint add local --preset ollama --model qwen2.5vl")
        @Argument(help: "Name for the endpoint.") var name: String
        @Option(help: "Preset that fills in the URL.") var preset: String?
        @Option(help: "Base URL ending in /v1.") var url: String?
        @Option(help: "Model name. Optional for servers that host a single model.") var model: String?
        @Option(help: "Environment variable that holds the API key.") var keyEnv: String?
        @Flag(help: "Make this the default endpoint.") var makeDefault = false

        func run() throws {
            var u = url
            var key = keyEnv
            if let preset {
                guard let p = endpointPresets[preset] else { throw ValidationError("unknown preset '\(preset)'") }
                u = u ?? p.url
                key = key ?? p.keyEnv
            }
            guard let u else { throw ValidationError("give --url or --preset") }
            var c = Config.load()
            var all = c.endpoints ?? [:]
            all[name] = Endpoint(url: u, model: model, apiKeyEnv: key)
            c.endpoints = all
            if makeDefault || all.count == 1 { c.defaultEndpoint = name }
            try c.save()
            print("saved endpoint '\(name)' -> \(u)")
        }
    }

    struct ListEndpoints: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "List registered endpoints.")
        func run() {
            let c = Config.load()
            for (n, e) in (c.endpoints ?? [:]).sorted(by: { $0.key < $1.key }) {
                print("\(n == c.defaultEndpoint ? "*" : " ") \(n)  \(e.url)  model=\(e.model ?? "(server default)")")
            }
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove an endpoint.")
        @Argument var name: String
        func run() throws {
            var c = Config.load()
            guard c.endpoints?.removeValue(forKey: name) != nil else { throw CLIError("unknown endpoint '\(name)'") }
            if c.defaultEndpoint == name { c.defaultEndpoint = nil }
            try c.save()
        }
    }

    struct Models: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List the models an endpoint serves.")
        @Argument var name: String?
        func run() throws {
            let ep = try Config.load().endpoint(named: name)
            for m in try ChatClient(endpoint: ep, timeout: 15).models() { print(m) }
        }
    }

    struct Test: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Check that an endpoint is reachable and answers.")
        @Argument var name: String?
        func run() throws {
            let ep = try Config.load().endpoint(named: name)
            let client = ChatClient(endpoint: ep, timeout: 60)
            let models = try client.models()
            print("reachable: \(models.count) model(s)")
            let t0 = Date()
            let reply = try client.complete(system: nil, prompt: "Reply with the single word: ok", maxTokens: 8)
            print("answered in \(Int(Date().timeIntervalSince(t0) * 1000)) ms: \(reply)")
        }
    }

    struct MakeDefault: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "default", abstract: "Choose the default endpoint.")
        @Argument var name: String
        func run() throws {
            var c = Config.load()
            guard c.endpoints?[name] != nil else { throw CLIError("unknown endpoint '\(name)'") }
            c.defaultEndpoint = name
            try c.save()
        }
    }
}

struct PresetCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "preset",
        abstract: "Save and restore named sets of camera settings.",
        subcommands: [Save.self, Load.self, ListPresets.self, Show.self, Delete.self])

    struct Save: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Save the current settings under a name.")
        @Argument var name: String
        @OptionGroup var opts: DeviceOptions
        func run() throws {
            let cam = try selectCamera(opts.device)
            var c = Config.load()
            var all = c.presets ?? [:]
            let values = savePreset(cam)
            all[name] = values
            c.presets = all
            try c.save()
            print("saved '\(name)' (\(values.count) controls)")
        }
    }

    struct Load: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Apply a saved preset.")
        @Argument var name: String
        @Option(help: "Wait up to this many seconds for the camera to appear.") var wait: Double = 0
        @OptionGroup var opts: DeviceOptions
        func run() throws {
            guard let values = Config.load().presets?[name] else { throw CLIError("unknown preset '\(name)'") }
            let cam = wait > 0 ? try waitForCamera(opts.device, seconds: wait) : try selectCamera(opts.device)
            applyPreset(cam, values)
            print("applied '\(name)'")
        }
    }

    struct ListPresets: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "List saved presets.")
        func run() {
            for (n, v) in (Config.load().presets ?? [:]).sorted(by: { $0.key < $1.key }) { print("\(n)  (\(v.count) controls)") }
        }
    }

    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the values stored in a preset.")
        @Argument var name: String
        func run() throws {
            guard let v = Config.load().presets?[name] else { throw CLIError("unknown preset '\(name)'") }
            for (k, x) in v.sorted(by: { $0.key < $1.key }) { print("\(k) = \(x.map(String.init).joined(separator: " "))") }
        }
    }

    struct Delete: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Delete a preset.")
        @Argument var name: String
        func run() throws {
            var c = Config.load()
            guard c.presets?.removeValue(forKey: name) != nil else { throw CLIError("unknown preset '\(name)'") }
            try c.save()
        }
    }
}

struct Agent: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Re-apply a preset automatically whenever the camera is plugged in.",
        discussion: "UVC cameras forget their settings when unplugged. The agent is a launchd user agent that starts `uvcctl preset load` when macOS sees the camera appear.",
        subcommands: [Install.self, Uninstall.self, Status.self])

    static func label(_ preset: String) -> String { "io.github.uvcctl.\(preset)" }
    static func plistURL(_ preset: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label(preset)).plist")
    }

    struct Install: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Install the launch agent for a preset.")
        @Argument(help: "Preset to apply.") var preset: String
        @OptionGroup var opts: DeviceOptions
        @Flag(help: "Print the plist instead of installing it.") var dryRun = false

        func run() throws {
            guard Config.load().presets?[preset] != nil else { throw CLIError("unknown preset '\(preset)'; save one with `uvcctl preset save`") }
            let cam = try selectCamera(opts.device)
            let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
            let plist: [String: Any] = [
                "Label": Agent.label(preset),
                "ProgramArguments": [exe, "preset", "load", preset, "-d", "\(hex(cam.usb.vendorID)):\(hex(cam.usb.productID))", "--wait", "15"],
                "RunAtLoad": true,
                "LaunchEvents": ["com.apple.iokit.matching": ["camera": [
                    "idVendor": cam.usb.vendorID, "idProduct": cam.usb.productID,
                    "IOProviderClass": "IOUSBHostDevice", "IOMatchLaunchStream": true,
                ]]],
                "StandardErrorPath": NSTemporaryDirectory() + "uvcctl-agent.log",
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            if dryRun {
                print(String(data: data, encoding: .utf8) ?? "")
                return
            }
            let url = Agent.plistURL(preset)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            let uid = String(getuid())
            _ = shell("launchctl bootout gui/\(uid) \(shellQuote(url.path)) 2>/dev/null")
            let status = shell("launchctl bootstrap gui/\(uid) \(shellQuote(url.path))")
            if status != 0 { throw CLIError("launchctl bootstrap failed (\(status)); the plist is at \(url.path)") }
            print("installed \(url.path)")
        }
    }

    struct Uninstall: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove the launch agent for a preset.")
        @Argument var preset: String
        func run() throws {
            let url = Agent.plistURL(preset)
            _ = shell("launchctl bootout gui/\(getuid()) \(shellQuote(url.path)) 2>/dev/null")
            try? FileManager.default.removeItem(at: url)
            print("removed \(Agent.label(preset))")
        }
    }

    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List installed uvcctl launch agents.")
        func run() throws {
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
            let items = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for f in items.sorted() where f.hasPrefix("io.github.uvcctl.") { print(f) }
        }
    }
}

@discardableResult
func shell(_ command: String) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", command]
    try? p.run()
    p.waitUntilExit()
    return p.terminationStatus
}

struct MCP: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "Run a Model Context Protocol server on stdio.",
        discussion: "Speaks MCP 2026-07-28 (stateless, no initialize handshake) over stdio. Tools: list_cameras, list_controls, get_control, set_control, reset_controls, capture, detect, ask. Add it to an MCP client with the command `uvcctl mcp`.")
    @OptionGroup var cam: CameraOptions

    func run() throws {
        let runner = CameraToolRunner(deviceSpec: cam.device, size: cam.size)
        MCPServer(runner: runner.run).run()
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Diagnose the setup and print a report you can paste into a GitHub issue.",
        discussion: "The report lists the camera model and which controls it advertises versus actually implements. It contains no serial numbers.")
    @Flag(help: "Print machine-readable JSON.") var json = false

    func run() throws {
        var report: [String: Any] = [
            "uvcctl": uvcctlVersion,
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        let auth: String
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: auth = "authorized"
        case .notDetermined: auth = "not determined (macOS asks on first use)"
        case .denied: auth = "denied"
        case .restricted: auth = "restricted"
        @unknown default: auth = "unknown"
        }
        report["cameraPermission"] = auth
        var devices: [[String: Any]] = []
        for c in cameras() {
            var d: [String: Any] = ["name": c.usb.name, "vendorId": hex(c.usb.vendorID), "productId": hex(c.usb.productID)]
            let advertised = c.supported()
            let usable = Set(c.usable().map { $0.0.name })
            d["advertised"] = advertised.map { $0.0.name }
            d["unimplemented"] = advertised.map { $0.0.name }.filter { !usable.contains($0) }
            var problems: [String] = []
            for (def, unit) in c.usable() {
                guard let info = try? c.info(def, unit) else { continue }
                if info & 1 != 0, (try? c.read(.getCur, def, unit)) == nil { problems.append("\(def.name): GET_CUR rejected") }
            }
            d["problems"] = problems
            d["controls"] = controlRows(c)
            devices.append(d)
        }
        report["cameras"] = devices
        let av = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified)
        let uvcNames = cameras().map { $0.usb.name }
        report["videoFormats"] = av.devices.filter { dev in uvcNames.contains { dev.localizedName.localizedCaseInsensitiveContains($0) } }.map { dev -> [String: Any] in
            var seen = Set<String>()
            let modes = dev.formats.compactMap { f -> String? in
                let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                let fps = f.videoSupportedFrameRateRanges.map { Int($0.maxFrameRate) }.max() ?? 0
                let s = "\(dim.width)x\(dim.height)@\(fps)"
                return seen.insert(s).inserted ? s : nil
            }
            return ["name": dev.localizedName, "modes": modes]
        }
        if json {
            printJSON(report)
            return
        }
        print("## uvcctl doctor\n")
        print("- uvcctl: \(uvcctlVersion)\n- macOS: \(report["macOS"]!)\n- camera permission: \(auth)\n")
        if devices.isEmpty { print("No UVC camera found.") }
        for d in devices {
            print("### \(d["name"]!) (\(d["vendorId"]!):\(d["productId"]!))\n")
            print("- advertised controls: \((d["advertised"] as! [String]).count)")
            let un = d["unimplemented"] as! [String]
            print("- advertised but not implemented: \(un.isEmpty ? "none" : un.joined(separator: ", "))")
            let pr = d["problems"] as! [String]
            print("- rejected requests: \(pr.isEmpty ? "none" : "")")
            for p in pr { print("  - \(p)") }
            print("")
        }
        for m in report["videoFormats"] as! [[String: Any]] {
            print("Video modes for \(m["name"]!): \((m["modes"] as! [String]).joined(separator: ", "))")
        }
    }
}
