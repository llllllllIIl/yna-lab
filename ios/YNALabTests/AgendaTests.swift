import XCTest
@testable import YNALab

final class AgendaTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    private func at(_ day: Int, _ h: Int, _ m: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    func testItemsOfTheDaySorted() {
        let all = [AgendaEntry(title: "B", start: at(19, 15, 0), end: at(19, 16, 0)),
                   AgendaEntry(title: "Domani", start: at(20, 9, 0), end: at(20, 10, 0)),
                   AgendaEntry(title: "A", start: at(19, 8, 30), end: at(19, 9, 0))]
        XCTAssertEqual(AgendaQueries.items(on: at(19, 12, 0), from: all, calendar: cal).map(\.title), ["A", "B"])
    }

    func testBriefingText() {
        let all = [AgendaEntry(title: "Briefing", start: at(19, 8, 30), end: at(19, 9, 0)),
                   AgendaEntry(title: "Palestra", start: at(19, 18, 0), end: at(19, 19, 30), priority: true),
                   AgendaEntry(title: "Fatto", start: at(19, 7, 0), end: at(19, 7, 30), done: true)]
        XCTAssertEqual(AgendaQueries.briefingText(for: at(19, 7, 0), from: all, calendar: cal),
                       "Buongiorno! Oggi hai 2 impegni. Alle 8 e 30, Briefing. Alle 18, Palestra, importante.")
        XCTAssertEqual(AgendaQueries.briefingText(for: at(21, 7, 0), from: all, calendar: cal),
                       "Buongiorno! Oggi non hai impegni in agenda.")
    }
}
