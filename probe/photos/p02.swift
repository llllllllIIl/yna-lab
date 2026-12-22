// SwipePhysics.swift
import CoreGraphics
import Foundation

/// How the swipe feels, as plain functions: no views, no clocks, no PhotoKit.
enum SwipePhysics {
    struct Metrics: Equatable {
        var card: CGSize
        var container: CGSize
        var side: CGFloat { min(130, max(96, card.width * 0.30)) }
        var up: CGFloat { card.height * 0.22 }
    }
    enum Outcome: Equatable { case back, trash, keep, favorite }

    static let maxTilt: Double = 12 * Double.pi / 180

    /// How far the finger would still travel after the release.
    static func projected(_ velocity: CGFloat) -> CGFloat { velocity / 1000 * 0.99 / (1 - 0.99) }

    /// `armed` is what the stamps are showing: a release at rest must do what the user sees.
    static func outcome(offset o: CGPoint, velocity v: CGPoint, armed: ThresholdLatch.Side, metrics m: Metrics) -> Outcome {
        if o.y < 0, -o.y > 1.2 * abs(o.x) {
            if v.y > 150 { return .back }
            return armed == .up || o.y + projected(v.y) <= -m.up ? .favorite : .back
        }
        guard abs(o.x) >= 12 else { return .back }
        if v.x * o.x < 0, abs(v.x) > 150 { return .back }
        if armed == .right { return .keep }
        if armed == .left { return .trash }
        let end = o.x + projected(v.x)
        guard end * o.x > 0, abs(end) >= m.side else { return .back }
        return end > 0 ? .keep : .trash
    }

    /// Grabbed above the middle the card tilts with the drag, below the middle against it.
    static func lever(grabY: CGFloat, metrics m: Metrics) -> Double {
        let raw = min(1, max(-1, Double(-grabY / (m.card.height * 0.35))))
        return abs(raw) < 0.35 ? (grabY > 0 ? -0.35 : 0.35) : raw
    }
    static func tilt(dx: CGFloat, lever: Double, metrics m: Metrics) -> Double {
        maxTilt * min(1, max(-1, Double(dx / (m.card.width * 0.9)))) * lever
    }

    static func rubberBand(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let pulled = (1 - 1 / (abs(x) * 0.55 / limit + 1)) * limit
        return x < 0 ? -pulled : pulled
    }

    static func offscreenX(angle: Double, metrics m: Metrics) -> CGFloat {
        m.container.width / 2 + m.card.width / 2 * CGFloat(abs(cos(angle))) + m.card.height / 2 * CGFloat(abs(sin(angle))) + 24
    }

    // Geometry. Points are measured from the centre of the resting card. The card is rotated around
    // `anchor` (a point of the card) and then moved by `offset`.
    static func rotated(_ p: CGPoint, by angle: Double) -> CGPoint {
        let c = CGFloat(cos(angle)), s = CGFloat(sin(angle))
        return CGPoint(x: c * p.x - s * p.y, y: s * p.x + c * p.y)
    }
    static func cardPoint(atScreen q: CGPoint, offset o: CGPoint, anchor a: CGPoint, angle: Double) -> CGPoint {
        let r = rotated(CGPoint(x: q.x - o.x - a.x, y: q.y - o.y - a.y), by: -angle)
        return CGPoint(x: a.x + r.x, y: a.y + r.y)
    }
    /// The offset that keeps a tilted card exactly where it is when the rotation centre changes.
    static func reanchored(offset o: CGPoint, from a: CGPoint, to b: CGPoint, angle: Double) -> CGPoint {
        let r = rotated(CGPoint(x: a.x - b.x, y: a.y - b.y), by: angle)
        return CGPoint(x: o.x + a.x - b.x - r.x, y: o.y + a.y - b.y - r.y)
    }
}

/// One spring-driven number. `advance` is the exact solution, so the frame rate does not matter.
struct SpringValue: Equatable {
    struct Shape: Equatable { var response: Double; var damping: Double }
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
    /// Snaps to the target when the difference is no longer visible. Returns true when at rest.
    mutating func settle(at target: Double, within distance: Double, speed: Double) -> Bool {
        guard abs(value - target) < distance, abs(velocity) < speed else { return false }
        value = target; velocity = 0
        return true
    }
}

/// Which stamp is lit. `update` returns true only in the instant it changes: that is when the haptic fires.
struct ThresholdLatch: Equatable {
    enum Side: Equatable { case none, left, right, up }
    private(set) var side: Side = .none

    mutating func update(_ o: CGPoint, metrics m: SwipePhysics.Metrics) -> Bool {
        let sideLimit = m.side - (side == .left || side == .right ? 10 : 0)
        let upLimit = m.up - (side == .up ? 10 : 0)
        let next: Side
        if -o.y > 1.2 * abs(o.x) { next = -o.y >= upLimit ? .up : .none }
        else if abs(o.x) >= sideLimit { next = o.x > 0 ? .right : .left }
        else { next = .none }
        defer { side = next }
        return next != side
    }
}
