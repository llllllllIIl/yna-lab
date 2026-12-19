import CoreGraphics

/// Finger movement on the phone → cursor movement on the PC, like a laptop trackpad.
enum TrackpadMath {
    /// - Parameters:
    ///   - fingerDelta: movement since the last update, in phone points.
    ///   - pixelsPerPoint: PC pixels per phone point of the picture as shown.
    ///   - rotated: the picture is shown turned 90° clockwise to fill the phone in landscape.
    static func cursorDelta(fingerDelta d: CGSize, pixelsPerPoint: CGFloat, rotated: Bool, sensitivity: CGFloat = 1.6) -> (dx: Int, dy: Int) {
        let picture = rotated ? CGSize(width: d.height, height: -d.width) : d
        // Faster finger = proportionally bigger jump, as with pointer acceleration.
        let speed = (picture.width * picture.width + picture.height * picture.height).squareRoot()
        let accel = 1 + min(speed / 25, 1.5)
        let k = pixelsPerPoint * sensitivity * accel
        return (Int((picture.width * k).rounded()), Int((picture.height * k).rounded()))
    }
}
