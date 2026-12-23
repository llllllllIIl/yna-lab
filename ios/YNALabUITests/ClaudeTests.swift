import XCTest

/// Claude's page with the fingers, against the pretend PC.
final class ClaudeTests: AppTestCase {
    private let rendering = "claude/chat/00000000-0000-4000-8000-000000000000"
    private let texts = "claude/chat/00000000-0000-4000-8000-000000000002"
    private let holidays = "claude/chat/00000000-0000-4000-8000-000000000003"

    override func setUp() async throws {
        continueAfterFailure = false
        try await scenario("normal")
    }

    private func scenario(_ name: String) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8765/demo")!)
        request.httpMethod = "POST"
        request.httpBody = Data("{\"scenario\":\"\(name)\"}".utf8)
        _ = try await URLSession.shared.data(for: request)
    }

    @MainActor
    private func saying(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    @MainActor
    func testAChatOpensAndTheMarkGoes() {
        let app = launchDemo(open: "claude")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rendering, 3 immagini da vedere'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(app.buttons["Chiama Claude su questa chat"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["send-answer"].waitForExistence(timeout: 10))
        app.buttons["Indietro"].firstMatch.tap()
        let read = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rendering, Ti ha fatto una domanda'")).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 10))
        XCTAssertFalse(read.label.contains("da leggere"))
        picture("claude-test-read")
    }

    @MainActor
    func testAPictureIsChosenAndSent() {
        let app = launchDemo(open: rendering)
        let send = app.buttons["send-answer"]
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        XCTAssertFalse(send.isEnabled)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Alba, Luce calda'")).firstMatch.tap()
        XCTAssertTrue(send.isEnabled)
        XCTAssertEqual(send.label, "Rispondi «Alba»")
        picture("claude-test-chosen")
        send.tap()
        XCTAssertTrue(saying(app, "Ho messo in coda l'alba").waitForExistence(timeout: 15))
        XCTAssertFalse(send.exists)
        picture("claude-test-answered")
    }

    @MainActor
    func testAPictureOpensAndClosesByPulling() {
        let app = launchDemo(open: rendering)
        let image = app.buttons.matching(identifier: "chat-picture").matching(NSPredicate(format: "label == 'Ora blu'")).firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 20))
        image.tap()
        let close = app.buttons["close-picture"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        app.swipeLeft()
        XCTAssertTrue(saying(app, "2 di 3").waitForExistence(timeout: 5))
        picture("claude-test-viewer")
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testAWrittenAnswer() {
        let app = launchDemo(open: holidays)
        let field = app.textViews["reply-field"].exists ? app.textViews["reply-field"] : app.descendants(matching: .any)["reply-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("Usa il primo")
        picture("claude-test-writing")
        app.buttons["send-reply"].tap()
        XCTAssertTrue(saying(app, "Usa il primo").waitForExistence(timeout: 5))
        XCTAssertTrue(saying(app, "ho aggiornato il lavoro come hai chiesto").waitForExistence(timeout: 15))
    }

    @MainActor
    func testADoubtfulAnswerSaysIt() async throws {
        try await scenario("reply-uncertain")
        let app = launchDemo(open: holidays, step: "typing")
        let send = app.buttons["send-reply"]
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        send.tap()
        XCTAssertTrue(app.buttons["Riprova"].waitForExistence(timeout: 15))
        XCTAssertTrue(saying(app, "Forse non è arrivato").exists)
        picture("claude-test-doubt")
    }

    @MainActor
    func testAQuestionThatWaitsOnThePCOpensItsScreen() {
        let app = launchDemo(open: texts, step: "chosen")
        let send = app.buttons["send-answer"]
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        XCTAssertEqual(send.label, "Rispondi sul PC")
        send.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 10))
        picture("claude-test-screen")
    }

    @MainActor
    func testOlderMessagesArriveWhileScrolling() {
        let app = launchDemo(open: holidays)
        XCTAssertTrue(app.buttons["Chiama Claude su questa chat"].waitForExistence(timeout: 20))
        let oldest = saying(app, "Passiamo alla scena 1:")
        for _ in 0..<30 where !oldest.exists { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(oldest.waitForExistence(timeout: 5))
        picture("claude-test-oldest")
    }

    @MainActor
    func testSearch() {
        let app = launchDemo(open: "claude")
        let search = app.buttons["Cerca nelle chat"].firstMatch
        for _ in 0..<4 where !search.isHittable { app.swipeUp() }
        search.tap()
        app.textFields.firstMatch.typeText("ortigia")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Viaggio in Sicilia'")).firstMatch.waitForExistence(timeout: 10))
        app.buttons["Annulla"].tap()
        XCTAssertTrue(app.buttons["call-pc"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testANoticeArrivesWhileTheAppIsOpen() async throws {
        try await scenario("working")
        let app = launchDemo(open: "pc")
        XCTAssertTrue(saying(app, "Rendering ha finito").waitForExistence(timeout: 25))
        picture("claude-test-banner")
        app.buttons["Apri"].firstMatch.tap()
        XCTAssertTrue(app.buttons["send-answer"].waitForExistence(timeout: 10))
    }
}
