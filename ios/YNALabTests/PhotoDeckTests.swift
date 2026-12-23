import XCTest
@testable import YNALab

/// How the swipe feels and what it decides, without views and without photos.
final class PhotoDeckTests: XCTestCase {
    private let width: CGFloat = 393

    // MARK: Physics

    func testTheThresholdFollowsTheScreen() {
        XCTAssertEqual(SwipePhysics.threshold(screenWidth: 375), 112.5)
        XCTAssertEqual(SwipePhysics.threshold(screenWidth: 393), 117.9, accuracy: 0.01)
        XCTAssertEqual(SwipePhysics.threshold(screenWidth: 440), 130)
        XCTAssertEqual(SwipePhysics.threshold(screenWidth: 300), 96)
    }

    private func outcome(_ x: CGFloat, _ y: CGFloat = 0, v: CGPoint = .zero, armed: SwipeSide = .none) -> SwipeSide {
        SwipePhysics.outcome(offset: CGPoint(x: x, y: y), velocity: v, armed: armed, threshold: 118)
    }

    func testLettingGoDecidesByDistanceOrBySpeed() {
        XCTAssertEqual(outcome(-60), .none)
        XCTAssertEqual(outcome(-125, armed: .left), .left)
        XCTAssertEqual(outcome(60, v: CGPoint(x: 900, y: 0)), .right, "a short quick flick counts")
        XCTAssertEqual(outcome(8, v: CGPoint(x: 3000, y: 0)), .none, "too short to be meant")
        XCTAssertEqual(outcome(130, v: CGPoint(x: -400, y: 0), armed: .right), .none, "the finger was coming back")
        XCTAssertEqual(outcome(60, v: CGPoint(x: -2000, y: 0)), .none, "never the side opposite to the card")
        XCTAssertEqual(outcome(10, -130, armed: .up), .up)
        XCTAssertEqual(outcome(10, -60, v: CGPoint(x: 0, y: -900)), .up)
        XCTAssertEqual(outcome(10, 200), .none, "downwards decides nothing")
        XCTAssertEqual(outcome(10, -130, v: CGPoint(x: 0, y: 500), armed: .up), .none)
    }

    func testTheThresholdHasAMargin() {
        var latch = ThresholdLatch()
        XCTAssertFalse(latch.update(CGPoint(x: 117, y: 0), threshold: 118))
        XCTAssertTrue(latch.update(CGPoint(x: 119, y: 0), threshold: 118))
        XCTAssertEqual(latch.side, .right)
        XCTAssertFalse(latch.update(CGPoint(x: 112, y: 0), threshold: 118), "a trembling finger does not make it tap again")
        XCTAssertTrue(latch.update(CGPoint(x: 107, y: 0), threshold: 118))
        XCTAssertEqual(latch.side, .none)
    }

    func testTheGrabbedPointStaysUnderTheFinger() {
        let grab = CGPoint(x: 80, y: -150)
        for (offset, angle) in [(CGPoint(x: 110, y: 0), 0.05), (CGPoint(x: -200, y: 40), -0.17), (CGPoint(x: 0, y: -90), 0.02)] {
            let finger = CGPoint(x: grab.x + offset.x, y: grab.y + offset.y)
            let point = SwipePhysics.cardPoint(at: finger, offset: offset, anchor: grab, angle: angle)
            XCTAssertEqual(point.x, grab.x, accuracy: 0.001)
            XCTAssertEqual(point.y, grab.y, accuracy: 0.001)
        }
    }

    func testANewPivotDoesNotMoveTheCard() {
        let old = CGPoint(x: 80, y: -150), new = CGPoint(x: -40, y: 90), offset = CGPoint(x: 120, y: 30), angle = 0.15
        let after = SwipePhysics.reanchored(offset: offset, from: old, to: new, angle: angle)
        for corner in [CGPoint(x: -180, y: -240), CGPoint(x: 180, y: 240)] {
            func seen(_ o: CGPoint, _ a: CGPoint) -> CGPoint {
                let r = SwipePhysics.rotated(CGPoint(x: corner.x - a.x, y: corner.y - a.y), by: angle)
                return CGPoint(x: a.x + r.x + o.x, y: a.y + r.y + o.y)
            }
            XCTAssertEqual(seen(offset, old).x, seen(after, new).x, accuracy: 0.001)
            XCTAssertEqual(seen(offset, old).y, seen(after, new).y, accuracy: 0.001)
        }
    }

