import SwiftUI
import UIKit

/// Colours, motion and haptics shared by every screen: dark navy-black with electric blue neon.
enum Theme {
    static let background = Color(hex: 0x03060D)
    static let backgroundTop = Color(hex: 0x0B2A55)
    static let cell = Color(hex: 0x0A1224)
    static let separator = Color(hex: 0x16264A)
    static let neon = Color(hex: 0x22B8FF)
    static let primary = Color(hex: 0x1EA0FF)
    static let accent = Color(hex: 0x8B5CF6)
    static let danger = Color(hex: 0xFF3B6B)
    static let text = Color(hex: 0xEAF4FF)
    static let secondaryText = Color(hex: 0x7F93B8)
    static let border = neon.opacity(0.28)
    static let cornerRadius: CGFloat = 12

    static let gradient = LinearGradient(colors: [neon, primary], startPoint: .topLeading, endPoint: .bottomTrailing)

    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.8)

    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension View {
    /// Soft blue glow around text or icons.
    func neonGlow(_ color: Color = Theme.neon, radius: CGFloat = 8) -> some View {
        shadow(color: color.opacity(0.75), radius: radius)
    }
}
