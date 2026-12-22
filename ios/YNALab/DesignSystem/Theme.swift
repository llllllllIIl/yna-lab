import SwiftUI

/// The look of the app: a night-blue instrument panel where blue light means "live, selected or primary",
/// violet means "Claude is waiting for you" and red means "delete, switch off, hang up".
enum Theme {
    // Surfaces
    static let night = Color(hex: 0x020510)
    static let deep = Color(hex: 0x050E28)
    static let panelTop = Color(hex: 0x0C1E4E, opacity: 0.72)
    static let panelBottom = Color(hex: 0x060F2A, opacity: 0.72)
    static let keyTop = Color(hex: 0x0D1F4C)
    static let keyBottom = Color(hex: 0x081536)

    // Lines
    static let edge = Color(hex: 0x1D3D78)
    static let keyEdge = Color(hex: 0x2A4F95)
    static let liveEdge = Color(hex: 0x2F86F6)
    static let hairline = Color(hex: 0x17315F)
    static let tick = Color(hex: 0x33558F)

    // Light
    static let electric = Color(hex: 0x0A52FF)
    static let blue = Color(hex: 0x1286FF)
    static let neon = Color(hex: 0x22B0FF)
    static let light = Color(hex: 0x6CCBFF)
    static let core = Color(hex: 0xEAF8FF)
    static let red = Color(hex: 0xFF3B6B)
    static let redText = Color(hex: 0xFF7D9A)
    static let violet = Color(hex: 0x9B7BFF)
    static let violetText = Color(hex: 0xBBA6FF)

    // Text
    static let text = Color(hex: 0xEEF7FF)
    static let text2 = Color(hex: 0xA9BDE3)
    static let text3 = Color(hex: 0x8098C8)
    /// On a lit key.
    static let ink = Color(hex: 0x021027)

    /// Distance of the content from the sides of the screen.
    static let margin: CGFloat = 20

    enum Radius {
        static let small: CGFloat = 8
        static let key: CGFloat = 12
        static let panel: CGFloat = 14
    }

    enum Motion {
        /// The index gliding along a ruler.
        static let index = Animation.spring(response: 0.42, dampingFraction: 0.72)
        /// Pages, panels, keys.
        static let panel = Animation.spring(response: 0.36, dampingFraction: 0.86)
        /// Needles falling to their value.
        static let needle = Animation.spring(response: 0.7, dampingFraction: 0.75)
        static let press = Animation.easeOut(duration: 0.12)
    }
}

/// The colour of a light and its falloff, from the halo to the white-hot core.
struct Tone: Equatable {
    let deep, mid, body, core: Color

    static let blue = Tone(deep: Theme.electric, mid: Color(hex: 0x1C9DFF), body: Theme.neon, core: Color(hex: 0xCDEEFF))
    static let red = Tone(deep: Color(hex: 0xFF1450), mid: Theme.red, body: Theme.red, core: Color(hex: 0xFFEAF0))
    static let violet = Tone(deep: Color(hex: 0x5B2BF0), mid: Color(hex: 0x8B63FF), body: Theme.violet, core: Color(hex: 0xEFE8FF))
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
