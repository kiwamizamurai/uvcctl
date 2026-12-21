import Foundation
import Network

final class MockServer {
    struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data

        var json: [String: Any]? { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "uvcctl.tests.mock")
    private let lock = NSLock()
    private var recorded: [Request] = []
    private let handler: (Request) -> (status: Int, body: Data)
    private(set) var port: UInt16 = 0

    init(handler: @escaping (Request) -> (status: Int, body: Data)) throws {
        self.handler = handler
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] conn in self?.serve(conn, buffer: Data()) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let p = listener.port else {
            throw NSError(domain: "MockServer", code: 1)
        }
        port = p.rawValue
    }

    deinit { listener.cancel() }

    var url: String { "http://127.0.0.1:\(port)/v1" }
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return recorded }

    static func json(_ obj: Any, status: Int = 200) -> (status: Int, body: Data) {
        (status, (try? JSONSerialization.data(withJSONObject: obj)) ?? Data())
    }

    private func serve(_ conn: NWConnection, buffer: Data) {
        if buffer.isEmpty { conn.start(queue: queue) }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, _ in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = self.parse(buf) {
                self.lock.lock(); self.recorded.append(req); self.lock.unlock()
                let reply = self.handler(req)
                let head = "HTTP/1.1 \(reply.status) X\r\nContent-Type: application/json\r\nContent-Length: \(reply.body.count)\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(head.utf8) + reply.body, completion: .contentProcessed { _ in conn.cancel() })
            } else if done {
                conn.cancel()
            } else {
                self.serve(conn, buffer: buf)
            }
        }
    }

    private func parse(_ data: Data) -> Request? {
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<sep.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") {
                headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[sep.upperBound...]
        guard body.count >= length else { return nil }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length)))
    }
}
