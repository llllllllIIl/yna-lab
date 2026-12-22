import Foundation

// Claude's chats on the PC and what they notify (docs/api.md).

enum ChatState: String, Codable, Sendable {
    case working
    case needsApproval = "needs_approval"
    case asks
    case done
    case closed

    init(from decoder: Decoder) throws {
        self = ChatState(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .closed
    }

    var isOpen: Bool { self != .closed }
    /// Claude waits for the user.
    var needsUser: Bool { self == .asks || self == .needsApproval }
}

struct ChatImage: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let width: Int
    let height: Int
    let caption: String?
    var aspect: Double { height > 0 ? Double(width) / Double(height) : 1 }
}

struct ChatQuestion: Codable, Hashable, Sendable {
    struct Option: Codable, Hashable, Sendable {
        let label: String
        let detail: String?
    }
    struct Item: Codable, Hashable, Sendable {
        let header: String?
        let text: String
        let multi: Bool
        let options: [Option]
    }
    let id: String
    let items: [Item]
}

enum ReplyWay: String, Codable, Sendable {
    case resume, note, copy, screen, unknown
    init(from decoder: Decoder) throws {
        self = ReplyWay(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

struct PCChat: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let project: String
    let state: ChatState
    let activity: String?
    let since: Date
    let updatedAt: Date
    let lastUser: String?
    let lastClaude: String?
    let images: Int
    let thumbnails: [String]
    let unread: Bool
    let reply: [ReplyWay]
    let question: ChatQuestion?
}

struct ChatMessage: Codable, Hashable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable {
        case user, claude, note
        init(from decoder: Decoder) throws {
            self = Role(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .note
        }
    }
    struct Work: Codable, Hashable, Sendable {
        let seconds: Int
        let tools: Int
    }
    let id: String
    let role: Role
    let text: String
    let at: Date
    let work: Work?
    let images: [ChatImage]
}

struct ChatPage: Codable, Hashable, Sendable {
    let chat: PCChat
    let messages: [ChatMessage]
    let more: Bool
}

struct ReplyTicket: Codable, Hashable, Sendable {
    let deliveryId: String
    let via: ReplyWay
}

struct ChatNotice: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case images, question, approval, done, failed
        init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .done
        }
    }
    struct Chat: Codable, Hashable, Sendable {
        let id: String
        let title: String
    }
    let id: String
    let kind: Kind
    let chat: Chat
    let text: String
    let at: Date
    let images: [ChatImage]
    var read: Bool
}

struct NoticeSettings: Codable, Equatable, Sendable {
    var images: Bool
    var question: Bool
    var approval: Bool
    var done: Bool
    var failed: Bool
    var muted: [String]
}

struct ReplyDelivery: Codable, Hashable, Sendable {
    enum State: String, Codable, Sendable {
        case sent, delivered, working, answered, uncertain, failed
        init(from decoder: Decoder) throws {
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .uncertain
        }
    }
    let id: String
    let clientId: String
    let chatId: String
    let state: State
    let text: String?
}
