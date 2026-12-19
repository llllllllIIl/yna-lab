import Foundation

enum ChatEvent: Equatable {
    case started(sessionId: String)
    case text(String)
    case toolUse(name: String, summary: String)
    case permission(id: String, tool: String, summary: String)
    case done(sessionId: String?, isError: Bool)
    case error(String)
    case busy

    static func decode(_ text: String) -> ChatEvent? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = o["type"] as? String else { return nil }
        switch type {
        case "started": return .started(sessionId: o["sessionId"] as? String ?? "")
        case "assistant_text": return .text(o["text"] as? String ?? "")
        case "tool_use": return .toolUse(name: o["name"] as? String ?? "", summary: o["summary"] as? String ?? "")
        case "permission_request":
            return .permission(id: o["id"] as? String ?? "", tool: o["toolName"] as? String ?? "", summary: o["summary"] as? String ?? "")
        case "done": return .done(sessionId: o["sessionId"] as? String, isError: o["isError"] as? Bool ?? false)
        case "error": return .error(o["message"] as? String ?? "Errore")
        case "busy": return .busy
        default: return nil
        }
    }
}

protocol CallChat: AnyObject {
    var onEvent: ((ChatEvent) -> Void)? { get set }
    func connect()
    func send(text: String, mode: String, screen: Int, sessionId: String?, agenda: [[String: Any]])
    func respond(permissionId: String, allow: Bool)
    func stop()
    func disconnect()
}

/// WebSocket /ws/chat of the bridge.
final class ChatSocket: CallChat {
    var onEvent: ((ChatEvent) -> Void)?
    private let client: BridgeClient
    private var task: URLSessionWebSocketTask?

    init(client: BridgeClient) { self.client = client }

    func connect() {
        let task = URLSession.shared.webSocketTask(with: client.webSocketURL("/ws/chat"))
        self.task = task
        task.resume()
        receive()
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.string(let text)):
                if let event = ChatEvent.decode(text) { DispatchQueue.main.async { self.onEvent?(event) } }
                self.receive()
            case .success:
                self.receive()
            case .failure:
                DispatchQueue.main.async { self.onEvent?(.error("Collegamento col PC interrotto")) }
            }
        }
    }

    func send(text: String, mode: String, screen: Int, sessionId: String?, agenda: [[String: Any]]) {
        var o: [String: Any] = ["type": "user_message", "text": text, "mode": mode, "screen": screen, "agenda": agenda]
        if let sessionId { o["sessionId"] = sessionId }
        write(o)
    }

    func respond(permissionId: String, allow: Bool) {
        write(["type": "permission_response", "id": permissionId, "allow": allow])
    }

    func stop() { write(["type": "stop"]) }

    func disconnect() {
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
    }

    private func write(_ o: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: o), let s = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(s)) { _ in }
    }
}
