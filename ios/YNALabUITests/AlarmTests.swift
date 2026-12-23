import XCTest

@MainActor
final class AlarmTests: AppTestCase {
    override func setUp() { continueAfterFailure = false }

    func testNewAlarmAndDelete() {
        let app = launchDemo(open: "alarms")
        app.buttons["Nuova sveglia"].tap()
        let name = app.textFields["alarm-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        app.buttons["mercoledì"].tap()
        name.tap()
        name.typeText("Corsa\n")
        picture("alarms-new")
        app.buttons["save-alarm"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Corsa, mercoledì'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        picture("alarms-added")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        app.buttons["Annulla"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testSwitch() {
        let app = launchDemo(open: "alarms")
        let gym = app.switches["Sveglia delle 18:00"]
        XCTAssertTrue(gym.waitForExistence(timeout: 10))
        XCTAssertEqual(gym.value as? String, "0")
        gym.tap()
        expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: gym)
        waitForExpectations(timeout: 5)
        picture("alarms-switched")
    }

    func testSlideToAnswer() {
        let app = launchDemo(open: "alarms/ringing")
        let slide = app.buttons["slide-to-answer"]
        XCTAssertTrue(slide.waitForExistence(timeout: 10))
        // Not far enough: it goes back.
        let key = slide.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        key.press(forDuration: 0.1, thenDragTo: slide.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(slide.exists)
        key.press(forDuration: 0.1, thenDragTo: slide.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)))
        XCTAssertTrue(slide.waitForNonExistence(timeout: 5))
    }

    func testStop() {
        let app = launchDemo(open: "alarms/ringing")
        XCTAssertTrue(app.buttons["Ferma"].waitForExistence(timeout: 10))
        app.buttons["Ferma"].tap()
        XCTAssertTrue(app.buttons["Ferma"].waitForNonExistence(timeout: 5))
    }
}
