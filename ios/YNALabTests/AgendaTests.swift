import SwiftData
import XCTest
@testable import YNALab

/// December 2026 in Rome; the 22nd is a Tuesday.
enum Rome {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    static func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func day(_ day: Int, month: Int = 12, year: Int = 2026) -> DateInterval { AgendaQueries.day(at(day, month: month, year: year), calendar: calendar) }
}

final class AgendaQueriesTests: XCTestCase {
    private func entry(_ title: String, _ start: Date, _ end: Date, _ plan: AgendaPlan = AgendaPlan()) -> AgendaEntry {
        AgendaEntry(title: title, start: start, end: end, plan: plan)
    }

    private func titles(_ entries: [AgendaEntry], _ range: DateInterval) -> [String] { AgendaQueries.events(entries, in: range, calendar: Rome.calendar).map(\.title) }

    func testTheDayHasWhatTouchesItInOrder() {
        let all = [entry("late", Rome.at(22, 15), Rome.at(22, 16)), entry("early", Rome.at(22, 9), Rome.at(22, 10)), entry("other", Rome.at(23, 9), Rome.at(23, 10)),
                   entry("across midnight", Rome.at(21, 23), Rome.at(22, 1)), entry("ends at midnight", Rome.at(21, 22), Rome.at(22)), entry("no length", Rome.at(22, 12), Rome.at(22, 12)),
                   entry("whole", Rome.at(22), Rome.at(23), AgendaPlan(allDay: true))]
        XCTAssertEqual(titles(all, Rome.day(22)), ["across midnight", "whole", "early", "no length", "late"])
    }

    func testWeeklyOnTwoDaysUntilADay() {
        let gym = entry("gym", Rome.at(1, 19), Rome.at(1, 20), AgendaPlan(recurrence: Recurrence(.week, weekdays: [3, 5], until: Rome.at(17))))
        let days = AgendaQueries.events([gym], in: DateInterval(start: Rome.at(1), end: Rome.at(31)), calendar: Rome.calendar).map { Rome.calendar.component(.day, from: $0.start) }
        XCTAssertEqual(days, [1, 3, 8, 10, 15, 17])
    }

    func testEveryTwoWeeksFarFromTheStart() {
        let start = Rome.at(6, 9, month: 1)
        let dates = Recurrence(.week, every: 2, weekdays: [3]).starts(from: start, in: DateInterval(start: Rome.at(1), end: Rome.at(31)), calendar: Rome.calendar)
        XCTAssertEqual(dates, [Rome.at(8, 9), Rome.at(22, 9)])
    }

    func testThe31stDoesNotSlide() {
        let dates = Recurrence(.month).starts(from: Rome.at(31, 9, month: 1), in: DateInterval(start: Rome.at(1, month: 2), end: Rome.at(1, month: 6)), calendar: Rome.calendar)
        XCTAssertEqual(dates.map { Rome.calendar.component(.day, from: $0) }, [28, 31, 30, 31])
    }

    func testTheHourStaysWhenTheClocksChange() {
        // On 29 March 2026 the clocks go forward.
        let dates = Recurrence(.day).starts(from: Rome.at(27, 7, 30, month: 3), in: DateInterval(start: Rome.at(27, month: 3), end: Rome.at(31, month: 3)), calendar: Rome.calendar)
        XCTAssertEqual(dates.map { AgendaWords.time($0, calendar: Rome.calendar) }, ["07:30", "07:30", "07:30", "07:30"])
    }

    func testRemovedAndDoneDays() {
        var plan = AgendaPlan(recurrence: Recurrence(.day))
        plan.removed = [Rome.at(23)]
        plan.done = [Rome.at(22)]
        let events = AgendaQueries.events([entry("pill", Rome.at(21, 22), Rome.at(21, 22, 5), plan)], in: DateInterval(start: Rome.at(21), end: Rome.at(25)), calendar: Rome.calendar)
        XCTAssertEqual(events.map { Rome.calendar.component(.day, from: $0.start) }, [21, 22, 24])
        XCTAssertEqual(events.map(\.done), [false, true, false])
    }

