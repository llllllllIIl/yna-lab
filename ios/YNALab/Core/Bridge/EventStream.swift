import Foundation
import Observation

/// Something that happened on the PC (docs/api.md, "Events").
enum BridgeEvent: Sendable {
    case hello(unread: Int, chats: [PCChat])
    case chat(PCChat)
    case notice(ChatNotice, unread: Int)
    case noticeWithdrawn(id: String, unread: Int)
    case read(ids: [String], unread: Int)
    case delivery(ReplyDelivery)
    case voices(VoicePack.Install)
    /// A problem of the PC, with a sentence for the user.
    case trouble(code: String, text: String)
    /// Too much was missed: load the lists again.
    case reset
}

/// The PC's live side while the app is open: CPU, memory, music and Claude's chats arrive by themselves.
@MainActor
@Observable
final class EventStream {
    enum Topic: String, Sendable { case status, media }

    private(set) var isLive = false
    private(set) var status: PCStatus?
    private(set) var media: MediaState?
    /// When `media` arrived, to know the position in the song now.
    private(set) var mediaAt = Date()
    private(set) var volume: Int?

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private var handlers: [@MainActor (BridgeEvent) -> Void] = []
    @ObservationIgnored private var watchers: [Topic: Int] = [:]
    @ObservationIgnored private var lastSeq = 0
    @ObservationIgnored private var socket: BridgeSocket?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var wanted = false

    init(connection: Connection) {
        self.connection = connection
        connection.onChange { [weak self] _ in self?.update() }
    }

    func onEvent(_ handler: @escaping @MainActor (BridgeEvent) -> Void) { handlers.append(handler) }

    /// Open while the app is in front or something runs in the background.
    func run(_ on: Bool) {
        wanted = on
        update()
    }

    /// Live values are sent only while somebody looks at them. Every watch needs its unwatch.
    func watch(_ topic: Topic) {
        watchers[topic, default: 0] += 1
        sendTopics()
    }

    func unwatch(_ topic: Topic) {
        watchers[topic] = max(0, (watchers[topic] ?? 0) - 1)
        sendTopics()
    }

    private func update() {
        if wanted, connection.isOnline {
            guard worker == nil else { return }
            worker = Task { [weak self] in
                await self?.listen()
                guard let self else { return }
                self.worker = nil
                self.isLive = false
                // Still wanted and the PC still answers: only the socket fell.
                try? await Task.sleep(for: .seconds(1))
                self.update()
            }
        } else {
            socket?.close()
        }
    }

    private func listen() async {
        guard let url = connection.client.socketURL("/ws/events", [URLQueryItem(name: "since", value: String(lastSeq))]) else { return }
        let socket = BridgeSocket(url: url)
        self.socket = socket
        socket.connect()
        sendTopics()
        do {
            for try await message in socket.messages {
                if case .text(let data) = message { receive(data) }
            }
        } catch {
            connection.report(BridgeError.offline)
        }
        socket.close()
        if self.socket === socket { self.socket = nil }
    }

    private func sendTopics() {
        guard let socket else { return }
        struct Watch: Encodable { let type = "watch"; let topics: [String] }
        let message = Watch(topics: watchers.filter { $0.value > 0 }.map(\.key.rawValue).sorted())
        Task { try? await socket.send(message) }
    }

    private struct Envelope: Decodable {
        let type: String
        let seq: Int?
        let unread: Int?
        let chats: [PCChat]?
        let chat: PCChat?
        let notification: ChatNotice?
        let id: String?
        let ids: [String]?
        let status: PCStatus?
        let media: MediaState?
        let volume: Int?
        let install: VoicePack.Install?
        let code: String?
        let text: String?
    }

    /// Separate from `Envelope`: a delivery has a "state" and its own meaning of "id".
    private func receive(_ data: Data) {
        let e: Envelope
        do {
            e = try BridgeJSON.decoder.decode(Envelope.self, from: data)
        } catch {
            PhoneLog.error(.net, "event not understood", ["error": String(describing: error).prefix(300).description])
            return
        }
        if let seq = e.seq { lastSeq = seq }
        switch e.type {
        case "hello":
            isLive = true
            if let status = e.status { self.status = status }
            show(e.media, volume: e.volume)
            tell(.hello(unread: e.unread ?? 0, chats: e.chats ?? []))
        case "status": status = e.status
        case "media": show(e.media, volume: e.volume)
        case "chat": if let chat = e.chat { tell(.chat(chat)) }
        case "notification": if let n = e.notification { tell(.notice(n, unread: e.unread ?? 0)) }
        case "notification_withdrawn": if let id = e.id { tell(.noticeWithdrawn(id: id, unread: e.unread ?? 0)) }
        case "read": tell(.read(ids: e.ids ?? [], unread: e.unread ?? 0))
        case "delivery": if let d = try? BridgeJSON.decoder.decode(ReplyDelivery.self, from: data) { tell(.delivery(d)) }
        case "voices": if let install = e.install { tell(.voices(install)) }
        case "notice": tell(.trouble(code: e.code ?? "", text: e.text ?? ""))
        case "reset":
            lastSeq = 0
            tell(.reset)
        default: break
        }
    }

    private func show(_ media: MediaState?, volume: Int?) {
        self.media = media
        mediaAt = Date()
        if let volume { self.volume = volume }
    }

    private func tell(_ event: BridgeEvent) { handlers.forEach { $0(event) } }
}
