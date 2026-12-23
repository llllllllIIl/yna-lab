import UIKit
import XCTest
@testable import YNALab

final class FacePointsTests: XCTestCase {
    /// A face 400 wide in the middle of a photo 1000 × 1500.
    private func face(open: CGFloat = 0, roll: CGFloat = 0, yaw: Double? = 0) -> FacePoints {
        func eye(_ x: CGFloat) -> [CGPoint] { [CGPoint(x: x - 30, y: 600), CGPoint(x: x, y: 582), CGPoint(x: x + 30, y: 600), CGPoint(x: x, y: 618)] }
        let mouth: CGFloat = 800
        var points = FacePoints(
            box: CGRect(x: 300, y: 500, width: 400, height: 420),
            outerLips: [CGPoint(x: 430, y: mouth), CGPoint(x: 500, y: mouth - 18), CGPoint(x: 570, y: mouth), CGPoint(x: 500, y: mouth + 24)],
            innerLips: [CGPoint(x: 440, y: mouth), CGPoint(x: 500, y: mouth + 6 - open / 2), CGPoint(x: 560, y: mouth), CGPoint(x: 500, y: mouth + 6 + open / 2)],
            eyes: [eye(590), eye(410)],
            nose: [CGPoint(x: 500, y: 650), CGPoint(x: 500, y: 730)],
            contour: [CGPoint(x: 310, y: 650), CGPoint(x: 500, y: 910), CGPoint(x: 690, y: 650)],
            yaw: yaw)
        guard roll != 0 else { return points }
        let center = CGPoint(x: 500, y: 700)
        func turned(_ p: CGPoint) -> CGPoint {
            let x = p.x - center.x, y = p.y - center.y
            return CGPoint(x: center.x + x * cos(roll) - y * sin(roll), y: center.y + x * sin(roll) + y * cos(roll))
        }
        points.outerLips = points.outerLips.map(turned)
        points.innerLips = points.innerLips.map(turned)
        points.eyes = points.eyes.map { $0.map(turned) }
        points.nose = points.nose.map(turned)
        points.contour = points.contour.map(turned)
        return points
    }

    func testMeasures() throws {
        let points = face()
        let crop = points.crop(in: CGSize(width: 1000, height: 1500))
        XCTAssertEqual(crop.width, crop.height)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1000, height: 1500).contains(crop))
        let g = try XCTUnwrap(points.geometry(in: crop))
        XCTAssertEqual(g.mouthCenter.x * crop.width + crop.minX, 500, accuracy: 0.5)
        XCTAssertEqual(g.mouthCenter.y * crop.width + crop.minY, 800, accuracy: 0.5)
        XCTAssertEqual(g.mouthWidth * crop.width, 140, accuracy: 0.5)
        XCTAssertEqual((g.lipSag ?? 0) * crop.width, 6, accuracy: 0.5)
        XCTAssertEqual(g.chinY * crop.width + crop.minY, 910, accuracy: 0.5)
        XCTAssertEqual((g.noseY ?? 0) * crop.width + crop.minY, 730, accuracy: 0.5)
        XCTAssertLessThan(try XCTUnwrap(g.leftEye).x, try XCTUnwrap(g.rightEye).x)
        XCTAssertFalse(g.needsUpdate)
        XCTAssertNil(points.problem)
    }

    func testAnInclinedHeadHasTheSameMeasures() throws {
        let straight = face(), inclined = face(roll: 0.25)
        let square = CGRect(x: 0, y: 200, width: 1000, height: 1000)
        let a = try XCTUnwrap(straight.geometry(in: square)), b = try XCTUnwrap(inclined.geometry(in: square))
        XCTAssertEqual(b.roll ?? 0, 0.25, accuracy: 0.01)
        XCTAssertEqual(a.mouthWidth, b.mouthWidth, accuracy: 0.002)
        XCTAssertEqual(a.chinY - a.mouthCenter.y, b.chinY - b.mouthCenter.y, accuracy: 0.002)
        XCTAssertNil(inclined.problem)
    }

    func testPhotosThatSpeakBadly() {
        XCTAssertEqual(face(open: 50).problem, .mouthOpen)
        XCTAssertEqual(face(open: 50, roll: 0.3).problem, .mouthOpen)
        XCTAssertEqual(face(yaw: 0.7).problem, .turned)
        var small = face()
        small.box = CGRect(x: 0, y: 0, width: 90, height: 95)
        XCTAssertEqual(small.problem, .tooSmall)
        XCTAssertEqual(FacePoints(box: .zero, outerLips: []).problem, .noFace)
        XCTAssertFalse(FacePoints.Problem.tooSmall.isUsable)
        var forehead = face()
        forehead.outerLips = forehead.outerLips.map { CGPoint(x: $0.x, y: $0.y - 270) }
        XCTAssertEqual(forehead.problem, .noFace)
        var crumpled = face()
        crumpled.outerLips = crumpled.outerLips.map { CGPoint(x: 500 + ($0.x - 500) * 0.2, y: $0.y) }
        XCTAssertFalse(crumpled.isPlausible)
    }

    func testOnlyTwoGoodEyesBlink() throws {
        var points = face()
        points.eyes[0] = points.eyes[0].map { CGPoint(x: $0.x, y: 600 + ($0.y - 600) * 0.2) }
        let g = try XCTUnwrap(points.geometry(in: CGRect(x: 0, y: 200, width: 1000, height: 1000)))
        XCTAssertNil(g.leftEye)
        XCTAssertNil(g.rightEye)
    }
}

