import Foundation

/// The chats known to the phone: the open ones and, page after page, the older ones.
struct ChatShelf: Codable, Equatable, Sendable {
    /// Chats in one page of the PC.
    static let page = 40

    private(set) var chats: [PCChat] = []
    /// There is nothing older on the PC.
    private(set) var isComplete = false

    /// The ones that need the user, then the ones at work, then the others; the newest first in each group.
    var open: [PCChat] { Self.sorted(chats.filter(\.state.isOpen)) }
    var closed: [PCChat] { Self.sorted(chats.filter { !$0.state.isOpen }) }

    /// Where the next older page begins.
    var end: Date? { chats.filter { !$0.state.isOpen }.map(\.updatedAt).min() }

    /// The first page says everything about the open chats and the most recent ones; what is older stays.
    mutating func take(first page: [PCChat], limit: Int = page) {
        let isWhole = page.count < limit
        let known = Set(page.map(\.id))
        let end = page.filter { !$0.state.isOpen }.map(\.updatedAt).min()
        let older = isWhole ? [] : chats.filter { chat in !chat.state.isOpen && !known.contains(chat.id) && end.map { chat.updatedAt < $0 } ?? false }
        chats = page + older
        isComplete = isWhole || (isComplete && !older.isEmpty)
    }

    mutating func take(older page: [PCChat], limit: Int = page) {
        let known = Set(chats.map(\.id))
        chats += page.filter { !known.contains($0.id) }
        isComplete = page.count < limit
    }

    /// All the chats open now. The others that were open come back with the next page, closed.
    mutating func take(open page: [PCChat]) {
        let known = Set(page.map(\.id))
        chats = page + chats.filter { !$0.state.isOpen && !known.contains($0.id) }
    }

    mutating func put(_ chat: PCChat) {
        if let i = chats.firstIndex(where: { $0.id == chat.id }) { chats[i] = chat } else { chats.append(chat) }
    }

    mutating func markRead(_ id: String) {
        if let i = chats.firstIndex(where: { $0.id == id }) { chats[i].unread = false }
    }

    static func sorted(_ chats: [PCChat]) -> [PCChat] {
        chats.sorted { a, b in
            let (x, y) = (rank(a), rank(b))
            if x != y { return x < y }
            return a.updatedAt == b.updatedAt ? a.id < b.id : a.updatedAt > b.updatedAt
        }
    }

    private static func rank(_ chat: PCChat) -> Int {
        if chat.state.needsUser { return 0 }
        if chat.state == .working { return 1 }
        return chat.unread ? 0 : 2
    }
}
