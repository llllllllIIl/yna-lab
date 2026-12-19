import SwiftUI

/// Navy glow at the top fading into near-black.
struct GlowBackground: View {
    var body: some View {
        ZStack {
            Theme.background
            RadialGradient(colors: [Theme.backgroundTop.opacity(0.9), .clear],
                           center: .top, startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}
