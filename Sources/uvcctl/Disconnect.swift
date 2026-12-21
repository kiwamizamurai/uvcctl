import AVFoundation
import Foundation

final class DisconnectWatcher {
    private var tokens: [NSObjectProtocol] = []
    private var fired = false
    private let lock = NSLock()

    init(names: [Notification.Name], matches: @escaping (Notification) -> Bool, handler: @escaping () -> Void) {
        for name in names {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let self, matches(n) else { return }
                self.lock.lock()
                let first = !self.fired
                self.fired = true
                self.lock.unlock()
                if first { handler() }
            })
        }
    }

    deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }

    static func forDevice(_ device: AVCaptureDevice, session: AVCaptureSession, handler: @escaping () -> Void) -> DisconnectWatcher {
        DisconnectWatcher(names: [AVCaptureDevice.wasDisconnectedNotification, AVCaptureSession.runtimeErrorNotification], matches: { n in
            if let d = n.object as? AVCaptureDevice { return d.uniqueID == device.uniqueID }
            if let s = n.object as? AVCaptureSession { return s === session && !device.isConnected }
            return false
        }, handler: handler)
    }
}
