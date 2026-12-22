import SwiftUI

/// The look of the app: a night-blue instrument panel. Lit means alive now, or chosen; unlit means resting.
/// Blue is the app, violet is a question from Claude, red deletes, switches off or hangs up.
enum Theme {
    // Surfaces
    static let night = Color(hex: 0x020510)
    /// Text fields, the track of a segmented control.
    static let deep = Color(hex: 0x050E28)
    static let bar = Color(hex: 0x050F2C)
    static let sheet = Color(hex: 0x081638)
    static let panelTop = Color(hex: 0x0C1E4E, opacity: 0.72)
    static let panelBottom = Color(hex: 0x060F2A, opacity: 0.72)
    /// Panels with Increase Contrast or Reduce Transparency.
    static let panelSolid = Color(hex: 0x0A1840)
    static let keyTop = Color(hex: 0x0D1F4C)
    static let keyBottom = Color(hex: 0x081536)
    /// The chosen segment, day, preset.
    static let chosen = LinearGradient(colors: [Color(hex: 0x17479F), Color(hex: 0x0F3278)], startPoint: .top, endPoint: .bottom)

    // Lines
    static let edge = Color(hex: 0x1D3D78, contrast: 0x3D69BE)
    static let keyEdge = Color(hex: 0x3D69BE, contrast: 0x6C97E0)
    /// Something chosen or alive.
    static let liveEdge = Color(hex: 0x2F86F6)
    static let hairline = Color(hex: 0x17315F)
    static let tick = Color(hex: 0x3A5F9E)

    // Light
    static let electric = Color(hex: 0x0A52FF)
    static let glow = Color(hex: 0x1278FF)
    static let neon = Color(hex: 0x22B0FF)
    /// Icons and words that can be touched.
    static let light = Color(hex: 0x6CCBFF)
    static let core = Color(hex: 0xEAF8FF)
    static let red = Color(hex: 0xFF3B6B)
    static let redText = Color(hex: 0xFF7D9A)
    static let violet = Color(hex: 0x9B7BFF)
    static let violetText = Color(hex: 0xBBA6FF)

    // Text
    static let text = Color(hex: 0xEEF7FF)
    static let text2 = Color(hex: 0xA9BDE3)
    /// Switched off or not available.
    static let text3 = Color(hex: 0x8098C8, contrast: 0xA9BDE3)
    /// Second line over a picture or on a lit card.
    static let textOnLight = Color(hex: 0xCBDCF8)
    /// On a lit key.
    static let ink = Color(hex: 0x021027)

    /// Distance of the content from the sides of the screen.
    static let margin: CGFloat = 20

    enum Radius {
        static let tag: CGFloat = 6
        static let small: CGFloat = 8
        static let icon: CGFloat = 11
        static let key: CGFloat = 12
        static let panel: CGFloat = 14
        static let sheet: CGFloat = 18
    }

    enum Motion {
        /// The index gliding along a ruler.
        static let index = Animation.spring(response: 0.42, dampingFraction: 0.72)
        /// Messages, bars, pages of ours.
        static let panel = Animation.spring(response: 0.36, dampingFraction: 0.84)
        /// A card that rises with something to decide.
        static let card = Animation.spring(response: 0.38, dampingFraction: 0.82)
        static let segment = Animation.spring(response: 0.32, dampingFraction: 0.8)
        static let lever = Animation.spring(response: 0.28, dampingFraction: 0.78)
        /// Needles going to their value.
        static let needle = Animation.spring(response: 0.7, dampingFraction: 0.75)
        static let press = Animation.spring(response: 0.22, dampingFraction: 0.8)
        /// Rows that change place in a list.
        static let list = Animation.spring(response: 0.42, dampingFraction: 0.82)
    }
}

/// The colour of a light, from the halo to the white-hot core.
struct Tone: Equatable {
    let deep, mid, body, core: Color
    /// The body of an index, a little less white than the core of a tube.
    let index: Color

    static let blue = Tone(deep: Theme.electric, mid: Color(hex: 0x1C9DFF), body: Theme.neon, core: Theme.core, index: Color(hex: 0xCDEEFF))
    static let red = Tone(deep: Color(hex: 0xFF1450), mid: Theme.red, body: Theme.red, core: Color(hex: 0xFFEAF0), index: Color(hex: 0xFFEAF0))
    static let violet = Tone(deep: Color(hex: 0x5B2BF0), mid: Color(hex: 0x8B63FF), body: Theme.violet, core: Color(hex: 0xEFE8FF), index: Color(hex: 0xEFE8FF))
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// A colour that becomes stronger with Increase Contrast.
    init(hex: UInt32, contrast: UInt32) {
        self.init(uiColor: UIColor { traits in UIColor(Color(hex: traits.accessibilityContrast == .high ? contrast : hex)) })
    }
}
