import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// The user's appointments, on this phone only.
@MainActor
@Observable
final class AgendaStore {
    /// What a change to one day of a repeated appointment touches.
    enum Scope { case onlyThis, following, all }

    /// Without the ones of the iPhone's calendar.
    private(set) var entries: [AgendaEntry] = []
    /// Asked by a notification: the page goes there and clears it.
    var dayToOpen: Date?
    let phoneCalendar = PhoneCalendar()

    @ObservationIgnored private var context: ModelContext
    @ObservationIgnored private let notifications: PhoneNotifications
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private let router: Router
    @ObservationIgnored private var items: [UUID: AgendaItem] = [:]
    @ObservationIgnored private var planning: Task<Void, Never>?
    @ObservationIgnored private var planned: [String: AgendaReminders.Notice] = [:]
    @ObservationIgnored private var watchers: [Task<Void, Never>] = []

    private var calendar: Calendar { .current }

    init(store: ModelContainer, router: Router, banners: Banners, notifications: PhoneNotifications) {
        context = store.mainContext
        self.router = router
        self.banners = banners
        self.notifications = notifications
        let done = UNNotificationAction(identifier: "done", title: "Fatto")
        let later = UNNotificationAction(identifier: "later", title: "Tra 10 minuti")
        notifications.subscribe(.agenda, categories: [UNNotificationCategory(identifier: "agenda", actions: [done, later], intentIdentifiers: [])],
                                showsInFront: true) { [weak self] in await self?.answered($0) }
    }

