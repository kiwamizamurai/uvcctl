import AVFoundation
import Foundation

let uvcctlVersion = "0.2.0"

let mcpSupportedVersions = ["2026-07-28"]
let mcpMetaVersion = "io.modelcontextprotocol/protocolVersion"
let mcpMetaServerInfo = "io.modelcontextprotocol/serverInfo"

enum MCPError {
    static let parse = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let unsupportedVersion = -32022
}

struct MCPTool {
    let name: String
    let title: String
    let description: String
    let schema: [String: Any]
    let readOnly: Bool
    let idempotent: Bool
    let openWorld: Bool

    var json: [String: Any] {
        [
            "name": name,
            "title": title,
            "description": description,
            "inputSchema": schema,
            "annotations": [
                "title": title,
                "readOnlyHint": readOnly,
                "destructiveHint": false,
                "idempotentHint": idempotent,
                "openWorldHint": openWorld,
            ] as [String: Any],
        ]
    }
}

func mcpSchema(_ props: [String: Any] = [:], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": props, "required": required, "additionalProperties": false]
}

let mcpTools: [MCPTool] = [
    MCPTool(name: "list_cameras", title: "List cameras",
            description: "List connected UVC cameras and the controls each one actually implements.",
            schema: mcpSchema(), readOnly: true, idempotent: true, openWorld: false),
    MCPTool(name: "list_controls", title: "List controls",
            description: "Show every control of the camera with current value, minimum, maximum, step and default.",
            schema: mcpSchema(), readOnly: true, idempotent: true, openWorld: false),
    MCPTool(name: "get_control", title: "Read a control",
            description: "Read the current value of a control such as zoom or pan-tilt.",
            schema: mcpSchema(["name": ["type": "string", "description": "Control name from list_controls"]], required: ["name"]),
            readOnly: true, idempotent: true, openWorld: false),
    MCPTool(name: "set_control", title: "Set a control",
            description: "Set a control. pan-tilt takes two values in 1/3600 degree units. Values are validated against the camera limits and automatic modes that block the change are switched off first.",
            schema: mcpSchema(["name": ["type": "string"], "value": ["type": "array", "items": ["type": "integer"], "minItems": 1]], required: ["name", "value"]),
            readOnly: false, idempotent: true, openWorld: false),
    MCPTool(name: "reset_controls", title: "Reset controls",
            description: "Restore the given controls, or every writable control when none are given, to their defaults.",
            schema: mcpSchema(["names": ["type": "array", "items": ["type": "string"]]]),
            readOnly: false, idempotent: true, openWorld: false),
    MCPTool(name: "capture", title: "Capture a frame",
            description: "Capture one frame from the camera and return it as an image.",
            schema: mcpSchema(["width": ["type": "integer", "minimum": 16, "description": "Maximum width in pixels"]]),
            readOnly: true, idempotent: false, openWorld: false),
    MCPTool(name: "detect", title: "Detect objects or text",
            description: "Run an on-device Apple Vision detector on a fresh frame. kind is faces, humans, animals, text or classify. Boxes use normalized coordinates with the origin at the top left.",
            schema: mcpSchema(["kind": ["type": "string", "enum": VisionKind.allCases.map(\.rawValue)]], required: ["kind"]),
            readOnly: true, idempotent: false, openWorld: false),
    MCPTool(name: "ask", title: "Ask a vision model",
            description: "Send a fresh frame and a question to the configured vision language model endpoint and return its answer. The frame leaves this computer when the endpoint is remote.",
            schema: mcpSchema(["prompt": ["type": "string"], "endpoint": ["type": "string", "description": "Registered endpoint name"]]),
            readOnly: true, idempotent: false, openWorld: true),
]

typealias MCPToolRunner = (String, [String: Any]) -> [String: Any]

final class MCPServer {
    let runner: MCPToolRunner

    init(runner: @escaping MCPToolRunner) { self.runner = runner }

