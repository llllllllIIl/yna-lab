import XCTest
@testable import YNALab

final class ScreenLogicTests: XCTestCase {
    // MARK: Pointer and wheel

    func testSameSpeedSameDistanceAtEveryRefreshRate() {
        let slow = PointerMotion.delta(CGSize(width: 6, height: 0), time: 1 / 60, scale: 0.3)
        let half = PointerMotion.delta(CGSize(width: 3, height: 0), time: 1 / 120, scale: 0.3)
        XCTAssertEqual(slow.width, half.width * 2, accuracy: 0.001)
    }

    func testFastFingersGoFurther() {
        func pixelsPerPoint(_ points: CGFloat) -> CGFloat { PointerMotion.delta(CGSize(width: points, height: 0), time: 1 / 60, scale: 0.3).width / points }
        XCTAssertLessThan(pixelsPerPoint(0.5), 2)
        XCTAssertGreaterThan(pixelsPerPoint(30), 8)
    }

    func testWheelKeepsTheFractions() {
        var wheel = WheelMotion()
        var total = 0
        for _ in 0..<100 { total += wheel.units(CGSize(width: 0, height: 0.1)).dy }
        XCTAssertEqual(total, 40, accuracy: 1)
        XCTAssertEqual(wheel.units(CGSize(width: -30, height: 0)).dx, 120)
    }

    func testTheRunSlowsDownAndEnds() {
        var wheel = WheelMotion()
        wheel.run(CGSize(width: 0, height: 900))
        var far: CGFloat = 0, frames = 0
        while wheel.isRunning, frames < 1000 {
            far += wheel.step(1 / 60).height
            frames += 1
        }
        XCTAssertEqual(far, 280, accuracy: 25)
        XCTAssertLessThan(frames, 120)
        wheel.run(CGSize(width: 0, height: 60))
        XCTAssertFalse(wheel.isRunning)
    }

    // MARK: Viewport

    private func viewport() -> Viewport {
        var view = Viewport()
        view.resize(to: CGSize(width: 562, height: 316))
        view.show(CGSize(width: 1920, height: 1080))
        return view
    }

    func testPinchKeepsThePixelUnderTheFingers() {
        var view = viewport()
        let place = CGPoint(x: 400, y: 200)
        let pixel = view.pixel(at: place)
        view.pinch(2.5, around: place)
        XCTAssertEqual(view.point(of: pixel).x, place.x, accuracy: 0.01)
        XCTAssertEqual(view.point(of: pixel).y, place.y, accuracy: 0.01)
        view.pinch(100, around: place)
        XCTAssertEqual(view.scale, Viewport.largestScale, accuracy: 0.001)
        view.pinch(0.0001, around: place)
        XCTAssertEqual(view.zoom, 1)
        XCTAssertEqual(view.center, CGPoint(x: 960, y: 540))
    }

