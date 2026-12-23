import XCTest

@MainActor
final class AgendaTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAddWithPlainWordsAndUndoADelete() {
        let app = launchDemo(open: "agenda")
        let field = app.textFields["quick-add"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Parrucchiere domani alle 12")
        XCTAssertTrue(app.staticTexts["Parrucchiere, domani alle 12:00"].waitForExistence(timeout: 3))
        picture("agenda-writing")
        app.buttons["quick-add-confirm"].tap()
        let event = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Parrucchiere, dalle 12:00'")).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        picture("agenda-added")
        event.tap()
        let delete = app.buttons["delete-event"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(event.waitForNonExistence(timeout: 5))
        app.buttons["Annulla"].firstMatch.tap()
        XCTAssertTrue(event.waitForExistence(timeout: 5))
    }

    func testDragToAnotherHour() {
        let app = launchDemo(open: "agenda")
        let event = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Pranzo'")).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 10))
        let start = event.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -68)), withVelocity: .slow, thenHoldForDuration: 0.3)
        picture("agenda-dragged")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Pranzo, dalle 12:'")).firstMatch.waitForExistence(timeout: 5)
            || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Pranzo, dalle 11:'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Annulla"].firstMatch.exists)
    }

    func testDaysAndMonth() {
        let app = launchDemo(open: "agenda")
        XCTAssertTrue(app.textFields["quick-add"].waitForExistence(timeout: 10))
        let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.6))
        page.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Chiamata con il cliente'")).firstMatch.waitForExistence(timeout: 5))
        picture("agenda-tomorrow")
        app.buttons["Oggi"].tap()
        XCTAssertTrue(app.buttons["Oggi"].waitForNonExistence(timeout: 5))
        app.buttons["Mese"].tap()
        XCTAssertTrue(app.buttons["Mese dopo"].waitForExistence(timeout: 5))
        app.buttons["Mese dopo"].tap()
        picture("agenda-next-month")
    }

    func testChangeOneDayOfARepeatedAppointment() {
        let app = launchDemo(open: "agenda", step: "repeated")
        let title = app.descendants(matching: .any)["event-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        app.buttons["save-event"].tap()
        XCTAssertTrue(app.buttons["Solo questo"].waitForExistence(timeout: 5))
        picture("agenda-which")
        app.buttons["Solo questo"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
    }
}
