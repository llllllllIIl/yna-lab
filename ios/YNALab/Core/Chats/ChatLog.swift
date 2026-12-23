import Foundation

/// The messages of one chat, oldest first, put together page by page.
struct ChatLog: Equatable, Sendable {
    private(set) var messages: [ChatMessage] = []
    /// There are older ones on the PC.
    private(set) var more = false

    /// The end of the chat as it is now. When it does not touch what is known, something is missing between: begin again from here.
    mutating func take(latest page: [ChatMessage], more: Bool) {
        if let first = page.first, let i = messages.firstIndex(where: { $0.id == first.id }) {
            messages = messages[..<i] + page
        } else {
            messages = page
            self.more = more
        }
    }

    mutating func take(older page: [ChatMessage], more: Bool) {
        let known = Set(messages.map(\.id))
        messages = page.filter { !known.contains($0.id) } + messages
        self.more = more
    }
}

/// An answer written on the phone, until it is seen in the chat.
struct OutgoingReply: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case sending, sent, delivered, working
        /// Answered, in a copy of the chat.
        case answered
        /// Refused or never left: the same id can be used again.
        case unsent(String)
        case failed(String)
        case uncertain(String)
    }

    /// The PC never sends the same one twice.
    var id: String
    let text: String
    var way: ReplyWay
    var state = State.sending
    var delivery: String?
    /// The copy where Claude goes on.
    var copy: String?
    /// Messages of the user already there when it left.
    let known: Set<String>

    init(text: String, way: ReplyWay, known: Set<String> = [], id: String = UUID().uuidString.lowercased()) {
        self.id = id
        self.text = text
        self.way = way
        self.known = known
    }

    /// What went wrong, in the user's words.
    var problem: String? {
        switch state {
        case .unsent(let text), .failed(let text), .uncertain(let text): text
        default: nil
        }
    }

    mutating func receive(_ news: ReplyDelivery) {
        delivery = news.id
        switch news.state {
        case .sent: if state == .sending || problem != nil { state = .sent }
        case .delivered: state = .delivered
        case .working: state = .working
        case .answered: state = .answered
        case .uncertain: state = .uncertain(news.text ?? "Forse non è arrivata: controlla la chat sul PC.")
        case .failed: state = .failed(news.text ?? "La risposta non è partita.")
        }
    }

    /// A second try. After a failure or a doubt it is a new message for the PC.
    mutating func beginAgain(newID: String = UUID().uuidString.lowercased()) {
        if case .unsent = state {} else { id = newID }
        state = .sending
        delivery = nil
    }

    /// The chat has it: no need to show it twice.
    func isIn(_ messages: [ChatMessage]) -> Bool {
        messages.contains { message in
            message.id == delivery || (message.role == .user && !known.contains(message.id) && message.text.trimmingCharacters(in: .whitespacesAndNewlines) == text)
        }
    }

    /// Longer ones are refused by the PC.
    static func limit(_ way: ReplyWay) -> Int { way == .note ? 3500 : 20_000 }
}
