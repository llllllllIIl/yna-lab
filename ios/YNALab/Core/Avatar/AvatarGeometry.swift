import CoreGraphics
import Foundation

/// Where the parts of the face are inside the square picture, as 0…1 fractions of its side (origin top-left).
struct AvatarGeometry: Codable, Equatable, Sendable {
    struct Eye: Codable, Equatable, Sendable {
        /// Centre, half width, and how far the eye opens above and below the centre.
        var x, y, halfWidth, above, below: CGFloat
    }

    /// Between the lips.
    var mouthCenter: CGPoint
    var mouthWidth: CGFloat
    /// Height of the chin, measured along the face.
    var chinY: CGFloat
    var jawWidth: CGFloat

    // Not measured by version 1 of the app: optional, so that its files can still be read.
    var version: Int?
    /// Inclination of the head, in radians.
    var roll: CGFloat?
    /// How much the line between the lips dips in the middle.
    var lipSag: CGFloat?
    var noseY: CGFloat?
    /// Both or none: a face that closes one eye is not nice to see.
    var leftEye: Eye?
    var rightEye: Eye?
    /// Colour of the skin around the mouth: red, green, blue, 0…1.
    var skin: [CGFloat]?

    static let currentVersion = 2
    var needsUpdate: Bool { (version ?? 1) < Self.currentVersion }

    /// The light on the face compared with an ordinary photo, for what the photo does not show: teeth, tongue.
    var light: [CGFloat] {
        guard let skin, skin.count == 3 else { return [0.9, 0.9, 0.9] }
        let ordinary: [CGFloat] = [0.80, 0.62, 0.52]
        let brightness: CGFloat = (skin[0] * 0.30 + skin[1] * 0.59 + skin[2] * 0.11) / 0.66
        // Mostly the brightness, and a little of the colour: a dark skin does not have dark teeth.
        let strength: CGFloat = pow(brightness, 0.6)
        return (0..<3).map { i in
            let tint: CGFloat = min(1.4, max(0.6, skin[i] / ordinary[i] / max(0.05, brightness)))
            return min(1.05, max(0.25, strength * (0.75 + 0.25 * tint)))
        }
    }

    /// The portrait drawn for who has not chosen a photo.
    static let drawn: AvatarGeometry = {
        let side: CGFloat = 768
        func eye(_ x: CGFloat) -> Eye { Eye(x: x / side, y: 347 / side, halfWidth: 44 / side, above: 18 / side, below: 18 / side) }
        return AvatarGeometry(mouthCenter: CGPoint(x: 390 / side, y: 502.5 / side), mouthWidth: 128 / side, chinY: 609 / side,
                              jawWidth: 246 / side, version: currentVersion, roll: 0, lipSag: 12.5 / side, noseY: 455 / side,
                              leftEye: eye(313.5), rightEye: eye(467), skin: [0.80, 0.62, 0.52])
    }()
}