    /// Also from a shortcut, before there is a window.
    func start() {
        guard watchers.isEmpty else { return }
        load()
        for name in [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange] {
            watchers.append(Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name).map({ _ in () }) { self?.planReminders() }
            })
        }
    }

    /// The saved ones could be opened only now.
    func use(_ store: ModelContainer) {
        context = store.mainContext
        load()
    }

    func becameActive() {
        phoneCalendar.check()
        planReminders()
    }

    private func load() {
        do {
            let all = try context.fetch(FetchDescriptor<AgendaItem>())
            for item in all where item.uid == nil { item.uid = UUID() }
            if context.hasChanges { try context.save() }
            items = Dictionary(all.compactMap { item in item.uid.map { ($0, item) } }) { first, _ in first }
        } catch {
            PhoneLog.error(.life, "agenda not readable", ["error": String(describing: error).prefix(200).description])
        }
        refresh()
    }

    private func refresh() {
        entries = items.map { id, item in
            AgendaEntry(id: id, title: item.title, start: item.start, end: item.end, priority: item.priority, done: item.done, notes: item.notes,
                        plan: AgendaPlan(item.planData))
        }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    // MARK: Reading

    func events(in range: DateInterval) -> [AgendaEvent] {
        (AgendaQueries.events(entries, in: range, calendar: calendar) + phoneCalendar.events(in: range)).sorted(by: AgendaQueries.isBefore)
    }

    func events(on day: Date) -> [AgendaEvent] { events(in: AgendaQueries.day(day, calendar: calendar)) }

    func entry(_ id: UUID?) -> AgendaEntry? { id.flatMap { id in entries.first { $0.id == id } } }

    // MARK: Changing

    /// Adds it, or changes the one with the same id.
    func put(_ entry: AgendaEntry) throws {
        let item = items[entry.id] ?? AgendaItem(title: "", start: entry.start, end: entry.end)
        item.uid = entry.id
        item.title = entry.title
        item.start = entry.start
        item.end = entry.end
        item.priority = entry.priority
        item.done = entry.done
        item.notes = entry.notes
        item.planData = entry.plan.data
        if items[entry.id] == nil {
            context.insert(item)
            items[entry.id] = item
        }
        try save()
    }

    func delete(_ id: UUID) throws {
        guard let item = items.removeValue(forKey: id) else { return }
        context.delete(item)
        try save()
    }

    private func save() throws {
        defer {
            refresh()
            planReminders()
        }
        do { try context.save() } catch {
            PhoneLog.error(.life, "agenda not saved", ["error": String(describing: error).prefix(200).description])
            throw error
        }
    }

    /// Everything as it was before the last change: "Annulla".
    func putBack(_ old: [AgendaEntry]) {
        let ids = Set(old.map(\.id))
        attempt {
            for id in Array(items.keys) where !ids.contains(id) { try delete(id) }
            for entry in old where self.entry(entry.id) != entry { try put(entry) }
        }
    }

    /// For the pages: says it when the phone could not save.
    @discardableResult
    func attempt(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            banners.problem("Non sono riuscito a salvarlo", "Controlla che sull'iPhone ci sia spazio libero.")
            return false
        }
    }

    @discardableResult
    func add(_ quick: QuickEntry) -> Bool {
        var entry = AgendaEntry(title: quick.title, start: quick.start, end: quick.end)
        entry.plan = AgendaPlan(allDay: quick.allDay, reminders: quick.reminder.map { [$0] } ?? [], recurrence: quick.recurrence)
        guard attempt({ try put(entry) }) else { return false }
        Haptics.success()
        if quick.reminder != nil { askForReminders() }
        return true
    }

    func setDone(_ event: AgendaEvent, _ done: Bool) {
        guard var entry = entry(event.entry) else { return }
        if entry.plan.recurrence == nil { entry.done = done } else {
            entry.plan.done.removeAll { calendar.isDate($0, inSameDayAs: event.start) }
            if done { entry.plan.done.append(calendar.startOfDay(for: event.start)) }
        }
        attempt { try put(entry) }
    }

    /// Dragged to another hour. A repeated one moves only on this day; "Annulla" puts it back.
    func move(_ event: AgendaEvent, to start: Date) {
        guard let entry = entry(event.entry), start != event.start else { return }
        let old = entries
        var moved = entry
        moved.start = start
        moved.end = start.addingTimeInterval(event.end.timeIntervalSince(event.start))
        guard attempt({ try change(event, to: moved, scope: .onlyThis) }) else { return }
        banners.show(Banners.Banner(title: "\(event.title), \(AgendaWords.at(start))", detail: event.repeats ? "Solo questa volta" : nil, key: "Annulla") { [weak self] in
            self?.putBack(old)
        })
    }

    /// `new` has the times of the day of `event`. The scope counts only for a repeated appointment.
    func change(_ event: AgendaEvent, to new: AgendaEntry, scope: Scope) throws {
        guard let old = entry(event.entry) else { return try put(new) }
        guard old.plan.recurrence != nil else { return try put(new) }
        for entry in Self.split(old, at: event.start, new: new, scope: scope, calendar: calendar) { try put(entry) }
    }

    func remove(_ event: AgendaEvent, scope: Scope) {
        guard var entry = entry(event.entry) else { return }
        let old = entries
        let isDone = attempt {
            if entry.plan.recurrence == nil || scope == .all || (scope == .following && event.start <= entry.start) { return try delete(entry.id) }
            if scope == .onlyThis { entry.plan.removed.append(calendar.startOfDay(for: event.start)) } else {
                entry.plan.recurrence?.until = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: event.start))
            }
            try put(entry)
        }
        guard isDone else { return }
        banners.show(Banners.Banner(title: "Eliminato", detail: event.title, glyph: .trash, key: "Annulla") { [weak self] in self?.putBack(old) })
    }

    /// The old appointment and the new one, after changing one day of a series.
    nonisolated static func split(_ old: AgendaEntry, at day: Date, new: AgendaEntry, scope: Scope, calendar: Calendar) -> [AgendaEntry] {
        var old = old, new = new
        let morning = calendar.startOfDay(for: day)
        switch scope {
        case .onlyThis:
            old.plan.removed.append(morning)
            new.id = UUID()
            new.done = old.plan.done.contains { calendar.isDate($0, inSameDayAs: day) }
            new.plan.recurrence = nil
            new.plan.removed = []
            new.plan.done = []
            return [old, new]
        case .following where day > old.start:
            old.plan.recurrence?.until = calendar.date(byAdding: .day, value: -1, to: morning)
            new.id = UUID()
            new.plan.removed = old.plan.removed.filter { $0 >= morning }
            new.plan.done = old.plan.done.filter { $0 >= morning }
            return [old, new]
        case .following, .all:
            // The series keeps its first day: only the hour, the length and the rest change.
            let clock = calendar.dateComponents([.hour, .minute], from: new.start)
            let length = new.end.timeIntervalSince(new.start)
            let first = calendar.isDate(new.start, inSameDayAs: day) ? old.start : new.start
            new.start = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: first) ?? new.start
            new.end = new.start.addingTimeInterval(length)
            new.plan.removed = old.plan.removed
            new.plan.done = old.plan.done
            return [new]
        }
    }

    /// Something Claude did, with the way back.
    func tell(_ title: String, _ detail: String, undo: @escaping (AgendaStore) throws -> Void) {
        banners.show(Banners.Banner(title: title, detail: detail, glyph: .agenda, key: "Annulla") { [weak self] in
            if let self { attempt { try undo(self) } }
        })
    }

    // MARK: Reminders

    /// Asked when the first reminder is chosen.
    func askForReminders() {
        Task {
            if await notifications.isAllowed() == nil { _ = await notifications.askPermission() }
            if await notifications.isAllowed() == false {
                banners.show(Banners.Banner(title: "Non posso avvisarti", detail: "Le notifiche di YNA Lab sono spente.", glyph: .bell, key: "Impostazioni", isProblem: true) {
                    PhoneSettings.openNotifications()
                })
            }
            planReminders()
        }
    }

    /// Brings the notifications of iOS in line with the appointments.
    private func planReminders() {
        planning?.cancel()
        planning = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let wanted = AgendaReminders.plan(entries, now: Date(), calendar: calendar)
            let ids = Set(wanted.map(\.id))
            let old = await notifications.pending(.agenda).filter { !$0.hasPrefix("later") && !ids.contains($0) }
            guard !Task.isCancelled else { return }
            if !old.isEmpty { notifications.cancel(.agenda, ids: old) }
            guard !wanted.isEmpty, await notifications.isAllowed() ?? false else { return planned = [:] }
            for notice in wanted where planned[notice.id] != notice {
                guard !Task.isCancelled else { return }
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: notice.date)
                try? await notifications.post(.agenda, id: notice.id, content(notice), trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
            }
            planned = Dictionary(wanted.map { ($0.id, $0) }) { first, _ in first }
        }
    }

    private func content(_ notice: AgendaReminders.Notice) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.text
        content.sound = .default
        content.categoryIdentifier = "agenda"
        content.userInfo = ["entry": notice.entry.uuidString, "start": String(notice.start.timeIntervalSince1970), "title": notice.title, "text": notice.text]
        return content
    }

    private func answered(_ answer: PhoneNotifications.Answer) async {
        guard let entry = answer.info["entry"].flatMap(UUID.init(uuidString:)), let start = answer.info["start"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:)) else { return }
        switch answer.action {
        case "done":
            if let event = events(on: start).first(where: { $0.entry == entry && $0.start == start }) { setDone(event, true) }
        case "later":
            let notice = AgendaReminders.Notice(id: "later", date: start, title: answer.info["title"] ?? "", text: answer.info["text"] ?? "", start: start, entry: entry)
            try? await notifications.post(.agenda, id: "later \(entry.uuidString)", content(notice), trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
        default:
            router.open(.tab(.agenda))
            dayToOpen = start
        }
    }
}
