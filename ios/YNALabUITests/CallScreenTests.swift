import XCTest

/// The call used with the fingers, on the sample moments of `CallSamples`.
final class CallScreenTests: AppTestCase {
    @MainActor
    private func key(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.buttons.matching(identifier: name).front }

    @MainActor
    private func openCall(_ step: String, route: String = "call/pc") -> XCUIApplication {
        continueAfterFailure = false
        let app = launchDemo(open: route, step: step)
        XCTAssertTrue(key(app, "Riduci la chiamata").waitForExistence(timeout: 20))
        return app
    }

    @MainActor
    func testMuteReduceComeBackAndHangUp() {
        let app = openCall("listening")
        tap(key(app, "Spegni il microfono"), until: key(app, "Riattiva il microfono"))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Microfono spento'")).firstMatch.waitForExistence(timeout: 3))
        picture("call-test-muted")

        key(app, "Riduci la chiamata").tap()
        let bar = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Claude sul PC'")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        picture("call-test-reduced")
        bar.tap()
        XCTAssertTrue(key(app, "Tastiera").exists || key(app, "Scrivi a Claude").waitForExistence(timeout: 5))

        key(app, "Riattacca").tap()
        XCTAssertTrue(key(app, "Riduci la chiamata").waitForNonExistence(timeout: 5))
        picture("call-test-after")
    }

    @MainActor
    func testWriteInsteadOfSpeaking() {
        let app = openCall("listening")
        key(app, "Scrivi a Claude").tap()
        XCTAssertTrue(key(app, "Torna ai tasti").waitForExistence(timeout: 5))
        // A field that can grow is a text view for the system.
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Come va il rendering?")
        picture("call-test-typing")
        key(app, "Invia").tap()
        XCTAssertTrue(key(app, "Torna ai tasti").exists)
        XCTAssertFalse(key(app, "Invia").isEnabled)
        key(app, "Torna ai tasti").tap()
        XCTAssertTrue(key(app, "Riattacca").waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheOtherMonitorAndThePinch() {
        let app = openCall("listening")
        let second = key(app, "2")
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        second.tap()
        let screen = app.images["Schermo 2 del PC"].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        screen.pinch(withScale: 2.4, velocity: 2)
        picture("call-test-pinch")
        screen.doubleTap()
        picture("call-test-pinch-back")
    }

    @MainActor
    func testReadTheConversationAndTheChats() {
        let app = openCall("listening")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Vuoi altro'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Conversazione"].waitForExistence(timeout: 5))
        app.swipeDown(velocity: .fast)
        key(app, "Chat sul PC").tap()
        XCTAssertTrue(app.staticTexts["Tocca una chat e Claude la legge."].waitForExistence(timeout: 8))
        picture("call-test-chats")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rendering'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Tocca una chat e Claude la legge."].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testAnApprovalCanBeReadAndTouched() {
        let app = openCall("approval")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Chiudo Chrome'")).firstMatch.waitForExistence(timeout: 5))
        key(app, "Vedi il comando").tap()
        XCTAssertTrue(key(app, "Nascondi il comando").waitForExistence(timeout: 3))
        picture("call-test-details")
        XCTAssertTrue(key(app, "Consenti").isHittable && key(app, "Nega").isHittable)
        XCTAssertGreaterThanOrEqual(key(app, "Nega").frame.height, 44)
        key(app, "Consenti").tap()
    }

    /// The way to the remote screen: the call stays there as a small face, and a touch brings it back.
    @MainActor
    func testTheCallStaysOverTheRemoteScreen() {
        let app = openCall("listening")
        key(app, "Usa lo schermo del PC").tap()
        // The page underneath has a key with the same words.
        let chip = app.buttons.matching(NSPredicate(format: "label == 'Torna alla chiamata' AND identifier != 'call-pc'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 6))
        let before = chip.frame
        chip.press(forDuration: 0.1, thenDragTo: app.windows.firstMatch)
        picture("call-test-chip")
        XCTAssertNotEqual(chip.frame, before)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(chip.frame))
        chip.tap()
        XCTAssertTrue(key(app, "Riduci la chiamata").waitForExistence(timeout: 5))
    }
}