    static func serverInfo() -> [String: Any] { ["name": "uvcctl", "title": "uvcctl camera control", "version": uvcctlVersion] }

    static let instructions = "Controls UVC cameras on macOS: read and set zoom, pan/tilt, exposure, white balance and more, capture frames, run on-device detectors and ask a vision language model about what the camera sees."

    private func failure(_ id: Any?, _ code: Int, _ message: String, data: [String: Any]? = nil) -> [String: Any] {
        var e: [String: Any] = ["code": code, "message": message]
        if let data { e["data"] = data }
        return ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": e]
    }

    private func success(_ id: Any, _ result: [String: Any]) -> [String: Any] {
        var r = result
        r["resultType"] = "complete"
        var meta = r["_meta"] as? [String: Any] ?? [:]
        meta[mcpMetaServerInfo] = MCPServer.serverInfo()
        r["_meta"] = meta
        return ["jsonrpc": "2.0", "id": id, "result": r]
    }

    func respond(to message: Any) -> [String: Any]? {
        guard let msg = message as? [String: Any], msg["jsonrpc"] as? String == "2.0" else {
            return failure(nil, MCPError.invalidRequest, "expected a JSON-RPC 2.0 request object")
        }
        guard let method = msg["method"] as? String else { return nil }
        guard let id = msg["id"], !(id is NSNull) else { return nil }
        let params = msg["params"] as? [String: Any] ?? [:]

        if method == "initialize" {
            return failure(id, MCPError.methodNotFound,
                           "initialize is not supported: this server speaks MCP \(mcpSupportedVersions.joined(separator: ", ")), which has no handshake. Send server/discover or any request with the protocol version in _meta.",
                           data: ["supported": mcpSupportedVersions])
        }
        guard let version = (params["_meta"] as? [String: Any])?[mcpMetaVersion] as? String else {
            return failure(id, MCPError.invalidParams, "params._meta.\(mcpMetaVersion) is required")
        }
        guard mcpSupportedVersions.contains(version) else {
            return failure(id, MCPError.unsupportedVersion, "Unsupported protocol version",
                           data: ["supported": mcpSupportedVersions, "requested": version])
        }

        switch method {
        case "server/discover":
            return success(id, [
                "supportedVersions": mcpSupportedVersions,
                "capabilities": ["tools": [String: Any]()],
                "instructions": MCPServer.instructions,
                "ttlMs": 3_600_000,
                "cacheScope": "public",
            ])
        case "tools/list":
            return success(id, ["tools": mcpTools.map(\.json), "ttlMs": 3_600_000, "cacheScope": "public"])
        case "tools/call":
            guard let name = params["name"] as? String else {
                return failure(id, MCPError.invalidParams, "tools/call requires a tool name")
            }
            guard mcpTools.contains(where: { $0.name == name }) else {
                return failure(id, MCPError.invalidParams, "Unknown tool: \(name)")
            }
            if let args = params["arguments"], !(args is [String: Any]) {
                return failure(id, MCPError.invalidParams, "arguments must be an object")
            }
            return success(id, runner(name, params["arguments"] as? [String: Any] ?? [:]))
        default:
            return failure(id, MCPError.methodNotFound, "method not found: \(method)")
        }
    }

    func process(line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) else {
            return failure(nil, MCPError.parse, "parse error")
        }
        if obj is [Any] { return failure(nil, MCPError.invalidRequest, "batch requests are not supported") }
        return respond(to: obj)
    }

    func run() -> Never {
        while let line = readLine() {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            if let reply = process(line: line), let d = try? JSONSerialization.data(withJSONObject: reply) {
                FileHandle.standardOutput.write(d + Data("\n".utf8))
            }
        }
        exit(0)
    }
}

final class CameraToolRunner {
    let deviceSpec: String?
    let size: String
    let config: Config
    private var hub: FrameHub?
    private var idleTimer: DispatchSourceTimer?

