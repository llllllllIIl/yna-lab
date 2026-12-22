struct AvatarGeometry: Codable, Equatable {
    var mouthCenter: CGPoint            // between the lips, 0…1 of the square picture
    var mouthWidth: CGFloat
    var chinY: CGFloat
    var jawWidth: CGFloat
    // v2
    var version: Int?
    var roll: CGFloat?                  // radians, from the two eyes
    var lipSag: CGFloat?                // how far the lip line dips at the centre
    var noseY: CGFloat?
    var leftEye: Eye?
    var rightEye: Eye?
    struct Eye: Codable, Equatable { var x, y, halfWidth, top, bottom: CGFloat }
    var needsUpdate: Bool { (version ?? 1) < 2 }
}
