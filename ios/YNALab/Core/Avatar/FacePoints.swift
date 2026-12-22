import CoreGraphics
import Foundation

/// The outline of a face found in a photo, in pixels (origin top-left).
struct FacePoints: Equatable, Sendable {
    var box: CGRect
    var outerLips: [CGPoint]
    var innerLips: [CGPoint] = []
    var eyes: [[CGPoint]] = []
    var nose: [CGPoint] = []
    var contour: [CGPoint] = []
    /// How much the head is turned to a side, in radians; nil when it is not known.
    var yaw: Double?

    /// Why a photo would speak badly.
    enum Problem: Equatable, Sendable {
        case noFace, tooSmall, turned, mouthOpen

        /// With these two the photo can still be used, without moving the mouth.
        var isUsable: Bool { self == .turned || self == .mouthOpen }
    }

    var problem: Problem? {
        if outerLips.count < 4 { return .noFace }
        if box.width < 140 { return .tooSmall }
        if !isPlausible { return .noFace }
        if abs(yaw ?? 0) > 0.44 || isTurned { return .turned }
        if mouthOpening > 0.16 { return .mouthOpen }
        return nil
    }

    /// Sunglasses, a hand or a drawing can give points that do not make a face: better no face than a mouth on the forehead.
    var isPlausible: Bool {
        guard let mouth = Self.center(outerLips), let left = outerLips.map(\.x).min(), let right = outerLips.map(\.x).max() else { return false }
        let width = (right - left) / box.width
        guard (0.15...0.85).contains(width), box.insetBy(dx: -box.width * 0.1, dy: -box.height * 0.1).contains(mouth) else { return false }
        guard let eyes = eyeCenters else { return true }
        let distance = hypot(eyes.right.x - eyes.left.x, eyes.right.y - eyes.left.y) / box.width
        return (0.2...0.8).contains(distance) && mouth.y > (eyes.left.y + eyes.right.y) / 2 + box.height * 0.1
    }

    /// The square of the photo to keep: the whole head, with a little air above the hair.
    func crop(in size: CGSize) -> CGRect {
        let side = min(max(box.width, box.height) * 1.9, size.width, size.height)
        let x = box.midX - side / 2, y = box.midY - box.height * 0.06 - side / 2
        return CGRect(x: min(max(0, x), size.width - side), y: min(max(0, y), size.height - side), width: side, height: side)
    }

    /// The measures the talking face needs, inside that square.
    func geometry(in crop: CGRect) -> AvatarGeometry? {
        guard outerLips.count >= 4, crop.width > 0 else { return nil }
        let side = crop.width
        let roll = self.roll
        let across = CGPoint(x: cos(roll), y: sin(roll)), down = CGPoint(x: -sin(roll), y: cos(roll))
        func along(_ p: CGPoint, _ axis: CGPoint, from o: CGPoint) -> CGFloat { (p.x - o.x) * axis.x + (p.y - o.y) * axis.y }
        func ends(_ points: [CGPoint]) -> (CGPoint, CGPoint)? {
            guard let a = points.min(by: { along($0, across, from: .zero) < along($1, across, from: .zero) }),
                  let b = points.max(by: { along($0, across, from: .zero) < along($1, across, from: .zero) }) else { return nil }
            return (a, b)
        }

        let lips = innerLips.count >= 4 ? innerLips : outerLips
        guard let (left, right) = ends(lips), let (outerLeft, outerRight) = ends(outerLips) else { return nil }
        let mouth = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        let width = along(outerRight, across, from: outerLeft)
        let middle = lips.filter { abs(along($0, across, from: mouth)) < width * 0.22 }.map { along($0, down, from: mouth) }
        let sag = middle.isEmpty ? 0 : middle.reduce(0, +) / CGFloat(middle.count)

        let chin = contour.map { along($0, down, from: mouth) }.max() ?? (box.maxY - mouth.y)
        let bottomOfNose = nose.map { -along($0, down, from: mouth) }.filter { $0 > 0 }.min() ?? chin * 0.6

        var measured = AvatarGeometry(
            mouthCenter: CGPoint(x: (mouth.x - crop.minX) / side, y: (mouth.y - crop.minY) / side),
            mouthWidth: width / side,
            chinY: (mouth.y + max(chin, width * 0.45) - crop.minY) / side,
            jawWidth: box.width * 0.8 / side)
        measured.version = AvatarGeometry.currentVersion
        measured.roll = roll
        measured.lipSag = min(0.25, max(-0.25, sag / max(1, width))) * width / side
        measured.noseY = (mouth.y - max(bottomOfNose, width * 0.2) - crop.minY) / side

        let found = eyes.compactMap { points -> AvatarGeometry.Eye? in
            guard points.count >= 4, let (a, b) = ends(points) else { return nil }
            let center = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let heights = points.map { along($0, down, from: center) }
            return AvatarGeometry.Eye(x: (center.x - crop.minX) / side, y: (center.y - crop.minY) / side,
                                      halfWidth: along(b, across, from: a) / 2 / side,
                                      above: max(0.006, -(heights.min() ?? 0) / side), below: max(0.006, (heights.max() ?? 0) / side))
        }
        if found.count == 2, Self.areAlike(found[0], found[1]) {
            let ordered = found.sorted { $0.x < $1.x }
            measured.leftEye = ordered[0]
            measured.rightEye = ordered[1]
        }
        return measured
    }

    /// Glasses, hair or a wink confuse the measure of an eye: then neither of them blinks.
    private static func areAlike(_ a: AvatarGeometry.Eye, _ b: AvatarGeometry.Eye) -> Bool {
        let heights = (a.above + a.below, b.above + b.below)
        return max(heights.0, heights.1) < 2 * min(heights.0, heights.1)
            && max(a.halfWidth, b.halfWidth) < 1.8 * min(a.halfWidth, b.halfWidth)
    }

    private static func center(_ points: [CGPoint]) -> CGPoint? {
        guard !points.isEmpty else { return nil }
        let n = CGFloat(points.count)
        return CGPoint(x: points.map(\.x).reduce(0, +) / n, y: points.map(\.y).reduce(0, +) / n)
    }

    private var eyeCenters: (left: CGPoint, right: CGPoint)? {
        let centers = eyes.compactMap(Self.center).sorted { $0.x < $1.x }
        return centers.count == 2 ? (centers[0], centers[1]) : nil
    }

    private var roll: CGFloat {
        guard let (left, right) = eyeCenters, right.x > left.x else { return 0 }
        return min(0.5, max(-0.5, atan2(right.y - left.y, right.x - left.x)))
    }

    /// Without the angle: in a face seen from the side the mouth is much nearer to one of the eyes.
    private var isTurned: Bool {
        guard yaw == nil, let (left, right) = eyeCenters, let mouth = Self.center(outerLips), right.x > left.x else { return false }
        let place = (mouth.x - left.x) / (right.x - left.x)
        return place < 0.15 || place > 0.85
    }

    /// Height of the opening between the lips compared with their width.
    private var mouthOpening: CGFloat {
        guard innerLips.count >= 4, let middle = Self.center(innerLips) else { return 0 }
        let c = cos(roll), n = sin(roll)
        let points = innerLips.map { p in
            let x = p.x - middle.x, y = p.y - middle.y
            return CGPoint(x: x * c + y * n, y: y * c - x * n)
        }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(), right > left else { return 0 }
        let heights = points.filter { abs($0.x - (left + right) / 2) < (right - left) * 0.3 }.map(\.y)
        guard let top = heights.min(), let bottom = heights.max() else { return 0 }
        return (bottom - top) / (right - left)
    }
}
