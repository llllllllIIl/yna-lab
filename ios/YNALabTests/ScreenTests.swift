import XCTest
@testable import YNALab

final class TouchMapperTests: XCTestCase {
    func testLetterboxedPicture() {
        // 1920×1080 picture in a 400×400 view: 400×225 band in the middle (y 87.5…312.5).
        let size = CGSize(width: 400, height: 400), img = CGSize(width: 1920, height: 1080)
        XCTAssertNil(TouchMapper.normalized(point: CGPoint(x: 200, y: 50), container: size, imageSize: img))
        let p = TouchMapper.normalized(point: CGPoint(x: 200, y: 200), container: size, imageSize: img)!
        XCTAssertEqual(p.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(p.y, 0.5, accuracy: 0.001)
    }

    func testZoomedCentre() {
        let size = CGSize(width: 400, height: 225), img = CGSize(width: 1920, height: 1080)
        let p = TouchMapper.normalized(point: CGPoint(x: 300, y: 112.5), container: size, imageSize: img, zoom: 2)!
        XCTAssertEqual(p.x, 0.625, accuracy: 0.001)
    }
}

final class TrackpadMathTests: XCTestCase {
    func testSlowMoveFollowsTheFinger() {
        let d = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 2, height: 0), pixelsPerPoint: 3, rotated: false, sensitivity: 1)
        XCTAssertGreaterThan(d.dx, 5)
        XCTAssertEqual(d.dy, 0)
    }

    func testRotatedPictureSwapsAxes() {
        // Picture turned 90° clockwise: moving the finger down moves the cursor right.
        let d = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 0, height: 4), pixelsPerPoint: 1, rotated: true, sensitivity: 1)
        XCTAssertGreaterThan(d.dx, 0)
        XCTAssertEqual(d.dy, 0)
    }

    func testFastMoveAccelerates() {
        let slow = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 2, height: 0), pixelsPerPoint: 1, rotated: false, sensitivity: 1)
        let fast = TrackpadMath.cursorDelta(fingerDelta: CGSize(width: 40, height: 0), pixelsPerPoint: 1, rotated: false, sensitivity: 1)
        XCTAssertGreaterThan(Double(fast.dx) / 40, Double(slow.dx) / 2)
    }
}
