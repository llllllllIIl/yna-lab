import CoreGraphics

/// Where the face is inside the square avatar picture, as 0…1 fractions (origin top-left).
struct AvatarGeometry: Codable, Equatable {
    var mouthCenter: CGPoint
    var mouthWidth: CGFloat
    var chinY: CGFloat
    var jawWidth: CGFloat

    /// Converts Vision results (normalized, origin bottom-left) into the geometry of a square crop around the face.
    /// Returns the crop rectangle in image pixels and the geometry inside it.
    static func compute(imageSize: CGSize, faceBox: CGRect, lips: [CGPoint]) -> (crop: CGRect, geometry: AvatarGeometry)? {
        guard imageSize.width > 0, imageSize.height > 0, !lips.isEmpty else { return nil }
        func toImage(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (faceBox.minX + p.x * faceBox.width) * imageSize.width,
                    y: (1 - (faceBox.minY + p.y * faceBox.height)) * imageSize.height)
        }
        let face = CGRect(x: faceBox.minX * imageSize.width,
                          y: (1 - faceBox.maxY) * imageSize.height,
                          width: faceBox.width * imageSize.width,
                          height: faceBox.height * imageSize.height)
        let lipPoints = lips.map(toImage)
        let minX = lipPoints.map(\.x).min()!, maxX = lipPoints.map(\.x).max()!
        let minY = lipPoints.map(\.y).min()!, maxY = lipPoints.map(\.y).max()!

        var side = max(face.width, face.height) * 1.9
        side = min(side, imageSize.width, imageSize.height)
        var crop = CGRect(x: face.midX - side / 2, y: face.midY - side / 2, width: side, height: side)
        crop.origin.x = min(max(0, crop.origin.x), imageSize.width - side)
        crop.origin.y = min(max(0, crop.origin.y), imageSize.height - side)

        let geometry = AvatarGeometry(
            mouthCenter: CGPoint(x: ((minX + maxX) / 2 - crop.minX) / side, y: ((minY + maxY) / 2 - crop.minY) / side),
            mouthWidth: (maxX - minX) / side,
            chinY: min(1, (face.maxY - crop.minY) / side),
            jawWidth: face.width * 0.8 / side)
        return (crop, geometry)
    }
}
