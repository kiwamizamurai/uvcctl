import Foundation
import Network

final class StreamServer {
    private final class Client {
        let conn: NWConnection
        var busy = false
        init(_ c: NWConnection) { conn = c }
    }

    private let hub: FrameHub
    private let queue = DispatchQueue(label: "uvcctl.server")
    private let listener: NWListener
    private var clients: [Client] = []
    private var timer: DispatchSourceTimer?
    private let fps: Double
    private let quality: Double
    private let width: Int?
    private let loopback: Bool
    private let port: UInt16

    init(hub: FrameHub, host: String, port: UInt16, fps: Double, quality: Double, width: Int?) throws {
        self.hub = hub
        self.fps = fps
        self.quality = quality
        self.width = width
        self.port = port
        self.loopback = ["127.0.0.1", "localhost", "::1"].contains(host)
        let params = NWParameters.tcp
        guard let p = NWEndpoint.Port(rawValue: port) else { throw CLIError("invalid port \(port)") }
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: p)
        listener = try NWListener(using: params)
    }

    func start(onReady: @escaping () -> Void) {
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: onReady()
            case .failed(let e): fail("server failed: \(e)")
            default: break
            }
        }
        listener.start(queue: queue)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / fps)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let req = String(data: data, encoding: .utf8) else { conn.cancel(); return }
            self.route(conn, request: req)
        }
    }

    static func hostAllowed(_ request: String, loopback: Bool) -> Bool {
        guard loopback else { return true }
        for line in request.split(separator: "\r\n") where line.lowercased().hasPrefix("host:") {
            var host = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if host.hasPrefix("[") { host = String(host.dropFirst().prefix { $0 != "]" }) }
            else if let i = host.lastIndex(of: ":") { host = String(host[..<i]) }
            return ["127.0.0.1", "localhost", "::1"].contains(host.lowercased())
        }
        return false
    }

    private func respond(_ conn: NWConnection, status: String, type: String, body: Data) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func route(_ conn: NWConnection, request: String) {
        guard StreamServer.hostAllowed(request, loopback: loopback) else { respond(conn, status: "403 Forbidden", type: "text/plain", body: Data("forbidden".utf8)); return }
        let first = request.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = first.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            respond(conn, status: "405 Method Not Allowed", type: "text/plain", body: Data("method not allowed".utf8))
            return
        }
        let path = parts[1].split(separator: "?").first.map(String.init) ?? "/"
        switch path {
        case "/":
            let html = "<!doctype html><title>uvcctl</title><body style=\"margin:0;background:#111\"><img src=\"/stream\" style=\"width:100%;height:100vh;object-fit:contain\"></body>"
            respond(conn, status: "200 OK", type: "text/html; charset=utf-8", body: Data(html.utf8))
        case "/snapshot.jpg":
            guard let f = hub.latestFrame(), let d = hub.encode(f, format: .jpg, quality: quality, maxWidth: width) else {
                respond(conn, status: "503 Service Unavailable", type: "text/plain", body: Data("no frame yet".utf8))
                return
            }
            respond(conn, status: "200 OK", type: "image/jpeg", body: d)
        case "/stream", "/stream.mjpg":
            let head = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            let client = Client(conn)
            conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
            conn.stateUpdateHandler = { [weak self, weak client] state in
                if case .failed = state, let client { self?.drop(client) }
                if case .cancelled = state, let client { self?.drop(client) }
            }
            clients.append(client)
        default:
            respond(conn, status: "404 Not Found", type: "text/plain", body: Data("not found".utf8))
        }
    }

    private func drop(_ c: Client) {
        queue.async { self.clients.removeAll { $0 === c } }
    }

    private func tick() {
        guard !clients.isEmpty, let f = hub.latestFrame(), let jpeg = hub.encode(f, format: .jpg, quality: quality, maxWidth: width) else { return }
        let head = "--frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpeg.count)\r\n\r\n"
        let part = Data(head.utf8) + jpeg + Data("\r\n".utf8)
        for c in clients where !c.busy {
            c.busy = true
            c.conn.send(content: part, completion: .contentProcessed { [weak self, weak c] err in
                guard let c else { return }
                c.busy = false
                if err != nil { c.conn.cancel(); self?.drop(c) }
            })
        }
    }
}
