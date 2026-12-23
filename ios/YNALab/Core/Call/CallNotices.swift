import UserNotifications

/// What a call tells while the app is not in front: Claude asks for something, or the call cannot go on.
@MainActor
final class CallNotices {
    enum Answer {
        case allow(Bool)
        case resume
    }

    var onAnswer: (Answer) -> Void = { _ in }

    private let notifications: PhoneNotifications
    private var asked: String?

    private enum Name {
        static let category = "call.approval", allow = "call.allow", deny = "call.deny", pause = "pause"
    }

    init(_ notifications: PhoneNotifications) {
        self.notifications = notifications
        let category = UNNotificationCategory(identifier: Name.category, actions: [
            // Who finds a locked phone on a table must not be able to say yes.
            UNNotificationAction(identifier: Name.allow, title: "Consenti", options: [.authenticationRequired]),
            UNNotificationAction(identifier: Name.deny, title: "Nega", options: []),
        ], intentIdentifiers: [])
        notifications.subscribe(.call, categories: [category]) { [weak self] answer in self?.received(answer) }
    }

    private func received(_ answer: PhoneNotifications.Answer) {
        if answer.id == Name.pause { return onAnswer(.resume) }
        // An old notification must not answer a new question.
        guard answer.id == asked else { return }
        switch answer.action {
        case Name.allow: onAnswer(.allow(true))
        case Name.deny: onAnswer(.allow(false))
        default: break // touched: the app opens on the call
        }
    }

    func ask(_ approval: CallScene.Approval) {
        asked = approval.id
        let content = UNMutableNotificationContent()
        content.title = "Claude chiede"
        content.body = approval.question
        content.categoryIdentifier = Name.category
        content.sound = .default
        post(approval.id, content)
    }

    func pause() {
        let content = UNMutableNotificationContent()
        content.title = "La chiamata è in pausa"
        content.body = "Tocca per riprendere a parlare con Claude."
        content.sound = .default
        post(Name.pause, content)
    }

    private func post(_ id: String, _ content: UNMutableNotificationContent) {
        Task {
            do { try await notifications.post(.call, id: id, content) } catch { PhoneLog.warning(.call, "notification not shown") }
        }
    }

    func withdraw(_ id: String) {
        guard asked == id else { return }
        asked = nil
        notifications.cancel(.call, ids: [id])
    }

    func withdrawPause() { notifications.cancel(.call, ids: [Name.pause]) }

    func withdrawAll() {
        withdrawPause()
        if let asked { notifications.cancel(.call, ids: [asked]) }
    }

    func stop() {
        withdrawAll()
        asked = nil
        onAnswer = { _ in }
    }
}