final class AvatarGeometryTests: XCTestCase {
    func testFilesOfVersionOneAreStillRead() throws {
        let old = #"{"mouthCenter":[0.5,0.66],"mouthWidth":0.2,"chinY":0.8,"jawWidth":0.4}"#
        let g = try JSONDecoder().decode(AvatarGeometry.self, from: Data(old.utf8))
        XCTAssertTrue(g.needsUpdate)
        XCTAssertEqual(g.mouthCenter.y, 0.66)
        XCTAssertEqual(g.light.count, 3)
    }

    func testTeethAreAsDarkAsThePhoto() {
        var dark = AvatarGeometry.drawn
        dark.skin = [0.2, 0.14, 0.11]
        XCTAssertLessThan(dark.light[0], 0.55)
        XCTAssertGreaterThan(AvatarGeometry.drawn.light[0], 0.9)
    }
}

final class LipLineTests: XCTestCase {
    /// The drawn portrait has a dark line between the lips: the measure must land on it even when it starts from a wrong place.
    func testFindsTheLineBetweenTheLips() throws {
        let picture = try XCTUnwrap(Face.drawn.image.cgImage)
        XCTAssertGreaterThan(picture.width, 500)
        let grid = try XCTUnwrap(PixelGrid(picture, side: 512))
        var guess = AvatarGeometry.drawn
        guess.mouthCenter.y += 0.012
        guess.lipSag = 0
        let line = try XCTUnwrap(grid.lipLine(near: guess))
        XCTAssertEqual(line.shift, -0.012, accuracy: 0.005)
        XCTAssertEqual(line.sag, AvatarGeometry.drawn.lipSag ?? 0, accuracy: 0.006)
        let skin = grid.skin(around: .drawn)
        XCTAssertGreaterThan(skin[0], skin[2])
    }
}

final class FaceMotionTests: XCTestCase {
    private func motion() -> FaceMotion { FaceMotion(random: { 0.5 }) }

    /// Runs the face at 60 frames a second.
    private func run(_ face: FaceMotion, from: Double, seconds: Double, level: (Double) -> Double) -> [FacePose] {
        stride(from: from, to: from + seconds, by: 1.0 / 60).map { face.pose(at: $0, level: level($0)) }
    }

