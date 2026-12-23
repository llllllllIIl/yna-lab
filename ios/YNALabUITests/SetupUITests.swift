import XCTest

@MainActor
final class SetupUITests: AppTestCase {
    override func setUp() { continueAfterFailure = false }

    /// A phone that never met a PC.
    private func newPhone(step: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-pc", "none", "-AppleLanguages", "(it)", "-AppleLocale", "it_IT"] + (step.map { ["-step", $0] } ?? [])
        app.launch()
        return app
    }

    func testFrameTheCode() {
        let app = newPhone(step: "scan")
        let join = app.buttons["Collega PC-Casa"]
        XCTAssertTrue(join.waitForExistence(timeout: 15))
        picture("setup-found-by-hand")
        join.tap()
        XCTAssertTrue(app.staticTexts["PC-Casa è collegato"].waitForExistence(timeout: 10))
        app.buttons["Vai all'app"].tap()
        XCTAssertTrue(app.buttons["Claude"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["PC"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["PC-Casa"].firstMatch.waitForExistence(timeout: 10))
    }

    func testTypeAddressAndCode() {
        let app = newPhone()
        let address = app.textFields["address"], code = app.textFields["code"]
        XCTAssertTrue(address.waitForExistence(timeout: 15))
        address.tap()
        address.typeText("127.0.0.1")
        code.tap()
        code.typeText("654321")
        XCTAssertTrue(app.staticTexts["Codice sbagliato, ricontrolla le 6 cifre sotto il QR."].waitForExistence(timeout: 10))
        picture("setup-wrong-by-hand")
        code.tap()
        code.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "123456")
        XCTAssertTrue(app.staticTexts["PC-Casa è collegato"].waitForExistence(timeout: 10))
    }

    func testLaterMeansLater() {
        let app = newPhone()
        XCTAssertTrue(app.buttons["Più tardi"].waitForExistence(timeout: 15))
        app.buttons["Più tardi"].tap()
        app.buttons["Agenda"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Agenda"].firstMatch.isSelected)
        app.buttons["PC"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Collega il PC"].firstMatch.waitForExistence(timeout: 5))
    }

    func testEveryPageOfTheSettings() {
        let app = launchDemo(open: "settings/home")
        for (page, title) in [("connection", "PC"), ("voice", "Voce"), ("face", "Volto"), ("notices", "Notifiche"), ("alarms", "Sveglie"), ("permissions", "Permessi"), ("about", "Informazioni")] {
            let row = app.buttons["settings-\(page)"]
            XCTAssertTrue(row.waitForExistence(timeout: 15), page)
            row.tap()
            let back = app.buttons["Indietro"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 5), title)
            expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)
            waitForExpectations(timeout: 5)
            back.tap()
        }
    }

    func testLeaveThePC() {
        let app = launchDemo(open: "settings/connection")
        let leave = app.buttons["Scollega questo telefono"]
        XCTAssertTrue(leave.waitForExistence(timeout: 15))
        while !leave.isHittable { app.swipeUp() }
        leave.tap()
        app.alerts.buttons["Scollega"].tap()
        XCTAssertTrue(app.textFields["address"].waitForExistence(timeout: 10))
    }
}