    func testTheSpringIsTheSameAtEverySpeedOfTheScreen() {
        func after(_ steps: Int) -> SpringValue {
            var spring = SpringValue(value: 200, velocity: -900)
            for _ in 0..<steps { spring.advance(to: 0, .back, dt: 0.4 / Double(steps)) }
            return spring
        }
        XCTAssertEqual(after(24).value, after(48).value, accuracy: 0.0001)
        XCTAssertEqual(after(24).velocity, after(4).velocity, accuracy: 0.001)
        var spring = SpringValue(value: 200)
        for _ in 0..<240 { spring.advance(to: 0, .back, dt: 1 / 120) }
        XCTAssertTrue(spring.settle(at: 0, within: 0.3, speed: 6))
        XCTAssertEqual(spring.value, 0)
    }

    func testAResistingCardIsCaughtWhereItIsSeen() {
        for x in stride(from: CGFloat(-300), through: 300, by: 37) {
            XCTAssertEqual(SwipePhysics.unbanded(SwipePhysics.rubberBand(x, limit: 90), limit: 90), x, accuracy: 0.01)
            XCTAssertLessThan(abs(SwipePhysics.rubberBand(x, limit: 90)), 90)
        }
    }

    // MARK: Size of the card

    func testACardIsAlwaysWhole() {
        let area = CGSize(width: 361, height: 520)
        for pixels in [CGSize(width: 4032, height: 3024), CGSize(width: 3024, height: 4032), CGSize(width: 1206, height: 2622), CGSize(width: 12000, height: 3000)] {
            let photo = CardLayout.photo(pixels, in: area), card = CardLayout.card(pixels, in: area)
            XCTAssertEqual(photo.width / photo.height, pixels.width / pixels.height, accuracy: 0.001)
            XCTAssertLessThanOrEqual(photo.width, 361.001)
            XCTAssertLessThanOrEqual(photo.height, 520.001)
            XCTAssertGreaterThanOrEqual(card.height, 160)
            XCTAssertGreaterThanOrEqual(card.width, photo.width)
        }
        XCTAssertEqual(CardLayout.photo(CGSize(width: 90, height: 60), in: area), CGSize(width: 90, height: 60), "a tiny picture is not blown up")
        XCTAssertEqual(CardLayout.whole(CGSize(width: 90, height: 60), in: area).width, 361, accuracy: 0.001)
        XCTAssertGreaterThan(CardLayout.card(.zero, in: area).height, 0)
    }

    // MARK: Deck

    func testOnlyTheOneInFrontIsDecided() {
        var deck = TidyDeck(ahead: ["a", "b", "c"])
        XCTAssertTrue(deck.decide("a"))
        XCTAssertFalse(deck.decide("a"), "a second tap finds another photo in front")
        XCTAssertFalse(deck.decide("c"))
        XCTAssertEqual(deck.current, "b")
        XCTAssertEqual(deck.undo(), "a")
        XCTAssertEqual(deck.current, "a")
        XCTAssertNil(deck.undo())
    }

    func testPhotosDeletedElsewhereLeaveTheDeckInPlace() {
        var deck = TidyDeck(done: ["a", "b", "c"], ahead: ["d", "e", "f"])
        deck.remove(["b", "e"])
        XCTAssertEqual(deck.current, "d")
        XCTAssertEqual(Array(deck.done), ["a", "c"])
        XCTAssertEqual(deck.undo(), "c", "undoing never brings back a photo that no longer exists")
        deck.remove(["c"])
        XCTAssertEqual(deck.current, "d")
    }

    func testNewPhotosNeverGoUnderTheFinger() {
        var deck = TidyDeck(done: ["a"], ahead: ["b", "c", "d", "e"])
        deck.add(["x", "c"])
        XCTAssertEqual(Array(deck.ahead), ["b", "c", "d", "x", "e"])
        var last = TidyDeck(done: ["a"], ahead: [])
        last.add(["x"])
        XCTAssertEqual(last.current, "x")
    }

    func testAnOldPhotoComesBackAndTheOthersStayDecided() {
        var deck = TidyDeck(done: ["a", "b", "c"], ahead: ["d"])
        XCTAssertTrue(deck.comeBack(to: "a"))
        XCTAssertEqual(deck.current, "a")
        XCTAssertEqual(Array(deck.done), ["b", "c"])
        XCTAssertEqual(Array(deck.ahead), ["a", "d"])
        XCTAssertFalse(deck.comeBack(to: "d"))
        XCTAssertTrue(deck.skip("a"))
        XCTAssertEqual(deck.current, "d")
    }
}
