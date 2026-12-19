import SwiftUI

/// The assistant's face: an original glowing orb with eyes that blink and a mouth that moves while it speaks.
/// `mouth` goes from 0 (closed) to 1 (wide open); `listening` adds pulsing rings.
struct AvatarView: View {
    var mouth: Double
    var speaking: Bool
    var listening: Bool
    var size: CGFloat = 220

    @State private var blink = false
    @State private var ring = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .strokeBorder(i == 1 ? Theme.accent.opacity(0.5) : Theme.primary.opacity(0.4), lineWidth: 2)
                    .frame(width: size * (1.15 + CGFloat(i) * 0.18), height: size * (1.15 + CGFloat(i) * 0.18))
                    .scaleEffect(listening && ring ? 1.06 : 1)
                    .opacity(listening ? (ring ? 0.25 : 0.8) : 0.35)
                    .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true).delay(Double(i) * 0.25), value: ring)
            }

            Circle()
                .fill(RadialGradient(colors: [Theme.primary.opacity(0.95), Theme.accent.opacity(0.85), Theme.background],
                                     center: .init(x: 0.35, y: 0.3), startRadius: 4, endRadius: size * 0.7))
                .frame(width: size, height: size)
                .shadow(color: Theme.primary.opacity(speaking ? 0.8 : 0.45), radius: speaking ? 40 : 24)
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1.5))

            // Face
            VStack(spacing: size * 0.13) {
                HStack(spacing: size * 0.22) {
                    eye
                    eye
                }
                Capsule()
                    .fill(Color.black.opacity(0.75))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 2))
                    .frame(width: size * (0.22 + 0.08 * mouth), height: max(size * 0.035, size * 0.2 * mouth))
                    .animation(.easeOut(duration: 0.08), value: mouth)
            }
            .offset(y: size * 0.04)
        }
        .onAppear {
            ring = true
            scheduleBlink()
        }
    }

    private var eye: some View {
        Capsule()
            .fill(.white)
            .frame(width: size * 0.08, height: blink ? size * 0.012 : size * 0.13)
            .shadow(color: .white.opacity(0.8), radius: 6)
            .animation(.easeInOut(duration: 0.09), value: blink)
    }

    private func scheduleBlink() {
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5.5)))
                blink = true
                try? await Task.sleep(for: .milliseconds(120))
                blink = false
            }
        }
    }
}
