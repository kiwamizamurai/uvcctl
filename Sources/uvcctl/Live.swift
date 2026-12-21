import Foundation

final class LiveDetector {
    let command: String
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private let lock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var warm = false
    var startupGrace: TimeInterval = 300
    private let path = NSTemporaryDirectory() + "uvcctl-\(getpid())-live.jpg"

    init(command: String) { self.command = command }

    deinit { stop() }


    private func start() throws {
        stop()
        signal(SIGPIPE, SIG_IGN)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard let self else { return }
            if data.isEmpty { h.readabilityHandler = nil; self.arrived.signal(); return }
            self.lock.lock(); self.buffer.append(data); self.lock.unlock()
            self.arrived.signal()
        }
        try p.run()
        process = p
        input = inPipe.fileHandleForWriting
        warm = false
    }

    func stop() {
        input?.closeFile()
        input = nil
        if let p = process, p.isRunning { p.terminate() }
        process = nil
        lock.lock(); buffer.removeAll(); lock.unlock()
    }

    private func nextLine() -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard let i = buffer.firstIndex(of: 10) else { return nil }
        let line = buffer[buffer.startIndex..<i]
        buffer.removeSubrange(buffer.startIndex...i)
        return Data(line)
    }

    func detect(jpeg: Data, frame: CGSize, timeout: TimeInterval) throws -> Overlay {
        if process?.isRunning != true { try start() }
        lock.lock(); buffer.removeAll(); lock.unlock()
        while arrived.wait(timeout: .now()) == .success {}
        try jpeg.write(to: URL(fileURLWithPath: path))
        let request: [String: Any] = ["path": path, "width": Int(frame.width), "height": Int(frame.height)]
        var line = try JSONSerialization.data(withJSONObject: request)
        line.append(10)
        do { try input?.write(contentsOf: line) } catch {
            stop()
            throw CLIError("the live detector stopped; it will be restarted on the next frame")
        }
        let limit = warm ? timeout : max(timeout, startupGrace)
        let deadline = Date().addingTimeInterval(limit)
        while true {
            if let reply = nextLine() {
                warm = true
                return Overlay.parse(reply, frame: frame)
            }
            if process?.isRunning != true && buffer.isEmpty {
                stop()
                throw CLIError("the live detector exited; it will be restarted on the next frame")
            }
            let left = deadline.timeIntervalSinceNow
            if left <= 0 || arrived.wait(timeout: .now() + left) == .timedOut {
                stop()
                throw CLIError("the live detector did not answer within \(Int(limit))s; restarting it")
            }
        }
    }
}
