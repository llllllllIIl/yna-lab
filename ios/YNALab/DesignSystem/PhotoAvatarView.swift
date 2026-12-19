import SwiftUI

/// Claude's face during calls: the user's photo with a moving jaw when a photo is set, otherwise the neon orb.
struct PhotoAvatarView: View {
    @Environment(AvatarStore.self) private var avatar
    var mouth: Double
    var speaking: Bool
    var listening: Bool
    var size: CGFloat = 220

    var body: some View {
        if let image = avatar.image, let g = avatar.geometry {
            TalkingPhoto(image: image, geometry: g, mouth: mouth, size: size)
                .overlay(Circle().strokeBorder(Theme.neon, lineWidth: 2))
                .shadow(color: Theme.neon.opacity(speaking ? 0.9 : 0.55), radius: speaking ? 30 : 18)
                .overlay {
                    Circle().strokeBorder(Theme.neon.opacity(listening ? 0.5 : 0.2), lineWidth: 1)
                        .frame(width: size * 1.22, height: size * 1.22)
                        .scaleEffect(listening ? 1.04 : 1)
                        .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: listening)
                }
        } else {
            AvatarView(mouth: mouth, speaking: speaking, listening: listening, size: size)
        }
    }
}

/// Puppet-style talking photo: the part of the face below the mouth line slides down while speaking,
/// with a dark mouth opening behind it.
struct TalkingPhoto: View {
    let image: UIImage
    let geometry: AvatarGeometry
    var mouth: Double
    let size: CGFloat

    var body: some View {
        let open = CGFloat(mouth) * size * 0.055
        let mx = geometry.mouthCenter.x * size
        let my = geometry.mouthCenter.y * size
        let jawHeight = max(4, (geometry.chinY - geometry.mouthCenter.y) * size + size * 0.04)
        let jawWidth = max(geometry.mouthWidth * 1.6, geometry.jawWidth) * size

        ZStack(alignment: .topLeading) {
            photo
            Ellipse()
                .fill(Color(red: 0.12, green: 0.03, blue: 0.04))
                .frame(width: geometry.mouthWidth * size * 0.85, height: open * 1.6 + 1)
                .position(x: mx, y: my + open * 0.5)
                .opacity(mouth > 0.02 ? 1 : 0)
            photo
                .mask(
                    Rectangle()
                        .frame(width: jawWidth, height: jawHeight)
                        .position(x: mx, y: my + jawHeight / 2)
                )
                .offset(y: open)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .animation(.easeOut(duration: 0.08), value: mouth)
    }

    private var photo: some View {
        Image(uiImage: image).resizable().scaledToFill().frame(width: size, height: size)
    }
}
