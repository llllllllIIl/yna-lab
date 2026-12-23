import XCTest

/// Real fingers on the cards, with the invented library.
final class PhotosTests: AppTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ library: String, open: String = "photos/tidy", again: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-photos", library, "-open", open]
        if again { app.launchArguments += ["-photosAgain", "YES"] }
        app.launch()
    }

    @MainActor private var card: XCUIElement { app.descendants(matching: .any)["photo-card"].firstMatch }
    @MainActor private var place: String { card.value as? String ?? "" }

    @MainActor
    private func waitFor(_ value: String, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let arrived = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: card)
        XCTAssertEqual(XCTWaiter().wait(for: [arrived], timeout: 6), .completed, "\(message) wanted \(value), found \(place)", file: file, line: line)
    }

    @MainActor
    private func drag(_ dx: CGFloat, _ dy: CGFloat = 0, velocity: XCUIGestureVelocity = .default, hold: TimeInterval = 0) {
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: velocity, thenHoldForDuration: hold)
    }

    @MainActor
    func testSwipesDecideTheCardInFront() {
        launch("few")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        waitFor("1 di 12")
        picture("photos-first")
        drag(50, velocity: .slow, hold: 0.3)
        waitFor("1 di 12", "a short pull decides nothing")
        drag(-190)
        waitFor("2 di 12")
        drag(190)
        waitFor("3 di 12")
        drag(0, -220)
        waitFor("4 di 12")
        picture("photos-after-three")
        app.buttons["Annulla l'ultima"].tap()
        waitFor("3 di 12", "undo")
        // Two throws in a row, the second while the first card is still leaving.
        card.swipeLeft(velocity: .fast)
        card.swipeRight(velocity: .fast)
        waitFor("5 di 12")
        // Three taps close together: each one is for the photo that is in front at that moment.
        app.buttons["Elimina"].tap()
        waitFor("6 di 12")
        app.buttons["Tieni"].tap()
        waitFor("7 di 12")
        XCTAssertEqual(app.buttons.matching(identifier: "bin").front.label, "Cestino, 3 elementi")
    }

    @MainActor
    func testWhatWasDecidedIsStillThereLater() {
        launch("few")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        drag(-190)
        waitFor("2 di 12")
        app.buttons["close"].tap()
        let hero = app.buttons["hero-month"]
        XCTAssertTrue(hero.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["close"].waitForNonExistence(timeout: 6))
        picture("photos-home-few")
        hero.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        waitFor("2 di 12", "after closing the page")
        app.terminate()
        launch("few", again: true)
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        waitFor("2 di 12", "after closing the app")
    }

    @MainActor
    func testTheBinGivesBackAndEmpties() {
        launch("few")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        for next in 2...4 {
            drag(-190)
            waitFor("\(next) di 12")
        }
        app.buttons.matching(identifier: "bin").front.tap()
        let empty = app.buttons["empty-bin"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertEqual(empty.label, "Elimina 3 elementi")
        app.buttons.matching(identifier: "bin-tile").element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Elimina 2 elementi"].waitForExistence(timeout: 4))
        picture("photos-bin-one-kept")
        empty.tap()
        XCTAssertTrue(app.staticTexts["Il cestino è vuoto"].waitForExistence(timeout: 8))
        picture("photos-bin-empty")
        app.buttons["Torna alle foto"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        waitFor("4 di 12", "what was deleted still counts")
        XCTAssertEqual(app.buttons.matching(identifier: "bin").front.label, "Cestino, 0 elementi")
    }

    @MainActor
    func testAPhotoOpensAndCloses() {
        launch("few")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.tap()
        let close = app.buttons["close-photo"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        let photo = app.images["Foto"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 4))
        photo.doubleTap()
        picture("photos-zoomed")
        photo.doubleTap()
        photo.swipeDown(velocity: .fast)
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        drag(190)
        waitFor("2 di 12")
    }

    /// The photos of the simulator, through PhotoKit, up to the question of iOS.
    @MainActor
    func testTheRealLibrary() {
        launch("real")
        if app.buttons["Fammi vedere le foto"].firstMatch.waitForExistence(timeout: 8) {
            app.buttons.matching(identifier: "Fammi vedere le foto").front.tap()
            // Limited, full, no.
            let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 10))
            picture("photos-real-permission")
            alert.buttons.element(boundBy: 1).tap()
        }
        let isThere = card.waitForExistence(timeout: 20)
        picture("photos-real-open")
        XCTAssertTrue(isThere)
        let first = place
        drag(-190)
        XCTAssertNotEqual(place, first)
        picture("photos-real")
        app.buttons.matching(identifier: "bin").front.tap()
        let empty = app.buttons["empty-bin"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        empty.tap()
        for host in [XCUIApplication(bundleIdentifier: "com.apple.springboard"), app!] {
            let alert = host.alerts.firstMatch
            guard alert.waitForExistence(timeout: 8) else { continue }
            picture("photos-real-question")
            alert.buttons.element(boundBy: 1).tap()
            XCTAssertTrue(app.staticTexts["Il cestino è vuoto"].waitForExistence(timeout: 15))
            return
        }
        XCTFail("iOS did not ask")
    }
}
