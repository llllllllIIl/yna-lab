import XCTest

/// Real fingers on the remote screen; what they did is read back from the pretend PC.
final class PCGestureTests: AppTestCase {
    private struct Input: Decodable, Equatable {
        let screen: Int
        let type: String
        var x: Double?
        var y: Double?
        var button: String?
        var down: Bool?
        var dy: Int?
        var text: String?
        var erase: Int?
        var key: String?
    }

    override func setUp() async throws {
        continueAfterFailure = false
        // Also forgets what the test before did.
        try await ask("demo", body: #"{"scenario":"normal"}"#)
    }

    @MainActor
    func testTheFingerMovesAndClicks() async throws {
        let picture = openScreen()
        let before = try await inputs().filter { $0.type == "move" }.count
        drag(picture, from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.6, dy: 0.5))
        try await until { $0.filter { $0.type == "move" }.count > before + 3 }
        let moves = try await inputs().filter { $0.type == "move" }
        XCTAssertGreaterThan(moves.last?.x ?? 0, 0.45)
        XCTAssertEqual(moves.last?.y ?? 0, 0.5, accuracy: 0.05)

        picture.tap()
        try await until { self.buttons($0) == ["left down", "left up"] }
        self.picture("pc-gesture-click")
    }

    @MainActor
    func testDoubleTapAndRightClick() async throws {
        let picture = openScreen()
        picture.doubleTap()
        try await until { self.buttons($0) == ["left down", "left up", "left down", "left up"] }
        picture.twoFingerTap()
        try await until { self.buttons($0).suffix(2) == ["right down", "right up"] }
    }

    @MainActor
    func testThePadOfTheUprightPageAndTheDragKey() async throws {
        let app = launchDemo(open: "pc/screen/0")
        let pad = app.descendants(matching: .any)["pad"].firstMatch
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        try await ready(app)
        app.buttons["Trascina"].tap()
        try await until { self.buttons($0) == ["left down"] }
        drag(pad, from: CGVector(dx: 0.2, dy: 0.3), to: CGVector(dx: 0.7, dy: 0.7))
        try await until { $0.contains { $0.type == "move" } }
        let held = try await inputs()
        XCTAssertEqual(buttons(held), ["left down"])
        app.buttons["Trascina"].tap()
        try await until { self.buttons($0) == ["left down", "left up"] }
    }

    @MainActor
    func testLeavingThePageLetsTheButtonGo() async throws {
        let app = launchDemo(open: "pc/screen/0")
        try await ready(app)
        app.buttons["Trascina"].tap()
        try await until { self.buttons($0) == ["left down"] }
        app.buttons["Chiudi"].firstMatch.tap()
        try await until { self.buttons($0) == ["left down", "left up"] }
        XCTAssertTrue(app.buttons["Usa il PC"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheWheel() async throws {
        let app = launchDemo(open: "pc/screen/0")
        try await ready(app)
        let lane = app.descendants(matching: .any)["Scorri"].firstMatch
        lane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        try await until { $0.last { $0.type == "wheel" }?.dy == 120 }
        lane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        try await until { $0.last { $0.type == "wheel" }?.dy == -120 }
    }

    @MainActor
    func testWordsAndKeys() async throws {
        let app = launchDemo(open: "pc/screen/0")
        try await ready(app)
        let field = app.textFields["Scrivi o detta sul PC"]
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("ciao")
        try await until { self.written($0) == "ciao" }
        picture("pc-gesture-typing")
        field.typeText("\n")
        try await until { $0.contains { $0.key == "enter" } }

        app.buttons["Ctrl"].tap()
        XCTAssertTrue(app.buttons["Ctrl"].isSelected)
        field.typeText("c")
        try await until { $0.last { $0.type == "key" }?.key == "ctrl+c" }
        XCTAssertFalse(app.buttons["Ctrl"].isSelected)
        app.buttons["Esc"].tap()
        try await until { $0.last { $0.type == "key" }?.key == "escape" }
    }

    @MainActor
    func testTheOtherMonitorAndTheWayRound() async throws {
        let app = launchDemo(open: "pc/screen/0")
        try await ready(app)
        app.buttons["2"].firstMatch.tap()
        let second = app.descendants(matching: .any)["Schermo 2 del PC"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(2))
        second.tap()
        try await until { $0.contains { $0.screen == 1 && $0.type == "button" } }

        app.buttons["Gira la pagina"].tap()
        XCTAssertTrue(app.buttons["Nascondi i comandi"].waitForExistence(timeout: 5))
        picture("pc-gesture-turned")
        app.buttons["Nascondi i comandi"].tap()
        app.buttons["Mostra i comandi"].tap()
        app.buttons["Gira la pagina"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pad"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testShutdownIsAskedAndCancelled() async throws {
        let app = launchDemo(open: "pc")
        let key = app.buttons["Spegni…"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        key.tap()
        app.buttons["Tra 30 minuti"].tap()
        app.buttons["Spegni tra 30 minuti"].tap()
        let cancel = app.buttons["Annulla lo spegnimento"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        picture("pc-gesture-shutdown")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
    }

    @MainActor
    func testTheLastMinuteOfTheProcessor() {
        let app = launchDemo(open: "pc")
        let gauge = app.buttons["CPU"]
        XCTAssertTrue(gauge.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 6)
        gauge.tap()
        let words = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nell'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 8))
        picture("pc-gesture-load")
    }

    // MARK: Help

    @MainActor
    private func openScreen() -> XCUIElement {
        let app = launchDemo(open: "pc/screen/0")
        let picture = app.descendants(matching: .any)["picture"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2.5)
        return picture
    }

    /// The page is there and the video has begun.
    @MainActor
    private func ready(_ app: XCUIApplication) async throws {
        XCTAssertTrue(app.descendants(matching: .any)["picture"].firstMatch.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2.5))
    }

    @MainActor
    private func drag(_ element: XCUIElement, from: CGVector, to: CGVector) {
        element.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.02, thenDragTo: element.coordinate(withNormalizedOffset: to), withVelocity: .default, thenHoldForDuration: 0.1)
    }

    private func buttons(_ inputs: [Input]) -> [String] {
        inputs.filter { $0.type == "button" }.map { "\($0.button ?? "") \($0.down == true ? "down" : "up")" }
    }

    /// What a text field of the PC would hold.
    private func written(_ inputs: [Input]) -> String {
        inputs.filter { $0.type == "text" }.reduce("") { String($0.dropLast($1.erase ?? 0)) + ($1.text ?? "") }
    }

    private func until(_ isDone: ([Input]) -> Bool, line: UInt = #line) async throws {
        var last: [Input] = []
        for _ in 0..<40 {
            last = try await inputs()
            if isDone(last) { return }
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTFail("the PC got \(last.suffix(8))", line: line)
    }

    private func inputs() async throws -> [Input] {
        try JSONDecoder().decode([Input].self, from: try await ask("demo/input"))
    }

    @discardableResult
    private func ask(_ path: String, body: String? = nil) async throws -> Data {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8765/\(path)")))
        request.setValue("Bearer demo", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        return try await URLSession.shared.data(for: request).0
    }
}
