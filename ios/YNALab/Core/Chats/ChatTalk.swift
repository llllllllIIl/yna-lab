import Observation
import UIKit

/// One chat open on the phone: its messages and the answers on their way. It goes on when the page is closed.
@MainActor
@Observable
final class ChatTalk {
    let id: String
    private(set) var chat: PCChat?
    private(set) var log = ChatLog()
    private(set) var outgoing: [OutgoingReply] = []
    private(set) var hasLoaded = false
    private(set) var isLoadingOlder = false
    /// Why the messages could not be read.
    private(set) var problem: String?
    var draft: String { didSet { if draft != oldValue { draftChanged(draft) } } }
    /// Chosen by the user among the possible ones.
    var chosenWay: ReplyWay?

    /// The page is on screen: keep it fresh.
    @ObservationIgnored var isWatched = false { didSet { if isWatched, !oldValue { Task { await load() } } } }

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let draftChanged: (String) -> Void
    @ObservationIgnored private let chatChanged: (PCChat) -> Void
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private var soon: Task<Void, Never>?
    @ObservationIgnored private var sending: [String: Task<Void, Never>] = [:]

    init(id: String, chat: PCChat?, draft: String, connection: Connection, draftChanged: @escaping (String) -> Void, chatChanged: @escaping (PCChat) -> Void) {
        self.id = id
        self.chat = chat
        self.draft = draft
        self.connection = connection
        self.draftChanged = draftChanged
        self.chatChanged = chatChanged
    }

    /// How an answer leaves now; `.screen` when only the PC can take it.
    var way: ReplyWay {
        let ways = chat?.reply ?? []
        if let chosenWay, ways.contains(chosenWay) { return chosenWay }
        return ways.first { $0 != .unknown } ?? .resume
    }

    var isBusy: Bool { isWatched || !sending.isEmpty || !outgoing.isEmpty }

    // MARK: Messages

    func load() async {
        if let loading {
            // What is being read may already be old.
            isStale = true
            return await loading.value
        }
        let task = Task {
            repeat {
                isStale = false
                await read()
            } while isStale && !Task.isCancelled
            loading = nil
        }
        loading = task
        await task.value
    }

    private func read() async {
        do {
            let page = try await connection.client.messages(chat: id)
            log.take(latest: page.messages, more: page.more)
            chat = page.chat
            hasLoaded = true
            problem = nil
            dropArrived()
            chatChanged(page.chat)
        } catch is CancellationError {
        } catch {
            connection.report(error)
            problem = (error as? BridgeError)?.message ?? "Qualcosa non ha funzionato."
        }
    }

    func loadOlder() async {
        guard log.more, !isLoadingOlder, let first = log.messages.first else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await connection.client.messages(chat: id, before: first.id)
            log.take(older: page.messages, more: page.more)
        } catch {
            if !(error is CancellationError) { connection.report(error) }
            // Not again at once: the page is still at its top.
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// News from the PC about this chat.
    func receive(_ new: PCChat) {
        chat = new
        guard isWatched || !outgoing.isEmpty else { return }
        soon?.cancel()
        soon = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { await load() }
        }
    }

    // MARK: Answers

    func send(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, way != .screen else { return }
        let known = Set(log.messages.filter { $0.role == .user }.map(\.id))
        let reply = OutgoingReply(text: clean, way: way, known: known)
        outgoing.append(reply)
        if draft.trimmingCharacters(in: .whitespacesAndNewlines) == clean { draft = "" }
        start(reply.id)
    }

    /// For an answer written in a notification: true when the PC has taken it. Otherwise the words stay in the field.
    func sendNow(_ text: String) async -> Bool {
        send(text)
        guard let id = outgoing.last?.id, let task = sending[id] else { return false }
        await task.value
        guard let reply = outgoing.first(where: { $0.id == id }), reply.problem != nil else { return true }
        draft = draft.isEmpty ? reply.text : draft
        discard(id)
        return false
    }

    func sendAgain(_ id: String) {
        guard let i = outgoing.firstIndex(where: { $0.id == id }), outgoing[i].problem != nil else { return }
        outgoing[i].beginAgain()
        // What was possible before may not be now.
        if way != .screen { outgoing[i].way = way }
        start(outgoing[i].id)
    }

    func discard(_ id: String) { outgoing.removeAll { $0.id == id } }

    func receive(_ news: ReplyDelivery) {
        guard let i = outgoing.firstIndex(where: { $0.id == news.clientId || $0.delivery == news.id }) else { return }
        outgoing[i].receive(news)
        if news.chatId != id { outgoing[i].copy = news.chatId }
        switch news.state {
        case .failed, .uncertain: Haptics.warning()
        case .sent: return
        case .delivered, .working: break
        case .answered: if outgoing[i].copy == nil { outgoing.remove(at: i) }
        }
        Task { await load() }
    }

    private func start(_ id: String) {
        sending[id] = Task {
            let hold = UIApplication.shared.beginBackgroundTask(withName: "answer")
            await deliver(id)
            UIApplication.shared.endBackgroundTask(hold)
            sending[id] = nil
        }
    }

    /// Claude can take most of a minute to open: no answer in time is not a failure, the same id asks again without sending twice.
    private func deliver(_ id: String) async {
        guard let reply = outgoing.first(where: { $0.id == id }) else { return }
        let start = ContinuousClock.now
        while !Task.isCancelled {
            do {
                let ticket = try await connection.client.reply(chat: self.id, text: reply.text, via: reply.way.rawValue, clientId: id)
                change(id) { reply in
                    reply.delivery = ticket.deliveryId
                    if ticket.via != .unknown { reply.way = ticket.via }
                    if reply.state == .sending { reply.state = .sent }
                }
                return
            } catch is CancellationError {
                return
            } catch BridgeError.offline where ContinuousClock.now - start < .seconds(50) {
                connection.report(BridgeError.offline)
                try? await Task.sleep(for: .seconds(2))
            } catch {
                connection.report(error)
                change(id) { $0.state = .unsent((error as? BridgeError)?.message ?? "La risposta non è partita.") }
                Haptics.warning()
                // The possible ways may have changed on the PC.
                await load()
                return
            }
        }
    }

    private func change(_ id: String, _ edit: (inout OutgoingReply) -> Void) {
        if let i = outgoing.firstIndex(where: { $0.id == id }) { edit(&outgoing[i]) }
    }

    private func dropArrived() {
        outgoing.removeAll { $0.copy == nil && $0.isIn(log.messages) }
    }
}