    func testPlansSurviveTheStore() {
        var plan = AgendaPlan(allDay: true, reminders: [10, 60], recurrence: Recurrence(.month, every: 3, until: Rome.at(31)))
        plan.removed = [Rome.at(3)]
        XCTAssertEqual(AgendaPlan(plan.data), plan)
        XCTAssertNil(AgendaPlan().data)
        XCTAssertEqual(AgendaPlan(Data("?".utf8)), AgendaPlan())
    }

    func testTwoColumnsAndTheRestUnderneath() {
        let entries = [entry("a", Rome.at(22, 9), Rome.at(22, 11)), entry("b", Rome.at(22, 9, 30), Rome.at(22, 10)), entry("c", Rome.at(22, 9, 40), Rome.at(22, 10)),
                       entry("d", Rome.at(22, 10), Rome.at(22, 11)), entry("alone", Rome.at(22, 12), Rome.at(22, 13))]
        let places = AgendaQueries.places(AgendaQueries.events(entries, in: Rome.day(22), calendar: Rome.calendar), minimum: 1500)
        XCTAssertEqual(places.map(\.event.title), ["a", "b", "d", "alone"])
        XCTAssertEqual(places.map(\.column), [0, 1, 1, 0])
        XCTAssertEqual(places.map(\.columns), [2, 2, 2, 1])
        XCTAssertEqual(places[1].hidden.map(\.title), ["c"])
    }

    func testFreeTimeBetweenAppointments() {
        let entries = [entry("a", Rome.at(22, 9), Rome.at(22, 12)), entry("inside", Rome.at(22, 10), Rome.at(22, 10, 30)), entry("b", Rome.at(22, 13), Rome.at(22, 14)), entry("c", Rome.at(22, 16), Rome.at(22, 17))]
        let gaps = AgendaQueries.gaps(AgendaQueries.events(entries, in: Rome.day(22), calendar: Rome.calendar))
        XCTAssertEqual(gaps, [DateInterval(start: Rome.at(22, 14), end: Rome.at(22, 16))])
    }

    func testFreeTimeThatIsPassing() {
        let events = AgendaQueries.events([entry("a", Rome.at(22, 9), Rome.at(22, 10)), entry("b", Rome.at(22, 12), Rome.at(22, 13))], in: Rome.day(22), calendar: Rome.calendar)
        func gaps(_ now: Date) -> [DateInterval] { AgendaQueries.gaps(events, from: now) }
        XCTAssertEqual(gaps(Rome.at(22, 8)), [DateInterval(start: Rome.at(22, 10), end: Rome.at(22, 12))])
        XCTAssertEqual(gaps(Rome.at(22, 10, 41)), [DateInterval(start: Rome.at(22, 10, 41), end: Rome.at(22, 12))])
        XCTAssertEqual(gaps(Rome.at(22, 11, 40)), [])
        XCTAssertEqual(AgendaQueries.quarter(after: Rome.at(22, 10, 41), calendar: Rome.calendar), Rome.at(22, 10, 45))
        XCTAssertEqual(AgendaQueries.quarter(after: Rome.at(22, 10, 45), calendar: Rome.calendar), Rome.at(22, 10, 45))
    }

    func testHowTheDayIsGoing() {
        let events = AgendaQueries.events([entry("a", Rome.at(22, 9), Rome.at(22, 10)), entry("b", Rome.at(22, 15), Rome.at(22, 16))], in: Rome.day(22), calendar: Rome.calendar)
        XCTAssertEqual(AgendaQueries.moment(events, now: Rome.at(22, 8)), .next(events[0]))
        XCTAssertEqual(AgendaQueries.moment(events, now: Rome.at(22, 9, 30)), .current(events[0]))
        XCTAssertEqual(AgendaQueries.moment(events, now: Rome.at(22, 10)), .next(events[1]))
        XCTAssertEqual(AgendaQueries.moment(events, now: Rome.at(22, 17)), .finished)
        XCTAssertEqual(AgendaQueries.moment([], now: Rome.at(22, 17)), .nothing)
    }

    func testDraggingStopsOnTheQuarters() {
        XCTAssertEqual(AgendaQueries.snapped(Rome.at(22, 9, 10), by: 600, calendar: Rome.calendar), Rome.at(22, 9, 15))
        XCTAssertEqual(AgendaQueries.snapped(Rome.at(22, 9), by: -86400, calendar: Rome.calendar), Rome.at(22))
        XCTAssertEqual(AgendaQueries.snapped(Rome.at(22, 9), by: 86400, calendar: Rome.calendar), Rome.at(22, 23, 45))
    }

