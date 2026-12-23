import XCTest
@testable import YNALab

final class ScreenTouchTests: XCTestCase {
    private typealias Action = TouchMachine.Action
    private var machine = TouchMachine()

    /// One finger that goes through these places, a frame apart, and leaves.
    private func finger(_ points: [CGPoint], from start: TimeInterval, step: TimeInterval = 1 / 60, id: Int = 0) -> [Action] {
        var actions: [Action] = []
        for (i, point) in points.enumerated() { actions += machine.update([id: point], at: start + Double(i) * step) }
        return actions + machine.update([:], at: start + Double(points.count) * step)
    }

    private func line(_ from: CGPoint, _ step: CGSize, _ count: Int) -> [CGPoint] {
        (0..<count).map { CGPoint(x: from.x + step.width * CGFloat($0), y: from.y + step.height * CGFloat($0)) }
    }

    private let place = CGPoint(x: 100, y: 100)

    override func setUp() { machine = TouchMachine() }

    func testTapPressesAtOnceAndLetsGoALittleLater() {
        XCTAssertEqual(finger([place, place], from: 10), [.press])
        XCTAssertEqual(machine.deadline ?? 0, 10 + 2.0 / 60 + TouchMachine.release, accuracy: 0.001)
        XCTAssertEqual(machine.tick(10.1), [])
        XCTAssertEqual(machine.tick(10.3), [.release])
        XCTAssertNil(machine.deadline)
    }

    func testQuickSecondTapIsADoubleClick() {
        _ = finger([place, place], from: 10)
        // It comes back before the button is let go, and leaves again.
        XCTAssertEqual(finger([place, place], from: 10.12), [.release, .press])
        XCTAssertEqual(machine.tick(11), [.release])
    }

    func testSlowerSecondTapIsStillTwoWholeClicks() {
        _ = finger([place, place], from: 10)
        XCTAssertEqual(finger([place, place], from: 10.3), [.release, .press])
        XCTAssertEqual(machine.tick(11), [.release])
    }

    func testTapThenDragHoldsOnePressFromTheStart() {
        XCTAssertEqual(finger([place, place], from: 10), [.press])
        let actions = finger(line(place, CGSize(width: 4, height: 0), 12), from: 10.12)
        XCTAssertEqual(actions.filter { $0 == .press }, [])
        XCTAssertEqual(actions.last, .release)
        XCTAssertGreaterThan(moved(actions).width, 20)
        XCTAssertFalse(machine.isDown)
    }

    func testRestingFingerDoesNothing() {
        _ = machine.update([0: place], at: 10)
        XCTAssertNil(machine.deadline)
        XCTAssertEqual(machine.update([:], at: 11), [])
    }

    func testARollingFingerStillClicks() {
        let roll = [place, CGPoint(x: 103, y: 101), CGPoint(x: 105, y: 102), CGPoint(x: 106, y: 103)]
        XCTAssertEqual(finger(roll, from: 10), [.press])
    }

    func testMovementStartsWithoutAJump() {
        let actions = finger(line(place, CGSize(width: 1, height: 0), 60), from: 10)
        let steps = actions.compactMap { action -> CGFloat? in if case .move(let step, _) = action { step.width } else { nil } }
        XCTAssertEqual(steps.max(), 1)
        // Only the first points, while it is not clear yet that it moves, are lost.
        XCTAssertGreaterThan(steps.count, 45)
        XCTAssertFalse(actions.contains(.press))
    }

    func testTwoFingersTapIsARightClick() {
        _ = machine.update([0: place], at: 10)
        _ = machine.update([0: place, 1: CGPoint(x: 160, y: 100)], at: 10.03)
        XCTAssertEqual(machine.update([1: CGPoint(x: 160, y: 100)], at: 10.12), [.rightClick])
        XCTAssertEqual(machine.update([:], at: 10.13), [])
    }

    func testTwoFingersScrollAndLeaveWithTheirSpeed() {
        var actions: [Action] = []
        for i in 0..<20 {
            let y = 100 + CGFloat(i) * 6
            actions += machine.update([0: CGPoint(x: 100, y: y), 1: CGPoint(x: 150, y: y)], at: 10 + Double(i) / 60)
        }
        actions += machine.update([:], at: 10 + 20.0 / 60)
        guard case .scrollEnded(let speed)? = actions.last else { return XCTFail("no end") }
        XCTAssertEqual(speed.height, 360, accuracy: 40)
        XCTAssertTrue(actions.contains(.scroll(CGSize(width: 0, height: 6))))
    }

