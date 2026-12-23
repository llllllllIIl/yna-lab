import XCTest

final class TabTests: AppTestCase {
    @MainActor
    func testEverySectionOpens() {
        let app = launchDemo()
        for name in ["PC", "Agenda", "Sveglie", "Musica", "Foto", "Claude"] {
            let tab = app.buttons[name].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 10), name)
            tab.tap()
            XCTAssertTrue(tab.isSelected, name)
        }
    }
}
