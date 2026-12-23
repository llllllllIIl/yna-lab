import XCTest

@MainActor
final class MusicUITests: AppTestCase {
    override func setUp() { continueAfterFailure = false }

    private func wait(_ element: XCUIElement, _ condition: String, _ note: String = "") {
        expectation(for: NSPredicate(format: condition), evaluatedWith: element)
        waitForExpectations(timeout: 8) { if $0 != nil { XCTFail("\(note) \(condition): \(element.debugDescription.prefix(300))") } }
    }

    func testKeysAnswerAtOnce() {
        let app = launchDemo(open: "music")
        XCTAssertTrue(app.buttons["Pausa"].waitForExistence(timeout: 15))
        app.buttons["Pausa"].tap()
        XCTAssertTrue(app.buttons["Riproduci"].waitForExistence(timeout: 1))
        app.buttons["Riproduci"].tap()
        XCTAssertTrue(app.buttons["Pausa"].waitForExistence(timeout: 1))
        let song = app.descendants(matching: .any)["song"]
        app.buttons["Brano successivo"].tap()
        wait(song, "label CONTAINS 'Vetri appannati'")
        app.buttons["Ripeti"].tap()
        wait(app.buttons["Ripeti"], "value == 'attivo'")
        picture("music-next")
    }

    func testSeekAndVolume() {
        let app = launchDemo(open: "music")
        let place = app.descendants(matching: .any)["position"]
        XCTAssertTrue(place.waitForExistence(timeout: 15))
        let from = place.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
        from.press(forDuration: 0.1, thenDragTo: place.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)), withVelocity: .slow, thenHoldForDuration: 0.3)
        wait(place, "value BEGINSWITH '2 minuti' OR value BEGINSWITH '3 minuti'", "seek")
        let volume = app.descendants(matching: .any)["Volume del PC"].firstMatch
        volume.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: volume.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        wait(volume, "value != '62%'", "volume")
        // The PC's own news must not bring it back.
        let mine = volume.value as? String
        sleep(3)
        XCTAssertEqual(volume.value as? String, mine)
    }

    func testListenOnThePhone() {
        let app = launchDemo(open: "music")
        // While it plays the name also tells the delay.
        let listen = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Ascolta sul telefono'")).firstMatch
        XCTAssertTrue(listen.waitForExistence(timeout: 15))
        listen.tap()
        XCTAssertTrue(app.staticTexts["Spotify sul PC, si sente sul telefono"].waitForExistence(timeout: 12))
        picture("music-listening")
        // The other pages say the same.
        app.buttons["PC"].tap()
        wait(app.switches.matching(NSPredicate(format: "label CONTAINS 'Audio sul telefono'")).firstMatch, "value == '1'")
        app.buttons["Musica"].tap()
        listen.tap()
        XCTAssertTrue(app.staticTexts["Spotify sul PC, si sente sul PC"].waitForExistence(timeout: 5))
    }

    func testBendTheCurve() {
        let app = launchDemo(open: "music/equalizer")
        let band = app.descendants(matching: .any)["band-4"]
        XCTAssertTrue(band.waitForExistence(timeout: 15))
        XCTAssertEqual(band.value as? String, "meno 2 decibel")
        band.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.1, thenDragTo: band.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)), withVelocity: .slow, thenHoldForDuration: 0.2)
        wait(band, "value == 'più 4 decibel'", "drag")
        XCTAssertTrue(app.buttons["Mio"].isSelected)
        picture("music-bent")
        app.buttons["Bassi"].tap()
        wait(app.descendants(matching: .any)["band-0"], "value == 'più 6 decibel'", "preset")
        app.buttons["Azzera"].tap()
        wait(app.descendants(matching: .any)["band-0"], "value == '0 decibel'", "reset")
        app.buttons["Annulla"].firstMatch.tap()
        wait(app.descendants(matching: .any)["band-0"], "value == 'più 6 decibel'", "undo")
        app.buttons["Indietro"].tap()
        XCTAssertTrue(app.buttons["Equalizzatore"].waitForExistence(timeout: 5))
    }
}
