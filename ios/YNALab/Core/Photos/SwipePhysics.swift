import CoreGraphics
import Foundation

/// Where a card is being pulled.
enum SwipeSide: Equatable, Sendable { case none, left, right, up }

/// How the swipe feels, as plain functions: no views, no clocks, no photos.
/// Points are measured from the centre of the card at rest. A card turns around `anchor`, a point of its own, and is then moved by `offset`.
enum SwipePhysics {
    /// How far up a photo goes to become a favourite.
    static let upThreshold: CGFloat = 120
    static let maxTilt = 12 * Double.pi / 180
    /// How far a card that cannot be decided lets itself be pulled.
    static let lockedLimit: CGFloat = 90

    static func threshold(screenWidth: CGFloat) -> CGFloat { min(130, max(96, screenWidth * 0.30)) }

    /// How far the finger would still travel after letting go.
    static func projected(_ velocity: CGFloat) -> CGFloat { velocity * 0.099 }

    static func isUpward(_ o: CGPoint) -> Bool { o.y < 0 && -o.y > 1.2 * abs(o.x) }

    /// How near the threshold is, 1 when it is reached.
    static func pull(_ o: CGPoint, threshold: CGFloat) -> (side: SwipeSide, amount: Double) {
        if isUpward(o) { return (.up, Double(min(1, -o.y / upThreshold))) }
        guard o.x != 0 else { return (.none, 0) }
        return (o.x > 0 ? .right : .left, Double(min(1, abs(o.x) / threshold)))
    }

    /// What letting go does; `.none` brings the card back. `armed` is what the card is showing: with a still finger the user gets what they see.
    static func outcome(offset o: CGPoint, velocity v: CGPoint, armed: SwipeSide, threshold: CGFloat) -> SwipeSide {
        if isUpward(o) {
            guard -o.y >= 12, v.y <= 150 else { return .none }
            return armed == .up || o.y + projected(v.y) <= -upThreshold ? .up : .none
        }
        guard abs(o.x) >= 12 else { return .none }
        if v.x * o.x < 0, abs(v.x) > 150 { return .none }
        if armed == .left || armed == .right { return armed }
        let end = o.x + projected(v.x)
        guard end * o.x > 0, abs(end) >= threshold else { return .none }
        return end > 0 ? .right : .left
    }

    /// Held above the middle the card leans with the drag, below the middle against it, like a real one.
    static func lever(grabY: CGFloat, cardHeight: CGFloat) -> Double {
        let raw = min(1, max(-1, Double(-grabY / max(1, cardHeight * 0.25))))
        return abs(raw) < 0.6 ? (grabY > 0 ? -0.6 : 0.6) : raw
    }

    static func tilt(dx: CGFloat, lever: Double, screenWidth: CGFloat) -> Double {
        maxTilt * min(1, max(-1, Double(dx / (screenWidth * 0.9)))) * lever
    }

    static func rubberBand(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let pulled = (1 - 1 / (abs(x) * 0.55 / limit + 1)) * limit
        return x < 0 ? -pulled : pulled
    }

    /// How far the finger is when a card that cannot be decided is seen at `x`.
    static func unbanded(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let seen = min(abs(x), limit * 0.99)
        let pulled = limit / 0.55 * (1 / (1 - seen / limit) - 1)
        return x < 0 ? -pulled : pulled
    }

    /// How far sideways a card must go to be entirely off the screen, light included.
    static func offscreenX(angle: Double, card: CGSize, screenWidth: CGFloat) -> CGFloat {
        screenWidth / 2 + card.width / 2 * CGFloat(abs(cos(angle))) + card.height / 2 * CGFloat(abs(sin(angle))) + 44
    }

    static func rotated(_ p: CGPoint, by angle: Double) -> CGPoint {
        let c = CGFloat(cos(angle)), s = CGFloat(sin(angle))
        return CGPoint(x: c * p.x - s * p.y, y: s * p.x + c * p.y)
    }

    /// The point of the card that is under a point of the screen.
    static func cardPoint(at q: CGPoint, offset o: CGPoint, anchor a: CGPoint, angle: Double) -> CGPoint {
        let r = rotated(CGPoint(x: q.x - o.x - a.x, y: q.y - o.y - a.y), by: -angle)
        return CGPoint(x: a.x + r.x, y: a.y + r.y)
    }

    /// The offset that leaves a leaning card exactly where it is when it begins to turn around another point.
    static func reanchored(offset o: CGPoint, from a: CGPoint, to b: CGPoint, angle: Double) -> CGPoint {
        let r = rotated(CGPoint(x: a.x - b.x, y: a.y - b.y), by: angle)
        return CGPoint(x: o.x + a.x - b.x - r.x, y: o.y + a.y - b.y - r.y)
    }
}

/// One number moved by a spring. `advance` is the exact solution, so the speed of the screen does not change the movement.
struct SpringValue: Equatable {
    struct Shape: Equatable {
        var response: Double
        var damping: Double

        static let back = Shape(response: 0.38, damping: 0.78)
        static let undo = Shape(response: 0.42, damping: 0.82)
        static let rise = Shape(response: 0.30, damping: 0.86)
        static let tilt = Shape(response: 0.12, damping: 0.95)
    }

    var value: Double
    var velocity: Double = 0

    mutating func advance(to target: Double, _ shape: Shape, dt: Double) {
        let w = 2 * Double.pi / shape.response
        let z = min(shape.damping, 0.999)
        let wd = w * (1 - z * z).squareRoot()
        let d = value - target
        let b = (velocity + z * w * d) / wd
        let e = exp(-z * w * dt), c = cos(wd * dt), s = sin(wd * dt)
        value = target + e * (d * c + b * s)
        velocity = e * ((b * wd - z * w * d) * c - (d * wd + z * w * b) * s)
    }

    /// Stops on the target when the difference can no longer be seen. True when at rest.
    mutating func settle(at target: Double, within distance: Double, speed: Double) -> Bool {
        guard abs(value - target) < distance, abs(velocity) < speed else { return false }
        value = target
        velocity = 0
        return true
    }
}

/// Which side is past its threshold. `update` says true only in the instant it changes: that is when the phone taps.
struct ThresholdLatch: Equatable {
    private(set) var side: SwipeSide = .none

    mutating func update(_ o: CGPoint, threshold: CGFloat) -> Bool {
        let margin: CGFloat = 10
        let next: SwipeSide
        if SwipePhysics.isUpward(o) {
            next = -o.y >= SwipePhysics.upThreshold - (side == .up ? margin : 0) ? .up : .none
        } else if abs(o.x) >= threshold - (side == .left || side == .right ? margin : 0) {
            next = o.x > 0 ? .right : .left
        } else {
            next = .none
        }
        defer { side = next }
        return next != side
    }
}
