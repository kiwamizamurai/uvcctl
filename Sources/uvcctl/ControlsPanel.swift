import AppKit

enum PanelFieldKind: Equatable {
    case slider
    case toggle
}

struct PanelField: Equatable {
    let control: String
    let index: Int
    let label: String
    let min: Int
    let max: Int
    let step: Int
    let kind: PanelFieldKind
}

private let panelFieldNames: [String: [String]] = ["pan-tilt": ["pan", "tilt"], "pan-tilt-rel": ["pan", "tilt"]]

func panelFields(for def: ControlDef, limits: Limits) -> [PanelField] {
    if def.fields.count == 1, def.name.hasSuffix("-auto") || def.name == "autofocus" {
        return [PanelField(control: def.name, index: 0, label: def.name, min: 0, max: 1, step: 1, kind: .toggle)]
    }
    guard def.name != "ae-mode", let mins = limits.min, let maxs = limits.max, mins.count == def.fields.count, maxs.count == def.fields.count else { return [] }
    return (0..<def.fields.count).compactMap { i in
        guard maxs[i] > mins[i] else { return nil }
        let step = max(limits.step?[i] ?? 1, 1)
        let kind: PanelFieldKind = mins[i] == 0 && maxs[i] == 1 ? .toggle : .slider
        let suffix = panelFieldNames[def.name]?[i]
        return PanelField(control: def.name, index: i, label: suffix.map { "\(def.name) \($0)" } ?? def.name, min: mins[i], max: maxs[i], step: step, kind: kind)
    }
}

func snapToStep(_ value: Double, field: PanelField) -> Int {
    let steps = ((value - Double(field.min)) / Double(field.step)).rounded()
    return min(max(field.min + Int(steps) * field.step, field.min), field.max)
}

func panelOrder(_ a: PanelField, _ b: PanelField) -> Bool {
    let ra = rank(a), rb = rank(b)
    return ra == rb ? (a.control, a.index) < (b.control, b.index) : ra < rb
}

private func rank(_ f: PanelField) -> Int {
    if f.control.hasSuffix("-auto") || f.control == "autofocus" { return 0 }
    return f.kind == .toggle ? 1 : 2
}

final class ControlsPanel: NSObject {
    private let camera: UVCCamera
    private let queue: DispatchQueue
    private let panel: NSPanel
    private var fields: [PanelField] = []
    private var sliders: [String: NSSlider] = [:]
    private var toggles: [String: NSButton] = [:]
    private var labels: [String: NSTextField] = [:]
    private var timer: Timer?
    var onError: ((String) -> Void)?
    var windowNumber: Int { panel.windowNumber }

    init(camera: UVCCamera, queue: DispatchQueue) {
        self.camera = camera
        self.queue = queue
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 400), styleMask: [.titled, .closable, .utilityWindow, .resizable],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "Camera Controls"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
    }

    private func key(_ f: PanelField) -> String { "\(f.control)#\(f.index)" }

    func build() {
        var all: [PanelField] = []
        for (def, unit) in camera.usable() {
            guard let info = try? camera.info(def, unit), info & 3 == 3 else { continue }
            all += panelFields(for: def, limits: camera.limits(def, unit))
        }
        fields = all.sorted(by: panelOrder)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        for (n, f) in fields.enumerated() {
            if n > 0, rank(fields[n - 1]) != rank(f) { stack.addArrangedSubview(NSBox.separator(width: 320)) }
            switch f.kind {
            case .toggle:
                let b = NSButton(checkboxWithTitle: f.label, target: self, action: #selector(toggled(_:)))
                b.identifier = NSUserInterfaceItemIdentifier(key(f))
                toggles[key(f)] = b
                stack.addArrangedSubview(b)
            case .slider:
                let name = NSTextField(labelWithString: f.label)
                name.font = .systemFont(ofSize: 12)
                let value = NSTextField(labelWithString: "")
                value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                value.alignment = .right
                labels[key(f)] = value
                let head = NSStackView(views: [name, value])
                head.distribution = .fillEqually
                head.widthAnchor.constraint(equalToConstant: 320).isActive = true
                let s = NSSlider(value: Double(f.min), minValue: Double(f.min), maxValue: Double(f.max), target: self, action: #selector(moved(_:)))
                s.identifier = NSUserInterfaceItemIdentifier(key(f))
                s.isContinuous = true
                s.widthAnchor.constraint(equalToConstant: 320).isActive = true
                sliders[key(f)] = s
                stack.addArrangedSubview(head)
                stack.addArrangedSubview(s)
            }
        }
        let reset = NSButton(title: "Reset to defaults", target: self, action: #selector(resetAll))
        stack.addArrangedSubview(reset)
        stack.layoutSubtreeIfNeeded()
        let content = stack.fittingSize
        stack.frame = NSRect(x: 0, y: 0, width: 372, height: content.height)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 372, height: min(content.height, 640)))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = stack
        panel.contentView = scroll
        panel.setContentSize(NSSize(width: 372, height: max(min(content.height, 640), 120)))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(content.height - scroll.contentSize.height, 0)))
    }

    func toggleVisible(near window: NSWindow?) {
        if panel.isVisible { panel.orderOut(nil); timer?.invalidate(); return }
        if fields.isEmpty { build() }
        if let w = window { panel.setFrameTopLeftPoint(NSPoint(x: w.frame.maxX + 12, y: w.frame.maxY)) }
        panel.orderFront(nil)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        queue.async {
            var current: [String: [Int]] = [:]
            for name in Set(self.fields.map(\.control)) {
                if let def = controlDef(named: name), let unit = self.camera.unit(for: def), let v = try? self.camera.read(.getCur, def, unit) { current[name] = v }
            }
            DispatchQueue.main.async {
                for f in self.fields {
                    guard let v = current[f.control], f.index < v.count else { continue }
                    if let s = self.sliders[self.key(f)], NSApp.currentEvent?.type != .leftMouseDragged {
                        s.doubleValue = Double(v[f.index])
                        self.labels[self.key(f)]?.stringValue = "\(v[f.index])"
                    }
                    self.toggles[self.key(f)]?.state = v[f.index] == 1 ? .on : .off
                }
            }
        }
    }

    private func field(_ id: String?) -> PanelField? { fields.first { key($0) == id } }

    private func write(_ f: PanelField, _ value: Int) {
        queue.async {
            guard let def = controlDef(named: f.control), let unit = self.camera.unit(for: def) else { return }
            do {
                var cur = try self.camera.read(.getCur, def, unit)
                guard f.index < cur.count, cur[f.index] != value else { return }
                cur[f.index] = value
                try self.camera.setValue(def, unit, cur, quiet: true)
            } catch {
                DispatchQueue.main.async { self.onError?("\(error)") }
            }
        }
    }

    @objc private func moved(_ sender: NSSlider) {
        guard let f = field(sender.identifier?.rawValue) else { return }
        let v = snapToStep(sender.doubleValue, field: f)
        labels[key(f)]?.stringValue = "\(v)"
        write(f, v)
    }

    @objc private func toggled(_ sender: NSButton) {
        guard let f = field(sender.identifier?.rawValue) else { return }
        write(f, sender.state == .on ? 1 : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.refresh() }
    }

    @objc private func resetAll() {
        queue.async {
            do { _ = try resetControls(self.camera, names: [], all: true, report: { _ in }) } catch {
                DispatchQueue.main.async { self.onError?("\(error)") }
            }
            DispatchQueue.main.async { self.refresh() }
        }
    }
}

extension NSBox {
    static func separator(width: CGFloat) -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        b.widthAnchor.constraint(equalToConstant: width).isActive = true
        return b
    }
}
