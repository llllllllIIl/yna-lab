import Foundation
import Network

/// Receives the pictures of the recording extension: another program on the same iPhone, so they travel through 127.0.0.1.
/// Each one is preceded by its length in four bytes; a length of zero means "still here, nothing changed".
final class FrameReceiver: @unchecked Sendable {
    static let port: UInt16 = 48_765
    private static let largest = 2 << 20

    private let queue = DispatchQueue(label: "phone.frames")
    private let handler: @MainActor @Sendable (Data?) -> Void
    private var listener: NWListener?
    private var connection: NWConnection?
    private var isWanted = false

    init(_ handler: @escaping @MainActor @Sendable (Data?) -> Void) { self.handler = handler }

    func start() {
        queue.async { [self] in
            isWanted = true
            open()
        }
    }

    func stop() {
        queue.async { [self] in
            isWanted = false
            connection?.cancel()
            connection = nil
            listener?.cancel()
            listener = nil
        }
    }

    private func open() {
        guard isWanted, listener == nil, let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: port) else { return again() }
        listener.newConnectionHandler = { [weak self] new in self?.accept(new) }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                PhoneLog.warning(.call, "frames: port not available")
                self?.listener?.cancel()
                self?.listener = nil
                self?.again()
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    private func again() {
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.open() }
    }

    /// The newest one wins: a recording that was started again.
    private func accept(_ new: NWConnection) {
        connection?.cancel()
        connection = new
        new.start(queue: queue)
        readLength(new)
    }

    private func readLength(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, error in
            guard let self, error == nil, let data, data.count == 4 else { return connection.cancel() }
            let length = data.reduce(0) { $0 << 8 | Int($1) }
            guard length <= Self.largest else { return connection.cancel() }
            if length == 0 {
                tell(nil)
                readLength(connection)
            } else {
                readPicture(connection, length)
            }
        }
    }

    private func readPicture(_ connection: NWConnection, _ length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, _, error in
            guard let self, error == nil, let data, data.count == length else { return connection.cancel() }
            tell(data)
            readLength(connection)
        }
    }

    private func tell(_ picture: Data?) {
        let handler = handler
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(picture) } }
    }
}
