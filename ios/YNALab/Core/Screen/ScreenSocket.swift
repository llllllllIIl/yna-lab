import Foundation
import Observation
import UIKit

/// Live picture of a PC screen (/ws/screen) and the touch/keyboard messages sent back.
@MainActor
@Observable
final class ScreenSocket {
    private(set) var image: UIImage?
    private(set) var screenSize: CGSize = .zero
    private(set) var connected = false
    private(set) var error: String?

    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var receiver: Task<Void, Never>?

    func connect(client: BridgeClient, screen: Int, fps: Int = 12, maxWidth: Int = 1280) {
        disconnect()
        error = nil
        let url = client.webSocketURL("/ws/screen", query: [
            URLQueryItem(name: "screen", value: String(screen)),
            URLQueryItem(name: "fps", value: String(fps)),
            URLQueryItem(name: "quality", value: "60"),
            URLQueryItem(name: "maxWidth", value: String(maxWidth)),
        ])
        let task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 8 * 1024 * 1024
        self.task = task
        task.resume()
        connected = true
        receiver = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    self.handle(message)
                } catch {
                    // A replaced or closed connection is not an error worth showing.
                    guard !Task.isCancelled, self.task === task else { return }
                    self.connected = false
                    if self.error == nil { self.error = "Connessione allo schermo interrotta" }
                    return
                }
            }
        }
    }

    func disconnect() {
        receiver?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        connected = false
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .data(let data):
            if let img = UIImage(data: data) { image = img }
        case .string(let text):
            guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
            if obj["type"] as? String == "screen", let w = obj["width"] as? Int, let h = obj["height"] as? Int {
                screenSize = CGSize(width: w, height: h)
            } else if obj["type"] as? String == "error" {
                error = obj["message"] as? String
            }
        @unknown default: break
        }
    }

    // MARK: Input (x, y are 0..1 on the PC screen)

    func tap(_ p: CGPoint) { send(["type": "tap", "x": p.x, "y": p.y]) }
    func doubleTap(_ p: CGPoint) { send(["type": "doubletap", "x": p.x, "y": p.y]) }
    func rightClick(_ p: CGPoint) { send(["type": "rightclick", "x": p.x, "y": p.y]) }
    func down(_ p: CGPoint) { send(["type": "down", "x": p.x, "y": p.y]) }
    func move(_ p: CGPoint) { send(["type": "move", "x": p.x, "y": p.y]) }
    func up(_ p: CGPoint) { send(["type": "up", "x": p.x, "y": p.y]) }
    func scroll(_ p: CGPoint, notches: Int) { send(["type": "scroll", "x": p.x, "y": p.y, "dy": notches]) }
    // Trackpad mode: the cursor moves by (dx, dy) PC pixels and clicks where it is.
    func moveCursor(dx: Int, dy: Int) { send(["type": "cursor", "dx": dx, "dy": dy]) }
    func click(right: Bool = false, count: Int = 1) { send(["type": "click", "button": right ? "right" : "left", "count": count]) }
    func press() { send(["type": "press"]) }
    func release() { send(["type": "release"]) }
    func wheel(_ notches: Int) { send(["type": "wheel", "dy": notches]) }

    func type(_ text: String) { send(["type": "text", "text": text]) }
    func key(_ combo: String) { send(["type": "key", "key": combo]) }

    private func send(_ object: [String: Any]) {
        guard let task, let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }
}
