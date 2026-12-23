import Foundation
import Network

/// Hands the pictures to the app through 127.0.0.1: four bytes with the length, then the JPEG. A length of zero says
/// "still recording, nothing changed".
final class FrameSender: @unchecked Sendable {
    /// The app does not listen any more.
    var onOver: (() -> Void)?

    private static let port = NWEndpoint.Port(rawValue: 48_765)!
    private let queue = DispatchQueue(label: "frames")
    private let lock = NSLock()
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var isConnected = false
    private var isBusy = false
    private var isNew = true
    private var lastSend = Date.distantPast
    private var lastConnected = Date()
    private var wasConnected = false

    /// The last picture has left.
    var isReady: Bool { lock.withLock { isConnected && !isBusy } }
    /// The app has just connected and has seen nothing yet.
    var wantsAll: Bool { lock.withLock { isNew } }

    func start() {
        lastConnected = Date()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1)
        timer.setEventHandler { [weak self] in self?.look() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            connection?.cancel()
            connection = nil
        }
    }

    func send(_ picture: Data) {
        lock.withLock {
            isBusy = true
            isNew = false
        }
        queue.async { self.write(picture) }
    }

    private func look() {
        if lock.withLock({ isConnected }) {
            lastConnected = Date()
            if lastSend.timeIntervalSinceNow < -1.8, isReady { write(Data()) }
        } else if lastConnected.timeIntervalSinceNow < (wasConnected ? -10 : -60) {
            timer?.cancel()
            onOver?()
        } else if connection == nil {
            connect()
        }
    }

    private func connect() {
        let new = NWConnection(host: "127.0.0.1", port: Self.port, using: .tcp)
        connection = new
        new.stateUpdateHandler = { [weak self, weak new] state in
            guard let self, let new, connection === new else { return }
            switch state {
            case .ready:
                wasConnected = true
                lock.withLock { (self.isConnected, self.isBusy, self.isNew) = (true, false, true) }
            case .failed, .waiting, .cancelled: lost()
            default: break
            }
        }
        new.start(queue: queue)
    }

    private func lost() {
        lock.withLock { isConnected = false }
        connection?.cancel()
        connection = nil
    }

    private func write(_ picture: Data) {
        guard let connection else { return }
        lastSend = Date()
        var message = withUnsafeBytes(of: UInt32(picture.count).bigEndian) { Data($0) }
        message.append(picture)
        connection.send(content: message, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            lock.withLock { self.isBusy = false }
            if error != nil { lost() }
        })
    }
}