    func testTheMonthStartsOnMonday() {
        let weeks = MonthGrid.weeks(of: Rome.at(1), calendar: Rome.calendar)
        XCTAssertEqual(weeks.count, 5)
        XCTAssertNil(weeks[0][0])
        XCTAssertEqual(weeks[0][1], Rome.at(1))
        XCTAssertEqual(weeks[4].compactMap(\.self).last, Rome.at(31))
    }

    func testReminders() {
        var daily = entry("pill", Rome.at(20, 22), Rome.at(20, 22, 5), AgendaPlan(reminders: [0, 10], recurrence: Recurrence(.day)))
        daily.plan.done = [Rome.at(22)]
        let birthday = entry("birthday", Rome.at(24), Rome.at(25), AgendaPlan(allDay: true, reminders: [1440]))
        let notices = AgendaReminders.plan([daily, birthday], now: Rome.at(22, 12), calendar: Rome.calendar, days: 3, limit: 4)
        XCTAssertEqual(notices.map(\.date), [Rome.at(23, 9), Rome.at(23, 21, 50), Rome.at(23, 22), Rome.at(24, 21, 50)])
        XCTAssertEqual(notices[0].text, "Domani, tutto il giorno")
        XCTAssertEqual(Set(notices.map(\.id)).count, 4)
    }

    func testWords() {
        let now = Rome.at(22, 10, 20), calendar = Rome.calendar
        XCTAssertEqual(AgendaWords.day(Rome.at(21), now: now, calendar: calendar), "Lunedì 21 dicembre")
        XCTAssertEqual(AgendaWords.near(Rome.at(24), now: now, calendar: calendar), "giovedì")
        XCTAssertEqual(AgendaWords.when(Rome.at(23, 15), allDay: false, now: now, calendar: calendar), "domani alle 15:00")
        XCTAssertEqual(AgendaWords.at(Rome.at(22, 1), calendar: calendar), "all'01:00")
        XCTAssertEqual(AgendaWords.until(Rome.at(22, 11, 50), now: now), "tra un'ora e mezza")
        XCTAssertEqual(AgendaWords.until(Rome.at(22, 12, 25), now: now), "tra 2 ore e 5 minuti")
        XCTAssertEqual(AgendaWords.until(now.addingTimeInterval(47 * 3600), now: now), "tra 47 ore")
        XCTAssertEqual(AgendaWords.until(now.addingTimeInterval(48 * 3600 + 600), now: now), "tra 2 giorni")
        XCTAssertEqual(AgendaWords.until(now.addingTimeInterval(49 * 3600), now: now), "tra 2 giorni e un'ora")
        XCTAssertEqual(AgendaWords.until(now.addingTimeInterval(165 * 3600 + 49 * 60), now: now), "tra 6 giorni e 21 ore")
        XCTAssertEqual(AgendaWords.recurrence(Recurrence(.week, weekdays: [5, 3]), calendar: calendar), "Ogni martedì e giovedì")
        XCTAssertEqual(AgendaWords.recurrence(Recurrence(.week, every: 2, weekdays: [3]), calendar: calendar), "Ogni 2 settimane, martedì")
        XCTAssertEqual(AgendaWords.recurrence(Recurrence(.week, weekdays: [2, 3, 4, 5, 6]), calendar: calendar), "Nei giorni feriali")
    }
}

final class AgendaQuickEntryTests: XCTestCase {
    private let now = Rome.at(22, 10, 20)

    private func read(_ text: String, day: Date? = nil) -> QuickEntry? { QuickEntry(text, now: now, day: day, calendar: Rome.calendar) }

    private func check(_ text: String, _ title: String, _ start: Date, allDay: Bool = false, line: UInt = #line) {
        let entry = read(text)
        XCTAssertEqual(entry?.title, title, text, line: line)
        XCTAssertEqual(entry?.start, start, text, line: line)
        XCTAssertEqual(entry?.allDay, allDay, text, line: line)
    }

