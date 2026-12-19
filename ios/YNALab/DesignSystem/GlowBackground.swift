import SwiftUI

/// OLED black with two slowly drifting, blurred light orbs.
struct GlowBackground: View {
    @State private var drift = false

    var body: some View {
        ZStack {
            Theme.background
            Circle()
                .fill(Theme.primary.opacity(0.22))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: drift ? -110 : -40, y: drift ? -260 : -180)
            Circle()
                .fill(Theme.accent.opacity(0.22))
                .frame(width: 300, height: 300)
                .blur(radius: 100)
                .offset(x: drift ? 130 : 60, y: drift ? 260 : 330)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}
