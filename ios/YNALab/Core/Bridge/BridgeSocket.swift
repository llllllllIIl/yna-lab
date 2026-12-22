import Foundation

/// One WebSocket to the PC: messages in order, typed sending, and pings that notice a dead link
/// (Wi-Fi gone, PC asleep) within seconds instead of minutes.
final class BridgeSocket: @unchecked Sendable {
    enum Message: Sendable {
        case text(Data)
        case binary(Data)
    }

    enum Failure: Error { case noAnswer }

    /// Ends when the socket closes, with an error unless close() was called.
    let messages: AsyncThrowingStream<Message, Error>

    private let continuation: AsyncThrowingStream<Message, Error>.Continuation
    private let task: URLSessionWebSocketTask
    private let pingEvery: TimeInterval
    private let lock = NSLock()
    private var lastSign = Date()
    private var finished = false
    private var watchdog: Task<Void, Never>?

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 7 * 86_400
        return URLSession(configuration: c)
    }()

    init(_ request: URLRequest, maximumMessageSize: Int = 32 << 20, pingEvery: TimeInterval = 6) {
        (messages, continuation) = AsyncThrowingStream.makeStream()
        task = Self.session.webSocketTask(with: request)
        task.maximumMessageSize = maximumMessageSize
        self.pingEvery = pingEvery
    }

    func connect() {
        touch()
        task.resume()
        receiveNext()
        watchdog = Task { [weak self, pingEvery] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pingEvery / 2))
                guard let self, !Task.isCancelled else { return }
                self.check()
            }
        }
    }

    func send(_ message: some Encodable) async throws {
        let text = String(decoding: try BridgeJSON.encoder.encode(message), as: UTF8.self)
        try await task.send(.string(text))
    }

    func send(binary data: Data) async throws {
        try await task.send(.data(data))
    }

    func close() {
        finish(nil)
        task.cancel(with: .normalClosure, reason: nil)
    }

    private func touch() { lock.withLock { lastSign = Date() } }

    private func check() {
        let silence = lock.withLock { Date().timeIntervalSince(lastSign) }
        if silence > pingEvery * 2 {
            finish(Failure.noAnswer)
            task.cancel()
        } else {
            task.sendPing { [weak self] error in if error == nil { self?.touch() } }
        }
    }

    private func receiveNext() {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                touch()
                switch message {
                case .string(let text): continuation.yield(.text(Data(text.utf8)))
                case .data(let data): continuation.yield(.binary(data))
                @unknown default: break
                }
                receiveNext()
            case .failure(let error):
                finish(error)
            }
        }
    }

    private func finish(_ error: Error?) {
        let first = lock.withLock { () -> Bool in
            defer { finished = true }
            return !finished
        }
        guard first else { return }
        watchdog?.cancel()
        if let error { continuation.finish(throwing: error) } else { continuation.finish() }
    }
}
