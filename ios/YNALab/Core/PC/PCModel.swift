import Foundation
import Observation
import UIKit

/// What the user can do to the PC, and how it is doing.
@MainActor
@Observable
final class PCModel {
    /// The monitors, the main one first; empty until the PC answered once.
    private(set) var screens: [ScreenInfo] = []
    /// When the PC will switch itself off.
    private(set) var shutdownAt: Date?
    private(set) var lastMinute = LastMinute()
    /// The PC is being told to do this.
    private(set) var pending: PCAction?

    /// The pictures of the monitors for the previews.
    let pictures: ScreenPictures

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let events: EventStream
    @ObservationIgnored private let banners: Banners
    @ObservationIgnored private var followers = 0
    /// The live values can still be the ones from before an order of ours.
    @ObservationIgnored private var orderedAt = Date.distantPast
    @ObservationIgnored private var warning: Task<Void, Never>?
    @ObservationIgnored private var warnedFor: Date?

    init(connection: Connection, events: EventStream, banners: Banners) {
        self.connection = connection
        self.events = events
        self.banners = banners
        pictures = ScreenPictures(connection: connection)
        connection.onChange { [weak self] state in
            self?.pictures.connectionChanged()
            if state == .online { self?.refresh() }
        }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                self?.refresh()
            }
        }
    }

    /// The monitors and a shutdown decided elsewhere.
    func refresh() {
        guard connection.isOnline else { return }
        Task {
            if let list = try? await connection.client.screens() {
                screens = list.sorted { $0.primary != $1.primary ? $0.primary : $0.index < $1.index }
            }
        }
        Task { if let status = try? await connection.client.status() { take(status) } }
    }

    /// While the page of the PC is in front: fresh values every two seconds, and the last minute of them.
    func follow() async {
        events.watch(.status)
        followers += 1
        defer {
            events.unwatch(.status)
            followers -= 1
        }
        while !Task.isCancelled {
            if events.isLive, let status = events.status {
                lastMinute.add(status, at: Date())
                if Date().timeIntervalSince(orderedAt) > 5 { take(status) }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    // MARK: Orders

    func lock() async {
        if await run(.lock) { banners.show("PC bloccato", glyph: .lock) }
    }

    func suspend() async -> Bool {
        guard await run(.sleep) else { return false }
        banners.show("Il PC si addormenta", "Per riaccenderlo tocca un tasto del PC", glyph: .moon)
        return true
    }

    func shutdown(minutes: Int) async -> Bool {
        guard await run(.shutdown(minutes: minutes)) else { return false }
        if minutes == 0 {
            banners.show("Il PC si spegne", glyph: .power)
        } else {
            plan(Now.date.addingTimeInterval(TimeInterval(minutes * 60)))
        }
        return true
    }

    func cancelShutdown() async {
        guard await run(.cancelShutdown) else { return }
        plan(nil)
        banners.show("Spegnimento annullato", "Il PC resta acceso", glyph: .check)
    }

    private func run(_ action: PCAction) async -> Bool {
        guard pending == nil else { return false }
        pending = action
        defer { pending = nil }
        do {
            try await connection.client.action(action)
            orderedAt = Date()
            Haptics.success()
            return true
        } catch {
            connection.report(error)
            banners.problem(error)
            return false
        }
    }

    // MARK: Shutdown

    private func take(_ status: PCStatus) {
        let date = status.shutdownDate.flatMap { $0 > Now.date ? $0 : nil }
        // The PC writes the same moment a few milliseconds apart.
        if let date, let shutdownAt, abs(date.timeIntervalSince(shutdownAt)) < 5 { return }
        plan(date)
    }

    /// Two minutes before, wherever the user is in the app, there is still time to say no.
    private func plan(_ date: Date?) {
        guard shutdownAt != date else { return }
        shutdownAt = date
        warning?.cancel()
        guard let date else { return }
        warning = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSince(Now.date) - 120)))
            guard !Task.isCancelled else { return }
            self?.warn(date)
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSince(Now.date))))
            guard !Task.isCancelled else { return }
            self?.shutdownAt = nil
        }
    }

    private func warn(_ date: Date) {
        guard warnedFor != date, date > Now.date else { return }
        warnedFor = date
        // The page of the PC says it by itself.
        guard followers == 0 else { return }
        Haptics.warning()
        banners.show(Banners.Banner(title: "Il PC si spegne alle \(Self.clock(date))", detail: Self.wait(until: date, from: Now.date), glyph: .power,
                                    key: "Annulla", isLive: true) { [weak self] in
            Task { await self?.cancelShutdown() }
        })
    }

    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "tra 14 minuti"
    static func wait(until date: Date, from now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded())
        switch minutes {
        case ..<1: return "tra meno di un minuto"
        case 1: return "tra un minuto"
        case ..<60: return "tra \(minutes) minuti"
        default:
            let hours = minutes / 60, rest = minutes % 60
            let text = hours == 1 ? "tra un'ora" : "tra \(hours) ore"
            return rest == 0 ? text : text + (rest == 1 ? " e un minuto" : " e \(rest) minuti")
        }
    }
}