    init(deviceSpec: String?, size: String, config: Config = Config.load()) {
        self.deviceSpec = deviceSpec
        self.size = size
        self.config = config
    }

    private func text(_ s: String, error: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": s]], "isError": error]
    }

    private func json(_ obj: [String: Any]) -> [String: Any] {
        let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        return ["content": [["type": "text", "text": String(data: d ?? Data(), encoding: .utf8) ?? "{}"]], "structuredContent": obj, "isError": false]
    }

    private func frame() throws -> (FrameHub, CVPixelBuffer) {
        if hub == nil { hub = try makeHub(spec: deviceSpec, size: size).0 }
        let h = hub!
        try h.start()
        guard let f = h.waitForFrame(skipping: 6, timeout: 6) else { throw CLIError("no frame received from the camera") }
        idleTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .global())
        t.schedule(deadline: .now() + 15)
        t.setEventHandler { [weak self] in self?.hub?.stop() }
        t.resume()
        idleTimer = t
        return (h, f)
    }

    func run(_ name: String, _ args: [String: Any]) -> [String: Any] {
        do {
            switch name {
            case "list_cameras":
                return json(["cameras": cameras().enumerated().map { i, c in
                    ["index": i, "name": c.usb.name, "vendorId": c.usb.vendorID, "productId": c.usb.productID,
                     "controls": c.usable().map { $0.0.name }] as [String: Any]
                }])
            case "list_controls":
                let cam = try selectCamera(deviceSpec)
                return json(["device": cam.usb.name, "controls": controlRows(cam)])
            case "get_control":
                let cam = try selectCamera(deviceSpec)
                let (def, unit) = try resolveControl(args["name"] as? String ?? "", on: cam)
                return json(["name": def.name, "value": try cam.read(.getCur, def, unit)])
            case "set_control":
                let cam = try selectCamera(deviceSpec)
                let (def, unit) = try resolveControl(args["name"] as? String ?? "", on: cam)
                var values: [Int] = []
                if let a = args["value"] as? [Any] { values = a.compactMap { ($0 as? NSNumber)?.intValue } }
                else if let n = args["value"] as? NSNumber { values = [n.intValue] }
                try cam.setValue(def, unit, values)
                return json(["name": def.name, "value": try cam.read(.getCur, def, unit)])
            case "reset_controls":
                let cam = try selectCamera(deviceSpec)
                let names = (args["names"] as? [String]) ?? []
                return json(["reset": try resetControls(cam, names: names, all: names.isEmpty, report: { _ in })])
            case "capture":
                let (h, f) = try frame()
                let w = (args["width"] as? NSNumber)?.intValue ?? 1280
                guard let d = h.encode(f, format: .jpg, quality: 0.85, maxWidth: w) else { throw CLIError("encoding failed") }
                return ["content": [["type": "image", "data": d.base64EncodedString(), "mimeType": "image/jpeg"]], "isError": false]
            case "detect":
                let kind = args["kind"] as? String ?? ""
                guard let k = VisionKind(rawValue: kind) else { throw CLIError("kind must be one of \(VisionKind.allCases.map(\.rawValue).joined(separator: ", "))") }
                let (_, f) = try frame()
                return json(try runVision(k, f).json)
            case "ask":
                let (h, f) = try frame()
                let ep = try config.endpoint(named: args["endpoint"] as? String)
                guard let d = h.encode(f, format: .jpg, quality: 0.85, maxWidth: 1024) else { throw CLIError("encoding failed") }
                let client = ChatClient(endpoint: ep)
                client.noteSending(bytes: d.count)
                return text(try client.complete(system: nil, prompt: args["prompt"] as? String ?? defaultAskPrompt, image: d))
            default:
                return text("unknown tool: \(name)", error: true)
            }
        } catch {
            return text("\(error)", error: true)
        }
    }
}