    func testThePhrases() {
        check("domani alle 15 dentista", "Dentista", Rome.at(23, 15))
        check("Dentista domani alle 3", "Dentista", Rome.at(23, 15))
        check("ogni lunedì alle 18 palestra", "Palestra", Rome.at(28, 18))
        check("tra due ore chiamare Marco", "Chiamare Marco", Rome.at(22, 12, 20))
        check("tra mezz'ora forno", "Forno", Rome.at(22, 10, 50))
        check("venerdì cena con Anna alle 20 e 30", "Cena con Anna", Rome.at(25, 20, 30))
        check("martedì riunione dalle 9 alle 11", "Riunione", Rome.at(29, 9))
        check("riunione dalle 11 all'una", "Riunione", Rome.at(22, 11))
        check("il 5 gennaio compleanno di papà", "Compleanno di papà", Rome.at(5, month: 1, year: 2027), allDay: true)
        check("5/1 bollo auto", "Bollo auto", Rome.at(5, month: 1, year: 2027), allDay: true)
        check("stasera pizza", "Pizza", Rome.at(22, 20))
        check("stasera alle 9 film", "Film", Rome.at(22, 21))
        check("alle 8 colazione", "Colazione", Rome.at(23, 8))
        check("domani mattina spesa", "Spesa", Rome.at(23, 9))
        check("domani alle 7 di mattina corsa", "Corsa", Rome.at(23, 7))
        check("dopodomani a mezzogiorno pranzo", "Pranzo", Rome.at(24, 12))
        check("ricordami di pagare l'affitto il 1 gennaio alle 9", "Pagare l'affitto", Rome.at(1, 9, month: 1, year: 2027))
        check("ogni giorno alle 22 pillola", "Pillola", Rome.at(22, 22))
        check("ogni martedì e giovedì alle 19 calcetto", "Calcetto", Rome.at(22, 19))
        check("visita 14:45 ricordamelo un'ora prima", "Visita", Rome.at(22, 14, 45))
        check("comprare 3 mele", "Comprare 3 mele", Rome.at(22), allDay: true)
        check("treno alle 6:10 domani", "Treno", Rome.at(23, 6, 10))
        check("tra 3 giorni consegna", "Consegna", Rome.at(25), allDay: true)
        check("il 31 febbraio prova", "Il 31 febbraio prova", Rome.at(22), allDay: true)
        check("compleanno Sofia 24 dicembre", "Compleanno Sofia", Rome.at(24), allDay: true)
        check("la sera leggere", "Leggere", Rome.at(22, 20))
        check("guardare Sei donne", "Guardare Sei donne", Rome.at(22), allDay: true)
        check("DENTISTA GIOVEDÌ ALLE 15", "DENTISTA", Rome.at(24, 15))
    }

    func testAnHourThatDoesNotExistIsNotAnHour() {
        XCTAssertEqual(read("domani alle 25 errore")?.allDay, true)
    }

    func testEndsRepeatsAndReminders() {
        XCTAssertEqual(read("riunione dalle 11 all'una")?.end, Rome.at(22, 13))
        XCTAssertEqual(read("turno dalle 22 alle 6")?.end, Rome.at(23, 6))
        XCTAssertEqual(read("ogni martedì e giovedì alle 19 calcetto")?.recurrence, Recurrence(.week, weekdays: [3, 5]))
        XCTAssertEqual(read("ogni giorno alle 9 pillola")?.start, Rome.at(23, 9))
        XCTAssertEqual(read("visita 14:45 ricordamelo un'ora prima")?.reminder, 60)
    }

    func testWithoutADayItGoesOnThePage() {
        XCTAssertEqual(read("alle 8 colazione", day: Rome.at(27))?.start, Rome.at(27, 8))
        XCTAssertEqual(read("domani alle 8 colazione", day: Rome.at(27))?.start, Rome.at(23, 8))
        XCTAssertEqual(read("tra due ore forno", day: Rome.at(27))?.start, Rome.at(22, 12, 20))
    }

    func testOnlyATimeIsNotAnAppointment() {
        XCTAssertNil(read("domani alle 15"))
        XCTAssertNil(read("  "))
    }

    func testThePreview() {
        XCTAssertEqual(read("dentista giovedì alle 15 e 30")?.preview(now: now, calendar: Rome.calendar), "Dentista, giovedì alle 15:30")
        XCTAssertEqual(read("ogni lunedì dalle 18 alle 20 palestra")?.preview(now: now, calendar: Rome.calendar), "Palestra, lunedì alle 18:00–20:00, ogni lunedì")
    }
}

