import SwiftUI

/// The keys of the panel. Dark when resting, lit when it is the main thing to do.
struct KeyStyle: ButtonStyle {
    enum Kind {
        case normal
        /// The one main action of the page.
        case lit
        /// Hang up, delete now.
        case red
        /// Something dangerous, not yet decided.
        case quietRed
    }

    var kind: Kind = .normal
    var height: CGFloat = 50
    var radius: CGFloat = Theme.Radius.key
    /// Colour of the words and icons on a normal key.
    var ink = Theme.text
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .foregroundStyle(foreground)
            .frame(minHeight: height)
            .background { shape.fill(fill(pressed)) }
            .overlay { shape.strokeBorder(pressed && kind == .normal ? Theme.light : edge, lineWidth: 1) }
            .overlay(alignment: .top) {
                // The thin reflection on the upper edge.
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(isEnabled ? shine : 0), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                    .padding(1)
            }
            .shadow(color: halo.opacity(isEnabled ? 1 : 0), radius: 10)
            .contentShape(shape)
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(Theme.Motion.press, value: pressed)
    }

    private func fill(_ pressed: Bool) -> LinearGradient {
        let colors: [Color] = switch (isEnabled, kind) {
        case (false, _): [Color(hex: 0x071230), Color(hex: 0x071230)]
        case (_, .normal): pressed ? [Color(hex: 0x17408F), Color(hex: 0x102E6C)] : [Theme.keyTop, Theme.keyBottom]
        case (_, .lit): pressed ? [Color(hex: 0x2FA6EC), Color(hex: 0x0F74E6)] : [Color(hex: 0x43BEFF), Color(hex: 0x1488FF)]
        case (_, .red): pressed ? [Color(hex: 0xC4224A), Color(hex: 0xA90F35)] : [Color(hex: 0xE62C54), Color(hex: 0xC9143F)]
        case (_, .quietRed): pressed ? [Color(hex: 0x3A0F2A), Color(hex: 0x280B20)] : [Color(hex: 0x260A1F), Color(hex: 0x180717)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private var foreground: Color {
        guard isEnabled else { return Theme.text3 }
        return switch kind {
        case .normal: ink
        case .lit: Theme.ink
        case .red: .white
        case .quietRed: Theme.redText
        }
    }

    private var edge: Color {
        guard isEnabled else { return Color(hex: 0x1A3365) }
        return switch kind {
        case .normal: Theme.keyEdge
        case .lit: Color(hex: 0xA6E1FF)
        case .red: Color(hex: 0xFF8FA8)
        case .quietRed: Theme.red.opacity(0.5)
        }
    }

    private var halo: Color {
        switch kind {
        case .normal, .quietRed: .clear
        case .lit: Color(hex: 0x1278FF, opacity: 0.55)
        case .red: Color(hex: 0xFF285A, opacity: 0.42)
        }
    }

    private var shine: Double {
        switch kind {
        case .normal, .quietRed: 0.1
        case .lit: 0.5
        case .red: 0.25
        }
    }
}

extension ButtonStyle where Self == KeyStyle {
    static var key: KeyStyle { KeyStyle() }
    static func key(_ kind: KeyStyle.Kind, height: CGFloat = 50) -> KeyStyle { KeyStyle(kind: kind, height: height) }
}

/// Icon and words of a wide key.
struct KeyLabel: View {
    let title: String
    var glyph: Glyph?

    init(_ title: String, _ glyph: Glyph? = nil) {
        self.title = title
        self.glyph = glyph
    }

    var body: some View {
        HStack(spacing: 9) {
            if let glyph { Icon(glyph, size: 21) }
            Text(title).type(.strong).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }
}

/// A square key with an icon only; its name is for VoiceOver.
struct IconKey: View {
    let glyph: Glyph
    let name: String
    var kind: KeyStyle.Kind = .normal
    var size: CGFloat = 44
    let action: () -> Void

    init(_ glyph: Glyph, _ name: String, kind: KeyStyle.Kind = .normal, size: CGFloat = 44, action: @escaping () -> Void) {
        self.glyph = glyph
        self.name = name
        self.kind = kind
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Icon(glyph, size: size * 0.5).frame(width: size, height: size)
        }
        .buttonStyle(KeyStyle(kind: kind, height: size, radius: 11, ink: Theme.light))
        .accessibilityLabel(name)
    }
}
