import Foundation

/// Requests to the PC (docs/api.md). Throws BridgeError, or CancellationError when the caller went away:
/// a cancelled request says nothing about the PC.
struct BridgeClient: Sendable {
    let address: HostAddress
    let token: String?

    /// How long the user can be kept waiting.
    enum Patience: TimeInterval, Sendable {
        case probe = 2.5, command = 5, list = 12
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()

    // MARK: PC

    /// Without the token: whoever answers at this address may not be the user's PC.
    func health() async throws -> HealthInfo { try await get("/health", patience: .probe, authorized: false) }

    func pair(code: String, deviceName: String) async throws -> PairingAnswer {
        try decode(await send("POST", "/pair", body: ["code": code, "deviceName": deviceName], authorized: false))
    }

    func network() async throws -> NetworkInfo { try await get("/network") }

    func status() async throws -> PCStatus { try await get("/status") }

    func action(_ action: PCAction) async throws {
        if case .shutdown(let minutes) = action {
            try await post(action.path, ["delayMinutes": minutes])
        } else {
            try await post(action.path)
        }
    }

    func screens() async throws -> [ScreenInfo] { try await get("/screens") }

    /// A JPEG of a monitor as it is now.
    func snapshot(screen: Int, width: Int) async throws -> Data {
        try await raw("GET", "/screens/\(screen)/snapshot.jpg", [URLQueryItem(name: "quality", value: "65"), URLQueryItem(name: "maxWidth", value: String(width))],
                      patience: .list)
    }

    func sendDiagnostics(_ log: Data) async throws {
        _ = try await raw("POST", "/diagnostics/phone", body: log, contentType: "application/x-ndjson", patience: .list)
    }

    // MARK: Music

    /// nil when nothing is playing on the PC.
    func media() async throws -> MediaState? {
        let data = try await send("GET", "/media")
        return data.isEmpty ? nil : try decode(data)
    }

    func artwork(id: String) async throws -> Data {
        try await raw("GET", "/media/artwork", [URLQueryItem(name: "id", value: id)], patience: .list)
    }

    func media(_ command: MediaCommand) async throws { try await post("/media/\(command.rawValue)") }
    func seek(toMs position: Int64) async throws { try await post("/media/seek", ["positionMs": position]) }
    func openMusicSearch(_ query: String) async throws { try await post("/media/open", ["query": query]) }
    func volume() async throws -> Int { (try await get("/volume") as VolumeInfo).percent }
    func setVolume(_ percent: Int) async throws { try await post("/volume", VolumeInfo(percent: min(100, max(0, percent)))) }
    func settings() async throws -> BridgeSettings { try await get("/settings") }
    func setAdMute(_ on: Bool) async throws { try await post("/settings", BridgeSettings(adMute: on)) }
    func eq() async throws -> EqInfo { try await get("/audio/eq") }

    // MARK: Chats

