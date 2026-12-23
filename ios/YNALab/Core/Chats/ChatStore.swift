import Foundation

/// What the phone remembers of the chats between one start and the next, so that the page is full at once.
struct ChatMemory: Codable, Equatable, Sendable {
    var shelf = ChatShelf()
    var notices: [ChatNotice] = []
    var unread = 0
    var refreshedAt: Date?
    /// Notices already told to the user, newest last.
    var told: [String] = []
    /// Answers begun and not sent.
    var drafts: [String: String] = [:]
}

/// Writes it on the phone a moment after the last change.
@MainActor
final class ChatStore {
    private let file: URL
    private var writing: Task<Void, Never>?

    init(file: URL = URL.applicationSupportDirectory.appending(path: "chats.json")) { self.file = file }

    func load() -> ChatMemory {
        guard let data = try? Data(contentsOf: file), let memory = try? BridgeJSON.decoder.decode(ChatMemory.self, from: data) else { return ChatMemory() }
        return memory
    }

    func save(_ memory: ChatMemory, after delay: Duration = .seconds(1)) {
        writing?.cancel()
        let file = file
        writing = Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let data = try? BridgeJSON.encoder.encode(memory) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Readable while the phone is locked: the news arrive then too.
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
