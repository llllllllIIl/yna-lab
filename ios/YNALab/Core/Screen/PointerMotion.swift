import CoreGraphics
import Foundation

/// How far the pointer goes when the finger moves: precise when slow, across the monitor when fast.
enum PointerMotion {
    /// - finger: movement in points, in `time` seconds. The speed decides, so 60 or 120 events a second feel the same.
    /// - scale: points of the phone for one pixel of the PC, as shown now.
    /// Returns pixels of the PC, with their fractions.
    static func delta(_ finger: CGSize, time: TimeInterval, scale: CGFloat) -> CGSize {
        let speed = hypot(finger.width, finger.height) / CGFloat(max(time, 1.0 / 240))
        let gain: CGFloat = switch speed {
        case ..<60: 0.55
        case ..<900: 0.55 + (speed - 60) / 840 * 1.75
        default: min(2.3 + (speed - 900) / 1500, 3.4)
        }
        // Between "as far as the finger on the picture" and a fixed distance on the PC: enlarging gives precision.
        let k = gain * (1 / max(scale, 0.12)).squareRoot() * 1.55
        return CGSize(width: finger.width * k, height: finger.height * k)
    }
}

/// Fingers that scroll, in units of the wheel, and the run after they leave.
struct WheelMotion {
    /// Thirty points are one notch.
    static let unitsPerPoint: CGFloat = 4
    static let notch = 120

    private var rest = CGSize.zero
    /// Points per second.
    private(set) var speed = CGSize.zero

    var isRunning: Bool { abs(speed.width) + abs(speed.height) > 20 }

    /// The page follows the fingers: down shows what is above, left shows what is on the right.
    /// The fraction of a unit waits for the next time.
    mutating func units(_ step: CGSize) -> (dx: Int, dy: Int) {
        rest.width -= step.width * Self.unitsPerPoint
        rest.height += step.height * Self.unitsPerPoint
        let dx = rest.width.rounded(.towardZero), dy = rest.height.rounded(.towardZero)
        rest.width -= dx
        rest.height -= dy
        return (Int(dx), Int(dy))
    }

    mutating func run(_ start: CGSize) {
        let limit: CGFloat = 3500
        speed = CGSize(width: min(max(start.width, -limit), limit), height: min(max(start.height, -limit), limit))
        if abs(speed.width) + abs(speed.height) < 120 { speed = .zero }
    }

    /// How far it goes in this time, slowing down.
    mutating func step(_ time: TimeInterval) -> CGSize {
        guard isRunning else {
            speed = .zero
            return .zero
        }
        let step = CGSize(width: speed.width * time, height: speed.height * time)
        let slower = CGFloat(exp(-3.2 * time))
        speed = CGSize(width: speed.width * slower, height: speed.height * slower)
        return step
    }

    mutating func stop() {
        speed = .zero
        rest = .zero
    }
}