    func testSilenceKeepsTheMouthShut() {
        XCTAssertTrue(run(motion(), from: 0, seconds: 10) { _ in 0.03 }.allSatisfy { $0.opening == 0 })
    }

    func testTheMouthFollowsTheVoice() {
        let face = motion()
        let loud = run(face, from: 0, seconds: 0.25) { _ in 1 }
        XCTAssertGreaterThan(loud[8].opening, 0.4)
        XCTAssertLessThanOrEqual(loud.map(\.opening).max() ?? 1, FaceMotion.widest)
        let silence = run(face, from: 0.25, seconds: 0.6) { _ in 0 }
        XCTAssertEqual(silence.last?.opening, 0)
        // It never jumps: at most a third of the way in one frame.
        XCTAssertLessThan(zip(loud, loud.dropFirst()).map { abs($0.opening - $1.opening) }.max() ?? 1, 0.25)
    }

    func testBlinksAreShortAndRegular() {
        let poses = run(motion(), from: 100, seconds: 20) { _ in 0 }
        let closed = poses.filter { $0.lids > 0 }.count
        XCTAssertGreaterThan(poses.map(\.lids).max() ?? 0, 0.8)
        XCTAssertGreaterThan(closed, 20)
        XCTAssertLessThan(closed, 90)
    }

    func testReduceMotionKeepsTheHeadStill() {
        let pose = motion().pose(at: 12, level: 0.5, isStill: true)
        XCTAssertEqual(pose.tilt, 0)
        XCTAssertEqual(pose.breath, 0)
    }
}

final class VoiceTrailTests: XCTestCase {
    func testTheVoiceClimbsFromTheBottom() {
        let trail = VoiceTrail()
        _ = trail.heights(at: 0, level: 0)
        var heights = [Double]()
        for frame in 1...12 { heights = trail.heights(at: Double(frame) / 60, level: 1) }
        XCTAssertGreaterThan(heights[60], 0.9)
        XCTAssertEqual(heights[20], 0)
        for frame in 13...50 { heights = trail.heights(at: Double(frame) / 60, level: 0) }
        XCTAssertLessThan(heights[60], heights[20])
    }

    func testItIsTheSameAtHalfTheFrames() {
        let quick = VoiceTrail(), slow = VoiceTrail()
        var a = [Double](), b = [Double]()
        for frame in 0...60 { a = quick.heights(at: Double(frame) / 60, level: 0.8) }
        for frame in 0...30 { b = slow.heights(at: Double(frame) / 30, level: 0.8) }
        XCTAssertEqual(a[60], b[60], accuracy: 0.02)
    }

    func testTheRingIsNotFlat() {
        XCTAssertTrue(VoiceTrail.grain.allSatisfy { (0.6...1).contains($0) })
        XCTAssertGreaterThan(Set(VoiceTrail.grain.map { Int($0 * 100) }).count, 15)
        XCTAssertLessThan(VoiceTrail.reach(0), VoiceTrail.reach(60))
    }
}

final class FaceFinderTests: XCTestCase {
    private var sample: CGImage? {
        let path = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Demo/media/content/volto-foto.jpg").standardizedFileURL.path
        return UIImage(contentsOfFile: path)?.cgImage
    }

    func testFindsTheSampleFace() throws {
        let photo = try XCTUnwrap(sample)
        guard let g = FaceFinder.measure(photo) else { throw XCTSkip("Vision does not work in this simulator") }
        XCTAssertEqual(g.mouthCenter.x, 0.51, accuracy: 0.05)
        XCTAssertEqual(g.mouthCenter.y, 0.63, accuracy: 0.05)
    }

    func testAPictureWithoutAFace() {
        let empty = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { UIColor.gray.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
        guard let picture = empty.cgImage else { return XCTFail("no picture") }
        guard case .failure(let error) = FaceFinder.prepare(picture) else { return XCTFail("a face in nothing") }
        XCTAssertEqual(error.problem, .noFace)
    }
}
