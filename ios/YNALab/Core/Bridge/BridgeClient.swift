import Foundation

/// HTTP client for the PC bridge (docs/api.md). Errors: .offline when the PC can't be reached,
/// .unauthorized when the token is no longer valid (pair again), .server(code) otherwise.
struct BridgeClient: Sendable {
    static let port = 8765

    let host: String
    let token: String?
    var session: URLSession = .shared

    var baseURL: URL {
        let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return URL(string: "http://\(h):\(Self.port)")!
    }

    func url(_ path: String, query: [URLQueryItem] = [], withToken: Bool = false) -> URL {
        var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        var items = query
        if withToken, let token { items.append(URLQueryItem(name: "token", value: token)) }
        c.queryItems = items.isEmpty ? nil : items
        return c.url!
    }

    func webSocketURL(_ path: String, query: [URLQueryItem] = []) -> URL {
        var c = URLComponents(url: url(path, query: query, withToken: true), resolvingAgainstBaseURL: false)!
        c.scheme = "ws"
        return c.url!
    }

    var streamURL: URL { url("/audio/stream.mp3", withToken: true) }
    var artworkURL: URL { url("/media/artwork", withToken: true) }

    // MARK: Requests

    func health() async throws -> HealthInfo { try await get("/health") }

    /// Returns the new token. Wrong code → .badCode with the bridge's Italian message.
    func pair(code: String, deviceName: String) async throws -> String {
        struct Body: Encodable { let code: String; let deviceName: String }
        struct Answer: Decodable { let token: String?; let error: String? }
        let (data, response) = try await raw("POST", "/pair", body: Body(code: code, deviceName: deviceName), authorize: false)
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        if let token = answer?.token, (200..<300).contains(response.statusCode) { return token }
        throw BridgeError.badCode(answer?.error ?? "codice errato")
    }

    func status() async throws -> PCStatus { try await get("/status") }

    func action(_ action: PCAction) async throws {
        if case .shutdown(let minutes) = action {
            struct Body: Encodable { let delayMinutes: Int }
            _ = try await send("POST", action.path, body: Body(delayMinutes: minutes))
        } else {
            _ = try await send("POST", action.path, body: Optional<String>.none)
        }
    }

    /// nil when nothing is playing on the PC.
    func media() async throws -> MediaState? {
        let (data, response) = try await raw("GET", "/media", body: Optional<String>.none)
        try check(response)
        if response.statusCode == 204 || data.isEmpty { return nil }
        return try JSONDecoder().decode(MediaState.self, from: data)
    }

    func mediaCommand(_ command: MediaCommand) async throws {
        _ = try await send("POST", "/media/\(command.rawValue)", body: Optional<String>.none)
    }

    func volume() async throws -> Int { (try await get("/volume") as VolumeInfo).percent }

    func setVolume(_ percent: Int) async throws {
        _ = try await send("POST", "/volume", body: VolumeInfo(percent: max(0, min(100, percent))))
    }

    func settings() async throws -> BridgeSettings { try await get("/settings") }

    func setAdMute(_ on: Bool) async throws {
        _ = try await send("POST", "/settings", body: BridgeSettings(adMute: on))
    }

    func eq() async throws -> EqInfo { try await get("/audio/eq") }

    func setEq(gains: [Float], preset: String) async throws {
        _ = try await send("POST", "/audio/eq", body: EqInfo(gainsDb: gains, preset: preset, bands: nil, presets: nil))
    }

    func screens() async throws -> [ScreenInfo] { try await get("/screens") }

    func sessions() async throws -> [SessionSummary] { try await get("/sessions") }

    // MARK: Plumbing

    func get<T: Decodable>(_ path: String) async throws -> T {
        let data = try await send("GET", path, body: Optional<String>.none)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    func send<B: Encodable>(_ method: String, _ path: String, body: B?) async throws -> Data {
        let (data, response) = try await raw(method, path, body: body)
        try check(response)
        return data
    }

    private func raw<B: Encodable>(_ method: String, _ path: String, body: B?, authorize: Bool = true) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        request.timeoutInterval = 8
        if authorize, let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw BridgeError.offline }
            return (data, http)
        } catch is URLError {
            throw BridgeError.offline
        }
    }

    private func check(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300: return
        case 401: throw BridgeError.unauthorized
        default: throw BridgeError.server(response.statusCode)
        }
    }
}
