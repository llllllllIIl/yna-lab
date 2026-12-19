import Foundation
import Network

/// During a "Chiama Claude dal telefono" call: receives iPhone screen pictures from the screen-recording
/// extension on 127.0.0.1:48765 and forwards them to the PC (POST /phone/frame).
final class PhoneFrameRelay {
    static let port: UInt16 = 48765

    private var listener: NWListener?
    private let client: BridgeClient
    private let queue = DispatchQueue(label: "phone-frame-relay")

    init(client: BridgeClient) { self.client = client }

    func start() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        guard let listener = try? NWListener(using: params, on: port) else { return }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    /// Minimal HTTP: headers, Content-Length, body.
    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self).lowercased()
                let length = header.components(separatedBy: "\r\n")
                    .first { $0.hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                let body = buffer[headerEnd.upperBound...]
                if body.count >= length {
                    self.forward(Data(body.prefix(length)))
                    let ok = Data("HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    connection.send(content: ok, completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
            }
            if complete || error != nil || buffer.count > 3 * 1024 * 1024 { connection.cancel(); return }
            self.read(connection, buffer: buffer)
        }
    }

    private func forward(_ jpeg: Data) {
        var request = URLRequest(url: client.url("/phone/frame"))
        request.httpMethod = "POST"
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        if let token = client.token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = jpeg
        URLSession.shared.dataTask(with: request).resume()
    }
}
