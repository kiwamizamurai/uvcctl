import AppKit
import ArgumentParser
import AVFoundation

private let degree = 3600

struct PreviewOptions {
    var device: String?
    var size: String
    var source: DetectorSource?
    var interval: TimeInterval
    var timeout: TimeInterval
    var translator: CachedTranslator?
    var track: String?
    var invertPan: Bool
    var invertTilt: Bool
    var hudEnabled: Bool
    var overlayStdin: Bool
    var endpointName: String?
    var autoplay: [String]
    var shotPath: String?
}

let defaultCorners: [[String]] = [
    ["camera", "mode"],
    ["date", "time"],
    ["zoom", "pantilt", "exposure", "wb"],
    ["detect"],
]

final class PreviewController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let hub: FrameHub
    let camera: UVCCamera?
    let opts: PreviewOptions
    var config = Config.load()
    var window: NSWindow!
    var hudView: HUDView!
    let camQueue = DispatchQueue(label: "uvcctl.camera")
    var analyzer: Analyzer?
    var tracker: Tracker?
    private let lock = NSLock()
    private var values: [String: [Int]] = [:]
    private var limitsCache: [String: Limits] = [:]
    var detectorOn = true
    var lastLatency: TimeInterval = 0
    var autoplayIndex = 0
    var controlsPanel: ControlsPanel?

    init(hub: FrameHub, camera: UVCCamera?, opts: PreviewOptions) {
        self.hub = hub
        self.camera = camera
        self.opts = opts
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { try hub.start() } catch { fail("cannot start the camera: \(error)") }
        hub.onDisconnect = { [weak self] in
            note("the camera was disconnected")
            self?.hudView?.toast("camera disconnected")
            self?.analyzer?.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
        }

        NSApp.applicationIconImage = logoImage()
        NSApp.mainMenu = buildMenuBar(target: self, selector: #selector(menuAction(_:)))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        let video = NSView(frame: container.bounds)
        video.autoresizingMask = [.width, .height]
        video.wantsLayer = true
        video.layer?.backgroundColor = NSColor.black.cgColor
        let layer = AVCaptureVideoPreviewLayer(session: hub.session)
        layer.videoGravity = .resizeAspect
        layer.frame = video.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        video.layer?.addSublayer(layer)
        container.addSubview(video)
        try? hub.applyFormat()

        hudView = HUDView(frame: container.bounds)
        hudView.autoresizingMask = [.width, .height]
        hudView.controller = self
        container.addSubview(hudView)

        let saved = config.hud
        hudView.hudOn = opts.hudEnabled && (saved?.enabled ?? true)
        hudView.corners = saved?.corners ?? [true, true, true, true]
        hudView.gridMode = saved?.grid ?? 0

        window = NSWindow(contentRect: container.frame,
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "uvcctl — \(hub.device.localizedName)"
        window.contentView = container
        window.delegate = self
        window.minSize = NSSize(width: 480, height: 270)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(hudView)
        NSApp.activate(ignoringOtherApps: true)

        if let cam = camera {
            camQueue.async {
                for name in ["zoom", "pan-tilt", "exposure-time", "white-balance"] {
                    if let def = controlDef(named: name), let unit = cam.unit(for: def) {
                        let l = cam.limits(def, unit)
                        self.lock.lock(); self.limitsCache[name] = l; self.lock.unlock()
                    }
                }
            }
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.pollControls() }
        }
        Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.hudView.needsDisplay = true }

        if case .vision(.text)? = opts.source {
            hudView.toast("OCR model loading; the first run can take a minute", seconds: 8)
        }
        if let source = opts.source {
            let a = Analyzer(hub: hub, source: source, interval: opts.interval, timeout: opts.timeout)
            a.translator = opts.translator
            a.onResult = { [weak self] overlay, latency, _ in
                guard let self else { return }
                self.lastLatency = latency
                self.tracker?.follow(overlay)
                DispatchQueue.main.async { self.hudView.setOverlay(overlay) }
            }
            a.onError = { [weak self] msg in DispatchQueue.main.async { self?.hudView.toast("detector: \(msg)") } }
            analyzer = a
            a.start()
        }
        if let cam = camera, let track = opts.track {
            tracker = Tracker(camera: cam, label: track == "*" ? nil : track, invertPan: opts.invertPan, invertTilt: opts.invertTilt)
        }
        if opts.overlayStdin { readOverlayStdin() }
        if !opts.autoplay.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.runAutoplay() }
        }
    }

    @objc func menuAction(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? String { perform(action) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowWillClose(_ notification: Notification) {
        analyzer?.stop()
        hub.stop()
    }

    func readOverlayStdin() {
        Thread.detachNewThread { [weak self] in
            while let line = readLine() {
                guard let self, let data = line.data(using: .utf8) else { continue }
                let overlay = Overlay.parse(data, frame: self.hub.dimensions)
                DispatchQueue.main.async { self.hudView.setOverlay(overlay) }
            }
        }
    }

    func pollControls() {
        guard let cam = camera else { return }
        camQueue.async {
            var fresh: [String: [Int]] = [:]
            for name in ["zoom", "pan-tilt", "exposure-time", "white-balance", "ae-mode"] {
                if let def = controlDef(named: name), let unit = cam.unit(for: def), let v = try? cam.read(.getCur, def, unit) { fresh[name] = v }
            }
            self.lock.lock(); self.values = fresh; self.lock.unlock()
        }
    }

    func value(_ name: String) -> [Int]? { lock.lock(); defer { lock.unlock() }; return values[name] }
    func limits(_ name: String) -> Limits? { lock.lock(); defer { lock.unlock() }; return limitsCache[name] }

    func lines(for corner: Int) -> [String] {
        let names = [config.hud?.topLeft, config.hud?.topRight, config.hud?.bottomLeft, config.hud?.bottomRight][corner] ?? defaultCorners[corner]
        var out: [String] = []
        for n in names {
            switch n {
            case "camera": out.append(hub.device.localizedName)
            case "mode":
                let d = hub.dimensions
                out.append("\(Int(d.width))x\(Int(d.height))  \(String(format: "%.1f", hub.fps)) fps")
            case "date":
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; out.append(f.string(from: Date()))
            case "time":
                let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; out.append(f.string(from: Date()))
            case "zoom":
                if let z = value("zoom")?.first { out.append("zoom \(z)/\(limits("zoom")?.max?.first ?? z)") }
            case "pantilt":
                if let p = value("pan-tilt"), p.count == 2 { out.append("pan \(p[0] / degree)°  tilt \(p[1] / degree)°") }
            case "exposure":
                if let e = value("exposure-time")?.first {
                    let auto = (value("ae-mode")?.first ?? 1) != 1
                    out.append("exposure \(e)\(auto ? " (auto)" : "")")
                }
            case "wb":
                if let w = value("white-balance")?.first { out.append("wb \(w)K") }
            case "detect":
                if analyzer != nil {
                    out.append(detectorOn ? "detector on · \(Int(lastLatency * 1000)) ms" : "detector off")
                }
            default: break
            }
        }
        return out
    }

    func perform(_ action: String) {
        switch action {
        case "quit": NSApp.terminate(nil)
        case "panel":
            guard let cam = camera else { hudView.toast("no UVC camera"); return }
            if controlsPanel == nil {
                controlsPanel = ControlsPanel(camera: cam, queue: camQueue)
                controlsPanel?.onError = { [weak self] in self?.hudView.toast($0) }
            }
            controlsPanel?.toggleVisible(near: window)
        case "about": NSApp.orderFrontStandardAboutPanel(options: aboutOptions())
        case "hud": hudView.hudOn.toggle(); saveHUD()
        case "c1", "c2", "c3", "c4":
            let i = Int(action.dropFirst())! - 1
            hudView.corners[i].toggle(); saveHUD()
        case "grid": hudView.gridMode = (hudView.gridMode + 1) % 4; saveHUD()
        case "help": hudView.showHelp.toggle()
        case "full": window.toggleFullScreen(nil)
        case "float": window.level = window.level == .floating ? .normal : .floating
        case "snap": snapshot()
        case "ask": ask()
        case "detect":
            guard let a = analyzer else { hudView.toast("no detector (start with --detect or --exec)"); return }
            detectorOn.toggle()
            if detectorOn { a.start() } else { a.stop(); hudView.setOverlay(Overlay()) }
        case "home": home()
        case "zoom+": step("zoom", by: 1)
        case "zoom-": step("zoom", by: -1)
        case "left": panTilt(-5 * degree, 0)
        case "right": panTilt(5 * degree, 0)
        case "up": panTilt(0, 5 * degree)
        case "down": panTilt(0, -5 * degree)
        default: break
        }
    }

    func saveHUD() {
        var c = Config.load()
        var h = c.hud ?? HUDSettings()
        h.enabled = hudView.hudOn
        h.corners = hudView.corners
        h.grid = hudView.gridMode
        c.hud = h
        DispatchQueue.global().async { try? c.save() }
    }

    func snapshot() {
        guard let pb = hub.latestFrame(), let data = hub.encode(pb, format: .jpg, quality: 0.95) else { hudView.toast("no frame"); return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/uvcctl")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(timestampName(ext: "jpg"))
        do { try data.write(to: url); hudView.toast("saved \(url.path)") } catch { hudView.toast("\(error)") }
    }

    func ask() {
        guard let ep = try? config.endpoint(named: opts.endpointName) else {
            hudView.toast("no VLM endpoint: uvcctl endpoint add NAME --preset ollama")
            return
        }
        guard let pb = hub.latestFrame(), let data = hub.encode(pb, format: .jpg, quality: 0.85, maxWidth: 1024) else { return }
        hudView.toast("asking \(URL(string: ep.url)?.host ?? "model")…", seconds: 60)
        DispatchQueue.global().async {
            let client = ChatClient(endpoint: ep)
            let text: String
            do { text = try client.complete(system: nil, prompt: defaultAskPrompt, image: data) } catch { text = "\(error)" }
            DispatchQueue.main.async { self.hudView.setAnswer(text) }
        }
    }

    func apply(_ name: String, _ change: @escaping ([Int], Limits) -> [Int]) {
        guard let cam = camera, let def = controlDef(named: name), let unit = cam.unit(for: def) else {
            hudView.toast("\(name) unsupported")
            return
        }
        camQueue.async {
            do {
                let cur = try cam.read(.getCur, def, unit)
                let next = change(cur, cam.limits(def, unit))
                if next != cur { try cam.write(def, unit, values: next) }
                self.lock.lock(); self.values[name] = next; self.lock.unlock()
            } catch {
                DispatchQueue.main.async { self.hudView.toast("\(error)") }
            }
        }
    }

    func step(_ name: String, by delta: Int) {
        apply(name) { cur, l in [min(max(cur[0] + delta, l.min?[0] ?? .min), l.max?[0] ?? .max)] }
    }

    func panTilt(_ dp: Int, _ dt: Int) {
        let ip = (config.hud?.invertPan ?? false) ? -1 : 1
        let it = (config.hud?.invertTilt ?? false) ? -1 : 1
        apply("pan-tilt") { cur, l in
            guard cur.count == 2 else { return cur }
            let p = min(max(cur[0] + dp * ip, l.min?[0] ?? .min), l.max?[0] ?? .max)
            let t = min(max(cur[1] + dt * it, l.min?[1] ?? .min), l.max?[1] ?? .max)
            return [p, t]
        }
    }

    func home() {
        guard let cam = camera else { return }
        camQueue.async {
            for name in ["zoom", "pan-tilt"] {
                if let def = controlDef(named: name), let unit = cam.unit(for: def), let d = try? cam.read(.getDef, def, unit) {
                    try? cam.write(def, unit, values: d)
                }
            }
        }
        hudView.toast("home")
    }

    func runAutoplay() {
        guard autoplayIndex < opts.autoplay.count else { return }
        let a = opts.autoplay[autoplayIndex]
        autoplayIndex += 1
        var delay = 0.9
        if a.hasPrefix("wait:") { delay = Double(a.dropFirst(5)) ?? 1 }
        else if a.hasPrefix("shot:") { screenshot(String(a.dropFirst(5))); delay = 0.3 }
        else if a.hasPrefix("panelshot:") { screenshot(String(a.dropFirst(10)), windowNumber: controlsPanel?.windowNumber); delay = 0.3 }
        else { perform(a) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.runAutoplay() }
    }

    func screenshot(_ path: String, windowNumber: Int? = nil) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(windowNumber ?? window.windowNumber), path]
        try? p.run()
        p.waitUntilExit()
    }
}