    func chats(query: String? = nil, before: Date? = nil, limit: Int = 40) async throws -> [PCChat] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "query", value: query)) }
        if let before { items.append(URLQueryItem(name: "before", value: before.formatted(.iso8601))) }
        return try await get("/chats", items, patience: .list)
    }

    func messages(chat id: String, before: String? = nil, limit: Int = 40) async throws -> ChatPage {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let before { items.append(URLQueryItem(name: "before", value: before)) }
        return try await get("/chats/\(id)/messages", items, patience: .list)
    }

    func image(chat id: String, image: String, width: Int?) async throws -> Data {
        try await raw("GET", "/chats/\(id)/images/\(image)", width.map { [URLQueryItem(name: "w", value: String($0))] } ?? [], patience: .list)
    }

    func reply(chat id: String, text: String, via: String = "auto", clientId: String) async throws -> ReplyTicket {
        try decode(await send("POST", "/chats/\(id)/reply", body: ["text": text, "via": via, "clientId": clientId], patience: .list))
    }

    func markRead(chat id: String) async throws { try await post("/chats/\(id)/read") }
    func openOnPC(chat id: String) async throws { try await post("/chats/\(id)/open") }

    func notifications(limit: Int = 50) async throws -> [ChatNotice] {
        try await get("/notifications", [URLQueryItem(name: "limit", value: String(limit))], patience: .list)
    }

    func markNotificationsRead(_ ids: [String]) async throws { try await post("/notifications/read", ["ids": ids]) }
    func markAllNotificationsRead() async throws { try await post("/notifications/read", ["all": true]) }
    func noticeSettings() async throws -> NoticeSettings { try await get("/notifications/settings") }
    func setNoticeSettings(_ s: NoticeSettings) async throws { try await post("/notifications/settings", s) }

    // MARK: Voices

    func voices() async throws -> VoicePack { try await get("/voices") }
    func installVoices() async throws { try await post("/voices/install") }
    func removeVoices() async throws { _ = try await send("DELETE", "/voices") }
    func voiceSample(_ id: String) async throws -> Data { try await raw("GET", "/voices/\(id)/sample", patience: .list) }

    // MARK: Calls

    /// What the iPhone's screen ("screen") or its camera ("camera") shows now.
    func sendPhoneFrame(_ jpeg: Data, source: String) async throws {
        _ = try await raw("POST", "/phone/frame", [URLQueryItem(name: "source", value: source)], body: jpeg, contentType: "image/jpeg")
    }

    // MARK: Addresses

    /// For BridgeSocket. The token travels in a header, never in the address.
    func socket(_ path: String, _ query: [URLQueryItem] = []) -> URLRequest? {
        guard let url = address.url(scheme: "ws", path, query) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: Patience.command.rawValue)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    var mp3StreamURL: URL? { address.url("/audio/stream.mp3", [URLQueryItem(name: "token", value: token ?? "")]) }

    // MARK: Plumbing

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem] = [], patience: Patience = .command, authorized: Bool = true) async throws -> T {
        try decode(await raw("GET", path, query, patience: patience, authorized: authorized))
    }

    private func post(_ path: String) async throws { _ = try await send("POST", path) }
    private func post(_ path: String, _ body: some Encodable) async throws { _ = try await send("POST", path, body: body) }

    private func send(_ method: String, _ path: String) async throws -> Data { try await raw(method, path) }

    private func send(_ method: String, _ path: String, body: some Encodable, patience: Patience = .command, authorized: Bool = true) async throws -> Data {
        try await raw(method, path, body: BridgeJSON.encoder.encode(body), patience: patience, authorized: authorized)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try BridgeJSON.decoder.decode(T.self, from: data)
        } catch {
            PhoneLog.error(.net, "answer not understood", ["type": "\(T.self)", "error": String(describing: error).prefix(300).description])
            throw BridgeError.badAnswer
        }
    }

    private func raw(_ method: String, _ path: String, _ query: [URLQueryItem] = [], body: Data? = nil,
                     contentType: String = "application/json", patience: Patience = .command, authorized: Bool = true) async throws -> Data {
        guard let url = address.url(path, query) else { throw BridgeError.offline }
        var request = URLRequest(url: url, timeoutInterval: patience.rawValue)
        request.httpMethod = method
        if authorized, let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError {
            throw Self.meaning(of: error)
        }
        guard let http = response as? HTTPURLResponse else { throw BridgeError.offline }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw authorized ? BridgeError.unauthorized : .wrongCode
        case 429 where !authorized: throw BridgeError.refused("Troppi codici sbagliati. Riprova tra 5 minuti.")
        case 400..<500:
            struct Refusal: Decodable { let error: String? }
            if let text = (try? JSONDecoder().decode(Refusal.self, from: data))?.error { throw BridgeError.refused(text) }
            throw BridgeError.server(http.statusCode)
        default: throw BridgeError.server(http.statusCode)
        }
    }

    static func meaning(of error: URLError) -> Error {
        if error.code == .cancelled || Task.isCancelled { return CancellationError() }
        // The only sign of a refused Local Network permission is in the text of the underlying error.
        if String(describing: error.userInfo).localizedCaseInsensitiveContains("local network prohibited") { return BridgeError.localNetworkDenied }
        return BridgeError.offline
    }
}