    func testPinchZoomsAndDoesNotScroll() {
        var actions: [Action] = []
        for i in 0..<20 {
            let half = 30 + CGFloat(i) * 5
            actions += machine.update([0: CGPoint(x: 200 - half, y: 100), 1: CGPoint(x: 200 + half, y: 100)], at: 10 + Double(i) / 60)
        }
        let zoom = actions.reduce(CGFloat(1)) { total, action in if case .zoom(let factor, _, _) = action { total * factor } else { total } }
        XCTAssertGreaterThan(zoom, 2.5)
        XCTAssertFalse(actions.contains { if case .scroll = $0 { true } else { false } })
    }

    func testThreeFingersOpenTheKeyboard() {
        let three = [0: place, 1: CGPoint(x: 150, y: 100), 2: CGPoint(x: 200, y: 100)]
        _ = machine.update(three, at: 10)
        XCTAssertEqual(machine.update([:], at: 10.1), [.keyboard])
    }

    func testDragKeyHoldsUntilTheNextTap() {
        XCTAssertEqual(machine.setHolding(true), [.press])
        let actions = finger(line(place, CGSize(width: 5, height: 0), 20), from: 10)
        XCTAssertFalse(actions.contains(.release))
        XCTAssertTrue(machine.isDown)
        XCTAssertEqual(finger([place, place], from: 12), [.release])
        XCTAssertFalse(machine.isHolding)
        XCTAssertNil(machine.deadline)
    }

    func testNothingStaysPressedWhenThePhoneTakesTheFingersAway() {
        _ = machine.setHolding(true)
        _ = machine.update([0: place], at: 10)
        XCTAssertEqual(machine.cancel(), [.release])
        XCTAssertEqual(machine.cancel(), [])
        XCTAssertFalse(machine.isHolding)
    }

    // MARK: Touch mode

    func testTouchClicksWhereTheFingerIs() {
        machine.mode = .touch
        XCTAssertEqual(finger([place, place], from: 10), [.point(place), .press])
        // A double click on the very same point, even if the second tap is a little away.
        XCTAssertEqual(finger([CGPoint(x: 108, y: 104), CGPoint(x: 108, y: 104)], from: 10.12), [.release, .press])
    }

    func testTouchHeldIsARightClick() {
        machine.mode = .touch
        _ = machine.update([0: place], at: 10)
        XCTAssertEqual(machine.deadline ?? 0, 10 + TouchMachine.hold, accuracy: 0.001)
        XCTAssertEqual(machine.tick(10.5), [.held])
        XCTAssertEqual(machine.update([:], at: 10.7), [.point(place), .rightClick])
    }

    func testTouchHeldThenMovedDrags() {
        machine.mode = .touch
        _ = machine.update([0: place], at: 10)
        _ = machine.tick(10.5)
        let end = CGPoint(x: 140, y: 100)
        XCTAssertEqual(machine.update([0: end], at: 10.6), [.point(place), .press, .point(end)])
        XCTAssertEqual(machine.update([:], at: 10.7), [.release])
    }

    func testTouchMovesThePointerWithoutPressing() {
        machine.mode = .touch
        let actions = finger(line(place, CGSize(width: 5, height: 0), 20), from: 10)
        XCTAssertFalse(actions.contains(.press))
        XCTAssertEqual(actions.last, .point(CGPoint(x: 195, y: 100)))
    }

    func testTouchDragKeyIsForOneDrag() {
        machine.mode = .touch
        XCTAssertEqual(machine.setHolding(true), [])
        let actions = finger(line(place, CGSize(width: 5, height: 0), 20), from: 10)
        XCTAssertEqual(Array(actions.prefix(2)), [.point(place), .press])
        XCTAssertEqual(actions.last, .release)
        XCTAssertFalse(machine.isHolding)
    }

    func testTouchRightKeyIsForOneTap() {
        machine.mode = .touch
        machine.rightNext = true
        XCTAssertEqual(finger([place, place], from: 10), [.point(place), .rightClick])
        XCTAssertFalse(machine.rightNext)
    }

    private func moved(_ actions: [Action]) -> CGSize {
        actions.reduce(CGSize.zero) { total, action in
            guard case .move(let step, _) = action else { return total }
            return CGSize(width: total.width + step.width, height: total.height + step.height)
        }
    }
}