    func testTheEnlargedPictureFollowsThePointer() {
        var view = viewport()
        view.pinch(3, around: CGPoint(x: 281, y: 158))
        view.follow(CGPoint(x: 1900, y: 540))
        let place = view.point(of: CGPoint(x: 1900, y: 540))
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 562, height: 316).contains(place))
        XCTAssertGreaterThanOrEqual(view.frame.maxX, 562 - 0.01)
    }

    func testTheKeyboardCutsThePictureWithoutShrinkingIt() {
        var view = viewport()
        let scale = view.scale
        view.resize(to: CGSize(width: 562, height: 120))
        XCTAssertEqual(view.scale, scale, accuracy: 0.0001)
        view.follow(CGPoint(x: 960, y: 1070))
        XCTAssertLessThan(view.point(of: CGPoint(x: 960, y: 1070)).y, 120)
        view.resize(to: CGSize(width: 562, height: 316))
        XCTAssertEqual(view.zoom, 1, accuracy: 0.0001)
        XCTAssertEqual(view.center.y, 540, accuracy: 0.01)
    }

    // MARK: Typing

    func testDiffsOfTheField() {
        func edit(_ old: String, _ new: String) -> String { let e = TypingDiff.edit(from: old, to: new); return "\(e.erase)|\(e.text)" }
        XCTAssertEqual(edit("", "ciao"), "0|ciao")
        XCTAssertEqual(edit("perche", "perché "), "1|é ")
        XCTAssertEqual(edit("apri il fail", "apri il file adesso"), "3|ile adesso")
        XCTAssertEqual(edit("ciao", ""), "4|")
        XCTAssertEqual(edit("ciao", "ciao"), "0|")
    }

    func testModifiers() {
        var keys = Modifiers()
        keys.tap(.shift, at: 1)
        keys.tap(.ctrl, at: 2)
        XCTAssertEqual(keys.combine("left"), "ctrl+shift+left")
        XCTAssertFalse(keys.isActive)
        keys.tap(.ctrl, at: 3)
        keys.tap(.ctrl, at: 3.2)
        XCTAssertEqual(keys.state(.ctrl), .locked)
        XCTAssertEqual(keys.combine("c"), "ctrl+c")
        XCTAssertEqual(keys.state(.ctrl), .locked)
        keys.tap(.ctrl, at: 5)
        XCTAssertEqual(keys.state(.ctrl), .off)
        keys.tap(.win, at: 6)
        keys.tap(.win, at: 8)
        XCTAssertFalse(keys.isActive)
        XCTAssertEqual(Modifiers.name(of: "C"), "c")
        XCTAssertNil(Modifiers.name(of: "è"))
    }

    // MARK: Messages

    func testMessagesAsTheContractWantsThem() throws {
        func fields(_ input: ScreenInput) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: BridgeJSON.encoder.encode(input)) as? NSDictionary)
        }
        XCTAssertEqual(try fields(.move(x: 0.42, y: 0.5)), ["type": "move", "x": 0.42, "y": 0.5])
        XCTAssertEqual(try fields(.button(.left, down: true)), ["type": "button", "button": "left", "down": true])
        XCTAssertEqual(try fields(.wheel(dx: 0, dy: -34)), ["type": "wheel", "dx": 0, "dy": -34])
        XCTAssertEqual(try fields(.text("ciao", erase: 2)), ["type": "text", "erase": 2, "text": "ciao"])
        XCTAssertEqual(try fields(.key("ctrl+shift+left")), ["type": "key", "key": "ctrl+shift+left", "count": 1])
        XCTAssertEqual(try fields(.ack(41)), ["type": "ack", "seq": 41])
        XCTAssertEqual(try fields(.refresh), ["type": "refresh"])
    }

    func testPositionsDoNotQueueUp() {
        var box = Outbox()
        box.add(.move(x: 0.1, y: 0))
        box.add(.ack(1))
        box.add(.move(x: 0.2, y: 0))
        box.add(.button(.left, down: true))
        box.add(.move(x: 0.3, y: 0))
        box.add(.move(x: 0.4, y: 0))
        box.add(.wheel(dx: 0, dy: 10))
        box.add(.wheel(dx: 1, dy: 5))
        XCTAssertEqual(box.waiting, [.move(x: 0.2, y: 0), .ack(1), .button(.left, down: true), .move(x: 0.4, y: 0), .wheel(dx: 1, dy: 15)])
        XCTAssertEqual(box.next(), .move(x: 0.2, y: 0))
    }

    func testPingsDoNotPileUp() {
        var box = Outbox()
        box.add(.ping(1))
        box.add(.move(x: 0.1, y: 0))
        box.add(.ping(2))
        XCTAssertEqual(box.waiting, [.ping(1), .move(x: 0.1, y: 0)])
        _ = box.next()
        box.add(.ping(3))
        XCTAssertEqual(box.waiting, [.move(x: 0.1, y: 0), .ping(3)])
    }

    func testPointerShapes() throws {
        func shape(_ hotX: Int, _ hotY: Int, _ isSolid: (Int, Int) -> Bool) throws -> PointerShape {
            var pixels = Data()
            for y in 0..<32 { for x in 0..<32 { pixels.append(contentsOf: [255, 255, 255, isSolid(x, y) ? 255 : 0]) } }
            let json = #"{"type":"cursorShape","id":1,"w":32,"h":32,"hotX":\#(hotX),"hotY":\#(hotY),"rgba":"\#(pixels.base64EncodedString())"}"#
            return try XCTUnwrap(PointerShape(try BridgeJSON.decoder.decode(ScreenNews.self, from: Data(json.utf8))))
        }
        XCTAssertEqual(try shape(0, 0) { x, y in y < 19 && x < 12 }.look, .arrow)
        XCTAssertEqual(try shape(15, 16) { x, y in (12...18).contains(x) && (8...25).contains(y) }.look, .bar)
        XCTAssertEqual(try shape(16, 16) { x, y in (5...27).contains(x) && (5...27).contains(y) }.look, .other)
        XCTAssertNotNil(try shape(16, 16) { _, _ in true }.image)
    }

    // MARK: Layout

    func testLandscapeAsInTheDesign() {
        let layout = ScreenLayout(size: CGSize(width: 852, height: 393), bottom: 21, side: 59)
        XCTAssertEqual(layout.picture, CGRect(x: 59, y: 0, width: 561, height: 316))
        XCTAssertEqual(layout.row, CGRect(x: 59, y: 327, width: 734, height: 44))
        XCTAssertEqual(layout.key(.hide), CGRect(x: 632, y: 14, width: 76, height: 44))
        XCTAssertEqual(layout.key(.scroll), CGRect(x: 632, y: 201, width: 76, height: 115))
        XCTAssertEqual(layout.key(.rotate)?.maxY, 316)
    }

    func testMirroredLandscapeKeepsTheKeysAwayFromTheIsland() throws {
        let layout = ScreenLayout(size: CGSize(width: 852, height: 393), bottom: 21, side: 59, isMirrored: true)
        XCTAssertEqual(try XCTUnwrap(layout.key(.close)).maxX, 220)
        XCTAssertEqual(layout.picture.maxX, 793)
    }

    func testUprightAsInTheDesign() {
        let layout = ScreenLayout(size: CGSize(width: 393, height: 852), top: 59, bottom: 34)
        XCTAssertEqual(layout.picture, CGRect(x: 0, y: 110, width: 393, height: 221))
        XCTAssertEqual(layout.pad, CGRect(x: 20, y: 345, width: 353, height: 289))
        XCTAssertEqual(layout.modes?.minY, 648)
        XCTAssertEqual(layout.keys.minY, 718)
        XCTAssertEqual(layout.row.minY, 774)
    }

    func testNothingOverlapsOnAnyPhone() {
        for (size, top, bottom, side) in [(CGSize(width: 375, height: 667), 20.0, 0.0, 0.0), (CGSize(width: 402, height: 874), 62, 34, 62),
                                          (CGSize(width: 440, height: 956), 62, 34, 62)] {
            for keyboard in [0.0, 260, 336] {
                let layout = ScreenLayout(size: size, top: top, bottom: bottom, keyboard: keyboard)
                var parts = [layout.header, layout.picture] + [layout.pad, layout.modes].compactMap(\.self) + [layout.keys, layout.row]
                XCTAssertTrue(zip(parts, parts.dropFirst()).allSatisfy { $0.maxY <= $1.minY }, "\(size) \(keyboard)")
                XCTAssertLessThanOrEqual(layout.row.maxY, size.height - max(keyboard, bottom))

                let wide = ScreenLayout(size: CGSize(width: size.height, height: size.width), bottom: bottom > 0 ? 21 : 0, side: side, keyboard: keyboard == 0 ? 0 : 210)
                parts = [wide.picture] + ScreenLayout.Key.allCases.compactMap(wide.key)
                for (i, a) in parts.enumerated() {
                    XCTAssertLessThan(a.maxY, wide.row.minY, "\(size) \(keyboard)")
                    for b in parts.dropFirst(i + 1) { XCTAssertFalse(a.intersects(b), "\(size) \(keyboard) \(a) \(b)") }
                }
            }
        }
    }
}