/// Today is the real today: the store works with the clock of the phone.
@MainActor
final class AgendaStoreTests: XCTestCase {
    private var calendar: Calendar { .current }
    private var container: ModelContainer!
    private var banners: Banners!

    private func today(_ hour: Int, _ minute: Int = 0, plus days: Int = 0) -> Date {
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: Date()))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func store(_ items: [AgendaItem] = []) throws -> AgendaStore {
        container = try ModelContainer(for: Schema([AgendaItem.self, AlarmEntry.self]), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        items.forEach(container.mainContext.insert)
        try container.mainContext.save()
        banners = Banners()
        let store = AgendaStore(store: container, router: Router(), banners: banners, notifications: PhoneNotifications())
        store.start()
        return store
    }

    private func saved() throws -> [AgendaItem] { try container.mainContext.fetch(FetchDescriptor<AgendaItem>(sortBy: [SortDescriptor(\.start)])) }

    func testAnOldItemGetsItsName() throws {
        let old = AgendaItem(title: "old", start: today(9), end: today(10))
        old.uid = nil
        let store = try store([old])
        XCTAssertEqual(store.entries.first?.id, try saved().first?.uid)
        XCTAssertEqual(store.events(on: today(12)).map(\.title), ["old"])
    }

    func testMovingAndUndoing() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10, 30))])
        store.move(store.events(on: today(9))[0], to: today(14))
        XCTAssertEqual(try saved().map(\.start), [today(14)])
        XCTAssertEqual(try saved().map(\.end), [today(15, 30)])
        banners.current?.action()
        XCTAssertEqual(try saved().map(\.start), [today(9)])
    }

    func testMovingOneDayOfASeries() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10), plan: AgendaPlan(recurrence: Recurrence(.day)))])
        store.move(store.events(on: today(9, plus: 2))[0], to: today(14, plus: 2))
        XCTAssertEqual(store.events(on: today(9, plus: 1)).map(\.start), [today(9, plus: 1)])
        XCTAssertEqual(store.events(on: today(9, plus: 2)).map(\.start), [today(14, plus: 2)])
        banners.current?.action()
        XCTAssertEqual(store.events(on: today(9, plus: 2)).map(\.start), [today(9, plus: 2)])
        XCTAssertEqual(try saved().count, 1)
    }

    func testChangingFromOneDayOn() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10), plan: AgendaPlan(recurrence: Recurrence(.day)))])
        let event = store.events(on: today(9, plus: 3))[0]
        var new = ClaudeAgenda.day(store.entries[0], event)
        new.title = "b"
        try store.change(event, to: new, scope: .following)
        XCTAssertEqual((0...5).map { store.events(on: today(9, plus: $0)).map(\.title) }, [["a"], ["a"], ["a"], ["b"], ["b"], ["b"]])
    }

    func testChangingTheWholeSeriesKeepsItsFirstDay() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10), plan: AgendaPlan(recurrence: Recurrence(.day)))])
        let event = store.events(on: today(9, plus: 3))[0]
        var new = ClaudeAgenda.day(store.entries[0], event)
        new.start = today(11, plus: 3)
        new.end = today(13, plus: 3)
        try store.change(event, to: new, scope: .all)
        XCTAssertEqual(store.entries.map(\.start), [today(11)])
        XCTAssertEqual(store.events(on: today(9, plus: 1)).map(\.end), [today(13, plus: 1)])
    }

    func testRemoving() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10), plan: AgendaPlan(recurrence: Recurrence(.day)))])
        store.remove(store.events(on: today(9, plus: 1))[0], scope: .onlyThis)
        XCTAssertEqual((0...3).map { store.events(on: today(9, plus: $0)).count }, [1, 0, 1, 1])
        store.remove(store.events(on: today(9, plus: 3))[0], scope: .following)
        XCTAssertEqual((0...4).map { store.events(on: today(9, plus: $0)).count }, [1, 0, 1, 0, 0])
        banners.current?.action()
        XCTAssertEqual((0...4).map { store.events(on: today(9, plus: $0)).count }, [1, 0, 1, 1, 1])
        store.remove(store.events(on: today(9))[0], scope: .all)
        XCTAssertEqual(try saved().count, 0)
        banners.current?.action()
        XCTAssertEqual(try saved().count, 1)
    }

    func testDoneOnOneDayOnly() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10), plan: AgendaPlan(recurrence: Recurrence(.day)))])
        store.setDone(store.events(on: today(9, plus: 1))[0], true)
        XCTAssertEqual((0...2).map { store.events(on: today(9, plus: $0))[0].done }, [false, true, false])
        store.setDone(store.events(on: today(9, plus: 1))[0], false)
        XCTAssertFalse(store.events(on: today(9, plus: 1))[0].done)
    }

    // MARK: Claude

    private func text(_ date: Date) -> JSONValue { .string(ClaudeAgenda.text(date, isDay: false, calendar)) }

    func testClaudeAddsChangesAndDeletes() throws {
        let store = try store()
        let id = try store.perform("agenda_add", ["title": "Dentista", "start": text(today(15, plus: 1))])["id"]
        XCTAssertEqual(store.entries.map(\.end), [today(16, plus: 1)])
        _ = try store.perform("agenda_update", ["id": id ?? .null, "start": text(today(17, plus: 1)), "priority": true])
        XCTAssertEqual(store.entries.map(\.start), [today(17, plus: 1)])
        XCTAssertEqual(store.entries.map(\.end), [today(18, plus: 1)])
        XCTAssertTrue(store.entries[0].priority)
        _ = try store.perform("agenda_update", ["id": id ?? .null, "done": true])
        XCTAssertTrue(store.entries[0].done)
        _ = try store.perform("agenda_delete", ["id": id ?? .null])
        XCTAssertTrue(store.entries.isEmpty)
        banners.current?.action()
        XCTAssertEqual(store.entries.map(\.title), ["Dentista"])
    }

    func testClaudeSeesTheDaysOfASeriesAndChangesOne() throws {
        let store = try store([AgendaItem(title: "a", start: today(9), end: today(10), plan: AgendaPlan(recurrence: Recurrence(.day)))])
        let days = store.forClaude(now: today(0))
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days[1]["start"], text(today(9, plus: 1)))
        _ = try store.perform("agenda_update", ["id": days[1]["id"] ?? .null, "title": "b"])
        XCTAssertEqual((0...2).map { store.events(on: today(9, plus: $0))[0].title }, ["a", "b", "a"])
        _ = try store.perform("agenda_delete", ["id": days[2]["id"] ?? .null])
        XCTAssertEqual(store.events(on: today(9, plus: 2)).count, 0)
        XCTAssertEqual(store.events(on: today(9, plus: 3)).count, 1)
    }

    func testClaudeReadsARangeWithWholeDays() throws {
        let store = try store([AgendaItem(title: "a", start: today(0, plus: 2), end: today(0, plus: 3), plan: AgendaPlan(allDay: true))])
        let day = ClaudeAgenda.text(today(0, plus: 2), isDay: true, calendar)
        let events = try store.perform("agenda_list", ["from": .string(day), "to": .string(day)])["events"]?.array
        XCTAssertEqual(events?.count, 1)
        XCTAssertEqual(events?.first?["start"], .string(day))
        XCTAssertEqual(events?.first?["notes"], "")
    }

    func testWrongRequestsAreRefused() throws {
        let store = try store()
        func error(_ op: String, _ args: JSONValue) -> PhoneActionError? {
            do { _ = try store.perform(op, args) } catch { return error as? PhoneActionError }
            return nil
        }
        XCTAssertEqual(error("agenda_add", ["title": " ", "start": "2026-12-23T15:00"]), .invalid)
        XCTAssertEqual(error("agenda_add", ["title": "a", "start": "2026-02-31T15:00"]), .invalid)
        XCTAssertEqual(error("agenda_add", ["title": "a", "start": "2026-12-23T15:00", "end": "2026-12-23T14:00"]), .invalid)
        XCTAssertEqual(error("agenda_add", ["title": "a", "start": "2026-12-23T15:00Z"]), .invalid)
        XCTAssertEqual(error("agenda_update", ["id": .string(UUID().uuidString), "title": "a"]), .notFound)
        XCTAssertEqual(error("agenda_delete", [:]), .invalid)
        XCTAssertEqual(error("agenda_what", [:]), .invalid)
        XCTAssertTrue(store.entries.isEmpty)
    }
}
