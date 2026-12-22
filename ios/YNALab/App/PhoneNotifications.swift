import UIKit
import UserNotifications

/// The notifications of the app and what happens when the user touches one. Every area has its own kinds,
/// and hears only about its own.
@MainActor
final class PhoneNotifications: NSObject {
    enum Area: String, CaseIterable { case chats, agenda, alarms, call }

    /// What the user did with a notification.
    struct Answer: Sendable {
        /// The one given to `post`.
        let id: String
        /// nil: the notification itself was touched; otherwise the identifier of the button.
        let action: String?
        /// Written in the notification's own field.
        let text: String?
        let info: [String: String]
    }

    private struct Subscriber {
        var categories: [UNNotificationCategory]
        var showsInFront: Bool
        var handler: @MainActor (Answer) async -> Void
    }

    private let center = UNUserNotificationCenter.current()
    private var subscribers: [Area: Subscriber] = [:]

    /// Before the end of the launch, or the touch that opened the app is lost.
    func start() { center.delegate = self }

    /// - showsInFront: also while the app is open; otherwise the area tells it in its own way.
    func subscribe(_ area: Area, categories: [UNNotificationCategory] = [], showsInFront: Bool = false,
                   handler: @escaping @MainActor (Answer) async -> Void) {
        subscribers[area] = Subscriber(categories: categories, showsInFront: showsInFront, handler: handler)
        center.setNotificationCategories(Set(subscribers.values.flatMap(\.categories)))
    }

    /// nil: never asked.
    func isAllowed() async -> Bool? {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: nil
        case .denied: false
        default: true
        }
    }

    /// Asks the first time only. Say before what the notifications are for.
    func askPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// The same `id` replaces the notification already there.
    func post(_ area: Area, id: String, _ content: UNMutableNotificationContent, trigger: UNNotificationTrigger? = nil) async throws {
        content.threadIdentifier = content.threadIdentifier.isEmpty ? area.rawValue : content.threadIdentifier
        try await center.add(UNNotificationRequest(identifier: "\(area.rawValue)/\(id)", content: content, trigger: trigger))
    }

    func cancel(_ area: Area, ids: [String]) {
        let all = ids.map { "\(area.rawValue)/\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: all)
        center.removeDeliveredNotifications(withIdentifiers: all)
    }

    /// The ones not delivered yet.
    func pending(_ area: Area) async -> [String] {
        let prefix = "\(area.rawValue)/"
        return await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    func setBadge(_ count: Int) { center.setBadgeCount(count) }

    private nonisolated static func area(of identifier: String) -> (Area, String)? {
        guard let slash = identifier.firstIndex(of: "/"), let area = Area(rawValue: String(identifier[..<slash])) else { return nil }
        return (area, String(identifier[identifier.index(after: slash)...]))
    }
}

extension PhoneNotifications: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        guard let (area, _) = Self.area(of: notification.request.identifier) else { return [.banner, .sound] }
        return await MainActor.run { subscribers[area]?.showsInFront ?? true } ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard let (area, id) = Self.area(of: request.identifier), response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
        let info = request.content.userInfo.reduce(into: [String: String]()) { all, pair in
            if let key = pair.key as? String, let value = pair.value as? String { all[key] = value }
        }
        let action = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? nil : response.actionIdentifier
        let answer = Answer(id: id, action: action, text: (response as? UNTextInputNotificationResponse)?.userText, info: info)
        await handler(of: area)?(answer)
    }

    private func handler(of area: Area) -> (@MainActor (Answer) async -> Void)? { subscribers[area]?.handler }
}

/// The page of YNA Lab in the iPhone's settings, where permissions are given back.
@MainActor
enum PhoneSettings {
    static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    static func openNotifications() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }
}
