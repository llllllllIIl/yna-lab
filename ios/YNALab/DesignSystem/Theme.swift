import SwiftUI
import UIKit

/// Colours, motion and haptics shared by every screen. Change the look here, not in the features.
enum Theme {
    static let background = Color(hex: 0x050507)
    static let primary = Color(hex: 0x00D2FF)
    static let accent = Color(hex: 0x8B5CF6)
    static let danger = Color(hex: 0xFF4D6D)
    static let text = Color(hex: 0xE8F9FF)
    static let secondaryText = Color.white.opacity(0.55)
    static let border = Color.white.opacity(0.12)
    static let cornerRadius: CGFloat = 24

    static let gradient = LinearGradient(colors: [primary, accent], startPoint: .topLeading, endPoint: .bottomTrailing)

    /// The only animation curve of the app.
    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.72)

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
