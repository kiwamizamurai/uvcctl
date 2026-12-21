import AppKit

struct MenuEntry {
    let title: String
    let action: String
    let key: String
    let label: String
    let modifiers: NSEvent.ModifierFlags

    init(_ title: String, _ action: String, key: String = "", label: String? = nil, modifiers: NSEvent.ModifierFlags = []) {
        self.title = title
        self.action = action
        self.key = key
        self.label = label ?? key
        self.modifiers = modifiers
    }
}

struct MenuSection {
    let title: String
    let entries: [MenuEntry?]
}

private func arrow(_ code: Int) -> String { String(UnicodeScalar(code)!) }

let previewMenu: [MenuSection] = [
    MenuSection(title: "uvcctl", entries: [
        MenuEntry("About uvcctl", "about"),
        nil,
        MenuEntry("Quit uvcctl", "quit", key: "q"),
    ]),
    MenuSection(title: "View", entries: [
        MenuEntry("Show Info Overlay", "hud", key: "i"),
        MenuEntry("Top Left Info", "c1", key: "1"),
        MenuEntry("Top Right Info", "c2", key: "2"),
        MenuEntry("Bottom Left Info", "c3", key: "3"),
        MenuEntry("Bottom Right Info", "c4", key: "4"),
        nil,
        MenuEntry("Cycle Grid", "grid", key: "g"),
        MenuEntry("Toggle Detector", "detect", key: "d"),
        nil,
        MenuEntry("Camera Controls Panel", "panel", key: "p"),
        MenuEntry("Full Screen", "full", key: "f"),
        MenuEntry("Keep on Top", "float", key: "t"),
    ]),
    MenuSection(title: "Camera", entries: [
        MenuEntry("Zoom In", "zoom+", key: "+"),
        MenuEntry("Zoom Out", "zoom-", key: "-"),
        nil,
        MenuEntry("Pan Left", "left", key: arrow(NSLeftArrowFunctionKey), label: "←"),
        MenuEntry("Pan Right", "right", key: arrow(NSRightArrowFunctionKey), label: "→"),
        MenuEntry("Tilt Up", "up", key: arrow(NSUpArrowFunctionKey), label: "↑"),
        MenuEntry("Tilt Down", "down", key: arrow(NSDownArrowFunctionKey), label: "↓"),
        MenuEntry("Go Home", "home", key: "h"),
        nil,
        MenuEntry("Ask the Vision Model", "ask", key: "a"),
        MenuEntry("Save Snapshot", "snap", key: "s"),
    ]),
    MenuSection(title: "Help", entries: [
        MenuEntry("Keyboard Shortcuts", "help", key: "?"),
    ]),
]

let previewKeyBindings: [String: String] = {
    var map: [String: String] = ["\u{1b}": "quit", "=": "zoom+", "/": "help"]
    for section in previewMenu {
        for case let e? in section.entries where !e.key.isEmpty { map[e.key] = e.action }
    }
    return map
}()

let previewActions: Set<String> = {
    var s = Set<String>()
    for section in previewMenu { for case let e? in section.entries { s.insert(e.action) } }
    return s
}()

func buildMenuBar(target: AnyObject, selector: Selector) -> NSMenu {
    let bar = NSMenu()
    for section in previewMenu {
        let host = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: section.title)
        for entry in section.entries {
            guard let e = entry else { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: e.title, action: selector, keyEquivalent: e.key)
            item.keyEquivalentModifierMask = e.modifiers
            item.target = target
            item.representedObject = e.action
            menu.addItem(item)
        }
        host.submenu = menu
        bar.addItem(host)
    }
    return bar
}

func aboutOptions() -> [NSApplication.AboutPanelOptionKey: Any] {
    let credits = """
    Control UVC cameras on macOS: zoom, pan/tilt, focus, exposure and white balance, with live detection overlays.

    Press ? in the window for the keyboard shortcuts.
    In a terminal, run uvcctl --help for every command.

    Settings: \(Config.url.path)
    """
    return [
        .applicationName: "uvcctl",
        .applicationIcon: logoImage(),
        .applicationVersion: uvcctlVersion,
        .version: "",
        .credits: NSAttributedString(string: credits, attributes: [.font: NSFont.systemFont(ofSize: 11)]),
    ]
}
