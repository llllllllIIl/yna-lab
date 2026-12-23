import XCTest
@testable import YNALab

/// What reaches the PC when fingers and keys are used.
@MainActor
final class ScreenHandTests: XCTestCase {
    private var hand: RemoteHand!
    private var sent: [ScreenInput] = []

    override func setUp() async throws {
        hand = RemoteHand()
        sent = []
        hand.send = { [weak self] in self?.sent.append($0) }
        hand.resize(to: CGSize(width: 480, height: 270))
        hand.show(monitor: CGSize(width: 1920, height: 1080))
        hand.pointerMoved(to: CGPoint(x: 960, y: 540), isVisible: true)
        hand.listen(true)
    }

    private func drag(_ from: CGPoint, _ step: CGSize, _ count: Int = 30, at start: TimeInterval = 100) {
        for i in 0..<count {
            hand.touches([1: CGPoint(x: from.x + step.width * CGFloat(i), y: from.y + step.height * CGFloat(i))], on: .picture, at: start + Double(i) / 60)
        }
        hand.touches([:], on: .picture, at: start + Double(count) / 60)
    }

    func testThePointerMovesOnThePhoneAndOnThePC() throws {
        drag(CGPoint(x: 100, y: 100), CGSize(width: 3, height: 0))
        let pointer = try XCTUnwrap(hand.pointer)
        XCTAssertGreaterThan(pointer.x, 1100)
        XCTAssertEqual(pointer.y, 540)
        guard case .move(let x, let y)? = sent.last else { return XCTFail("nothing sent") }
        XCTAssertEqual(x, pointer.x / 1919, accuracy: 0.0001)
        XCTAssertEqual(y, 540.0 / 1079, accuracy: 0.0001)
    }

    func testThePointerStopsAtTheEdges() {
        drag(CGPoint(x: 400, y: 200), CGSize(width: -40, height: -40))
        XCTAssertEqual(hand.pointer, .zero)
        XCTAssertEqual(sent.last, .move(x: 0, y: 0))
    }

    func testLatePositionsOfThePCDoNotPullThePointerBack() {
        drag(CGPoint(x: 100, y: 100), CGSize(width: 3, height: 0))
        let pointer = hand.pointer
        hand.pointerMoved(to: CGPoint(x: 970, y: 540), isVisible: true)
        XCTAssertEqual(hand.pointer, pointer)
    }

    func testTouchModePointsWhereTheFingerIs() {
        hand.use(.touch)
        hand.touches([1: CGPoint(x: 240, y: 135)], on: .picture, at: 100)
        hand.touches([:], on: .picture, at: 100.1)
        XCTAssertEqual(hand.pointer, CGPoint(x: 960, y: 540))
        XCTAssertEqual(sent.last, .button(.left, down: true))
        hand.letGo()
        XCTAssertEqual(sent.last, .button(.left, down: false))
    }

    func testDragKeyIsLetGoWithThePage() {
        hand.toggleDrag()
        XCTAssertTrue(hand.isDragging)
        XCTAssertEqual(sent, [.button(.left, down: true)])
        hand.letGo()
        XCTAssertEqual(sent.last, .button(.left, down: false))
        XCTAssertFalse(hand.isDragging)
    }

    func testALostConnectionForgetsTheButtonWithoutSending() {
        hand.toggleDrag()
        hand.listen(false)
        XCTAssertFalse(hand.isDragging)
        XCTAssertEqual(sent.count, 1)
        hand.press("enter")
        XCTAssertEqual(sent.count, 1)
    }

    func testWordsAreSentAsTheyChange() {
        hand.write("c")
        hand.write("ci")
        hand.write("ciap")
        hand.write("ciao ")
        XCTAssertEqual(sent, [.text("c", erase: 0), .text("i", erase: 0), .text("ap", erase: 0), .text("o ", erase: 1)])
        hand.press("enter")
        XCTAssertEqual(sent.last, .key("enter"))
        XCTAssertEqual(hand.text, "")
        // The words before Enter cannot be corrected any more.
        hand.write("x")
        XCTAssertEqual(sent.last, .text("x", erase: 0))
    }

    func testWordsWrittenWithoutConnectionArriveLater() {
        hand.write("cia")
        hand.listen(false)
        hand.write("ciao")
        XCTAssertEqual(sent.count, 1)
        hand.listen(true)
        XCTAssertEqual(sent.last, .text("o", erase: 0))
    }

    func testBackspaceTakesALetterFromTheFieldOrPressesTheKey() {
        hand.write("si")
        hand.backspace()
        XCTAssertEqual(hand.text, "s")
        XCTAssertEqual(sent.last, .text("", erase: 1))
        hand.backspace()
        hand.backspace()
        XCTAssertEqual(sent.last, .key("backspace"))
    }

    func testModifiersGoWithTheNextKeyOnly() {
        hand.tap(.ctrl)
        XCTAssertTrue(hand.combine("c"))
        XCTAssertEqual(sent.last, .key("ctrl+c"))
        XCTAssertFalse(hand.combine("c"))
        hand.tap(.alt)
        hand.tap(.alt)
        hand.press("tab")
        hand.press("tab")
        XCTAssertEqual(sent.suffix(2), [.key("alt+tab"), .key("alt+tab")])
    }

    func testPastedLinesStayTogether() {
        hand.paste("una riga\naltra riga")
        XCTAssertEqual(sent, [.text("una riga\naltra riga", erase: 0)])
        XCTAssertEqual(hand.text, "")
    }

    func testArrowsOfTheLaneTurnOneNotch() {
        hand.notch(up: true)
        hand.notch(up: false)
        XCTAssertEqual(sent, [.wheel(dx: 0, dy: 120), .wheel(dx: 0, dy: -120)])
    }
}
