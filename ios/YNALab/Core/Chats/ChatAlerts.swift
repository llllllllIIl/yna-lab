import UIKit
import UserNotifications

/// The news of the chats as notifications of the iPhone: with the picture, and an answer without opening the app.
@MainActor
final class ChatAlerts {
    enum Answer: Sendable {
        case open(chat: String?)
        case read(chat: String)
        case reply(chat: String, title: String, text: String)
    }

    var answered: @MainActor (Answer) async -> Void = { _ in }

    private enum Name { static let answer = "chat.answer", look = "chat.look", reply = "reply", read = "read", chat = "chat", title = "title" }

    private let notifications: PhoneNotifications
    private var badge: Int?

    init(_ notifications: PhoneNotifications) { self.notifications = notifications }

    func start() {
        let reply = UNTextInputNotificationAction(identifier: Name.reply, title: "Rispondi", options: [], textInputButtonTitle: "Invia",
                                                  textInputPlaceholder: "Rispondi a Claude")
        let read = UNNotificationAction(identifier: Name.read, title: "Segna come letta", options: [])
        notifications.subscribe(.chats, categories: [
            UNNotificationCategory(identifier: Name.answer, actions: [reply, read], intentIdentifiers: []),
            UNNotificationCategory(identifier: Name.look, actions: [read], intentIdentifiers: []),
        ]) { [weak self] in await self?.receive($0) }
    }

    func post(_ notice: ChatNotice, picture: Data?, canAnswer: Bool) async {
        let news = ChatWords.news(notice)
        let content = UNMutableNotificationContent()
        content.title = news.title
        content.body = news.text
        content.sound = .default
        content.categoryIdentifier = canAnswer ? Name.answer : Name.look
        // The ones of the same chat stay together.
        content.threadIdentifier = "chats/\(notice.chat.id)"
        content.userInfo = [Name.chat: notice.chat.id, Name.title: notice.chat.title]
        if let picture {
            let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
            try? picture.write(to: file)
            if let attachment = try? UNNotificationAttachment(identifier: notice.id, url: file) { content.attachments = [attachment] }
        }
        try? await notifications.post(.chats, id: notice.id, content)
    }

    func postUnsent(chat: String, title: String) async {
        let content = UNMutableNotificationContent()
        content.title = "La risposta non è partita"
        content.body = "L'ho tenuta nella chat \(title): aprila per riprovare."
        content.sound = .default
        content.userInfo = [Name.chat: chat, Name.title: title]
        try? await notifications.post(.chats, id: "unsent-\(chat)", content)
    }

    func cancel(_ ids: [String]) {
        if !ids.isEmpty { notifications.cancel(.chats, ids: ids) }
    }

    func setBadge(_ count: Int) {
        guard badge != count else { return }
        badge = count
        notifications.setBadge(count)
    }

    private func receive(_ answer: PhoneNotifications.Answer) async {
        let chat = answer.info[Name.chat]
        switch (answer.action, chat) {
        case (Name.read, let chat?): await answered(.read(chat: chat))
        case (Name.reply, let chat?):
            let text = (answer.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { await answered(.reply(chat: chat, title: answer.info[Name.title] ?? "", text: text)) }
        default: await answered(.open(chat: chat))
        }
    }
}
