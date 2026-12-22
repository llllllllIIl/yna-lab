import XCTest
@testable import YNALab

final class AlarmMathTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    // 2026-12-19 is a Saturday.
    private func at(_ day: Int, _ h: Int, _ m: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    func testOnceLaterTodayOrTomorrow() {
        XCTAssertEqual(AlarmMath.nextOccurrence(hour: 20, minute: 0, weekdays: [], after: at(19, 19, 0), calendar: cal), at(19, 20, 0))
        XCTAssertEqual(AlarmMath.nextOccurrence(hour: 7, minute: 30, weekdays: [], after: at(19, 19, 0), calendar: cal), at(20, 7, 30))
    }

    func testWeekdaysSkipToMonday() {
        XCTAssertEqual(AlarmMath.nextOccurrence(hour: 7, minute: 0, weekdays: [2, 3, 4, 5, 6], after: at(19, 6, 0), calendar: cal), at(21, 7, 0))
    }

    func testDescriptions() {
        XCTAssertEqual(AlarmMath.describe(weekdays: []), "Una volta")
        XCTAssertEqual(AlarmMath.describe(weekdays: [2, 3, 4, 5, 6]), "Giorni feriali")
        XCTAssertEqual(AlarmMath.describe(weekdays: [1, 7]), "Weekend")
        XCTAssertEqual(AlarmMath.describe(weekdays: [2, 4]), "Lun Mer")
    }
}
