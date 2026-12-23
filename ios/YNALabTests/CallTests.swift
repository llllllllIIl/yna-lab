import XCTest
@testable import YNALab

final class AvatarGeometryTests: XCTestCase {
    func testMouthInsideSquareCrop() {
        // 1000×1500 portrait, face box in the middle (Vision: normalized, origin bottom-left).
        let face = CGRect(x: 0.3, y: 0.4, width: 0.4, height: 0.3)
        let lips = [CGPoint(x: 0.35, y: 0.25), CGPoint(x: 0.65, y: 0.25), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.5, y: 0.3)]
        let (crop, g) = AvatarGeometry.compute(imageSize: CGSize(width: 1000, height: 1500), faceBox: face, lips: lips)!

        XCTAssertEqual(crop.width, crop.height, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(crop.minX, 0)
        XCTAssertLessThanOrEqual(crop.maxY, 1500)
        XCTAssertEqual(g.mouthCenter.x, 0.5, accuracy: 0.05)
        XCTAssertGreaterThan(g.mouthCenter.y, 0.5)   // mouth is below the middle of the crop
        XCTAssertGreaterThan(g.chinY, g.mouthCenter.y)
        XCTAssertGreaterThan(g.mouthWidth, 0)
    }
}