final class HUDView: NSView {
    weak var controller: PreviewController?
    var hudOn = true
    var corners = [true, true, true, true]
    var gridMode = 0
    var showHelp = false
    private var overlay = Overlay()
    private var overlayAt = Date.distantPast
    private var toastText: String?
    private var toastUntil = Date.distantPast
    private var answer: String?
    private var answerUntil = Date.distantPast
    private var dragAccum = CGPoint.zero
    private var scrollAccum: CGFloat = 0
    private var dragged = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setOverlay(_ o: Overlay) { overlay = o; overlayAt = Date() }
    func toast(_ s: String, seconds: Double = 3) { toastText = s; toastUntil = Date().addingTimeInterval(seconds) }
    func setAnswer(_ s: String) { answer = s; answerUntil = Date().addingTimeInterval(25); toastText = nil }

    var videoRect: NSRect {
        let d = controller?.hub.dimensions ?? .zero
        guard d.width > 0, d.height > 0 else { return bounds }
        let s = min(bounds.width / d.width, bounds.height / d.height)
        let w = d.width * s, h = d.height * s
        return NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)

    private func attrs(_ color: NSColor = .white, size: CGFloat = 12) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium), .foregroundColor: color]
    }

    private func block(_ lines: [String], corner: Int, in vr: NSRect) {
        guard !lines.isEmpty else { return }
        let a = attrs()
        let sizes = lines.map { ($0 as NSString).size(withAttributes: a) }
        let w = (sizes.map(\.width).max() ?? 0) + 16
        let lh: CGFloat = 17
        let h = CGFloat(lines.count) * lh + 10
        let x = corner % 2 == 0 ? vr.minX + 10 : vr.maxX - w - 10
        let y = corner < 2 ? vr.minY + 10 : vr.maxY - h - 10
        NSColor.black.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 6, yRadius: 6).fill()
        for (i, l) in lines.enumerated() {
            let tw = sizes[i].width
            let tx = corner % 2 == 0 ? x + 8 : x + w - 8 - tw
            (l as NSString).draw(at: NSPoint(x: tx, y: y + 5 + CGFloat(i) * lh), withAttributes: a)
        }
    }

    private func caption(_ text: String, at p: NSPoint, color: NSColor, textColor: NSColor, maxWidth: CGFloat) {
        let a = attrs(textColor, size: 13)
        let rect = (text as NSString).boundingRect(with: NSSize(width: maxWidth, height: 400), options: [.usesLineFragmentOrigin], attributes: a)
        let bg = NSRect(x: p.x, y: p.y, width: rect.width + 12, height: rect.height + 8)
        color.setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(in: NSRect(x: p.x + 6, y: p.y + 4, width: maxWidth, height: rect.height), withAttributes: a)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = controller else { return }
        let vr = videoRect
        let fresh = Date().timeIntervalSince(overlayAt) < max(c.opts.interval * 3, c.lastLatency * 2.5, 3)
        if fresh {
            drawBoxes(overlay.boxes, in: vr)
            for t in overlay.text {
                let y: CGFloat = t.at.hasPrefix("top") ? vr.minY + 90 : vr.maxY - 120
                caption(t.value, at: NSPoint(x: vr.minX + vr.width * 0.15, y: y), color: NSColor.black.withAlphaComponent(0.65), textColor: .white, maxWidth: vr.width * 0.7)
            }
        }
        if gridMode == 1 || gridMode == 3 {
            NSColor.white.withAlphaComponent(0.45).setStroke()
            for i in 1...2 {
                let x = vr.minX + vr.width * CGFloat(i) / 3, y = vr.minY + vr.height * CGFloat(i) / 3
                NSBezierPath.strokeLine(from: NSPoint(x: x, y: vr.minY), to: NSPoint(x: x, y: vr.maxY))
                NSBezierPath.strokeLine(from: NSPoint(x: vr.minX, y: y), to: NSPoint(x: vr.maxX, y: y))
            }
        }
        if gridMode == 2 || gridMode == 3 {
            NSColor.systemGreen.withAlphaComponent(0.7).setStroke()
            let cx = vr.midX, cy = vr.midY
            NSBezierPath.strokeLine(from: NSPoint(x: cx - 14, y: cy), to: NSPoint(x: cx + 14, y: cy))
            NSBezierPath.strokeLine(from: NSPoint(x: cx, y: cy - 14), to: NSPoint(x: cx, y: cy + 14))
        }
        if hudOn {
            for i in 0..<4 where corners[i] { block(c.lines(for: i), corner: i, in: vr) }
        }
        if let a = answer, Date() < answerUntil {
            caption(a, at: NSPoint(x: vr.minX + vr.width * 0.1, y: vr.maxY - 150), color: NSColor.black.withAlphaComponent(0.75), textColor: .white, maxWidth: vr.width * 0.8)
        }
        if let t = toastText, Date() < toastUntil {
            caption(t, at: NSPoint(x: vr.midX - 160, y: vr.maxY - 52), color: NSColor.black.withAlphaComponent(0.7), textColor: .white, maxWidth: 520)
        }
        if hudOn && !showHelp {
            let hint = "? help   uvcctl \(uvcctlVersion)"
            let w = (hint as NSString).size(withAttributes: attrs(.white, size: 11)).width
            (hint as NSString).draw(at: NSPoint(x: vr.midX - w / 2, y: vr.maxY - 22), withAttributes: attrs(NSColor.white.withAlphaComponent(0.55), size: 11))
        }
        if showHelp {
            let help = """
            uvcctl \(uvcctlVersion)   Control UVC cameras on macOS

            +/-  zoom           arrows  pan / tilt        h  home
            i  info overlay     1-4  each corner          g  grid
            d  detector         a  ask the vision model   s  snapshot
            f  full screen      t  keep on top            ?  this help
            q / Esc  quit

            mouse: scroll = zoom   drag = pan/tilt   double-click = home
            every action is also in the menu bar
            terminal: uvcctl --help   ·   settings: \(Config.url.path)
            """
            caption(help, at: NSPoint(x: vr.midX - 300, y: vr.midY - 110), color: NSColor.black.withAlphaComponent(0.85), textColor: .white, maxWidth: 600)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let c = controller else { return }
        if let ch = event.charactersIgnoringModifiers, let a = previewKeyBindings[ch] { c.perform(a) } else { super.keyDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        scrollAccum += event.scrollingDeltaY
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 30 : 1
        while abs(scrollAccum) >= threshold {
            controller?.perform(scrollAccum > 0 ? "zoom+" : "zoom-")
            scrollAccum += scrollAccum > 0 ? -threshold : threshold
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragAccum = .zero
        dragged = false
        if event.clickCount == 2 { controller?.perform("home") }
    }

    override func mouseDragged(with event: NSEvent) {
        dragged = true
        let vr = videoRect
        guard vr.width > 0 else { return }
        dragAccum.x += event.deltaX / vr.width * 78
        dragAccum.y += event.deltaY / vr.height * 44
        let dx = Int(dragAccum.x), dy = Int(dragAccum.y)
        guard dx != 0 || dy != 0 else { return }
        dragAccum.x -= CGFloat(dx)
        dragAccum.y -= CGFloat(dy)
        controller?.panTilt(-dx * degree, dy * degree)
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragged, event.modifierFlags.contains(.option) else { return }
        let vr = videoRect
        let p = convert(event.locationInWindow, from: nil)
        let nx = (p.x - vr.minX) / vr.width - 0.5, ny = (p.y - vr.minY) / vr.height - 0.5
        controller?.panTilt(Int(nx * 78) * degree, -Int(ny * 44) * degree)
    }
}

struct PreviewCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "preview",
        abstract: "Open a live preview window with HUD, detection overlay and camera controls.",
        discussion: """
        Keys: +/- zoom, arrows pan/tilt, h home, i HUD, 1-4 corners, g grid, d detector, a ask the VLM, s snapshot, f fullscreen, t keep on top, ? help, q quit. \
        Mouse: scroll to zoom, drag to pan/tilt, double-click to go home. \
        Detectors are the same as `uvcctl watch`: --detect faces|humans|animals|text|classify|motion or --exec COMMAND. \
        Pipe overlay JSON lines into stdin with --overlay-stdin to draw results from any process.
        """)
    @OptionGroup var cam: CameraOptions
    @Option(help: "Built-in detector drawn over the video.") var detect: String?
    @Option(help: "Shell command that analyzes a frame (see `uvcctl watch --help`).") var exec: String?
    @Option(help: "Long-running command that keeps its model loaded and answers one JSON line per frame.") var live: String?
    @Option(help: "Time between analyses.") var every: String = "500ms"
    @Option(help: "Time limit for one analysis.") var timeout: String = "30s"
    @Option(help: "Translate box labels into this language.") var translateTo: String?
    @Option(help: "Translator: llm or libretranslate:URL.") var translator: String?
    @Option(help: "VLM endpoint name used by the `a` key and the llm translator.") var endpoint: String?
    @Option(help: "Keep the largest box whose label contains this text centered (* for any).") var track: String?
    @Flag(help: "Invert pan while tracking.") var invertPan = false
    @Flag(help: "Invert tilt while tracking.") var invertTilt = false
    @Flag(help: "Start with the HUD hidden.") var noHud = false
    @Flag(help: "Read overlay JSON lines from stdin and draw them.") var overlayStdin = false
    @Option(help: .hidden) var autoplay: String?
    @Option(help: .hidden) var shot: String?

    func run() throws {
        guard let interval = parseDuration(every), let limit = parseDuration(timeout) else {
            throw ValidationError("durations look like 500ms, 2s or 1m")
        }
        let config = Config.load()
        let source = try DetectorSource.parse(detect: detect, exec: exec, live: live, registered: Config.load().detectors ?? [:], registeredLive: Config.load().liveDetectors ?? [:])
        var tr: CachedTranslator?
        if let lang = translateTo { tr = try makeTranslator(spec: translator, target: lang, config: config, endpointName: endpoint) }
        let (hub, uvc) = try makeHub(spec: cam.device, size: cam.size)
        var plan = autoplay.map { $0.split(separator: ",").map(String.init) } ?? []
        if let shot { plan.append("shot:\(shot)"); plan.append("wait:0.5"); plan.append("quit") }
        let options = PreviewOptions(
            device: cam.device, size: cam.size, source: source, interval: interval, timeout: limit, translator: tr, track: track,
            invertPan: invertPan || config.hud?.invertPan == true, invertTilt: invertTilt || config.hud?.invertTilt == true,
            hudEnabled: !noHud, overlayStdin: overlayStdin, endpointName: endpoint, autoplay: plan, shotPath: shot)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = PreviewController(hub: hub, camera: uvc, opts: options)
        app.delegate = controller
        app.run()
    }
}
