import SwiftUI

/// The keys of the panel. Dark when resting, lit when it is the main thing to do.
struct KeyStyle: ButtonStyle {
    enum Kind {
        case normal
        /// The one main action of the page, or something switched on.
        case lit
        /// The final press of something that cannot be undone; hanging up.
        case red
        /// Something dangerous, not yet decided.
        case quietRed
        /// The chosen one among several.
        case chosen
    }

    var kind: Kind = .normal
    var height: CGFloat = 50
    var radius: CGFloat = Theme.Radius.key
    /// Colour of the words and icons on a normal key.
    var ink = Theme.text
    /// Working on it: a light runs along the bottom and further taps are ignored.
    var isBusy = false
    /// The finger is on it, or has left: for the keys that go on while they are held.
    var onPress: ((Bool) -> Void)?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .foregroundStyle(foreground(pressed))
            .frame(minHeight: height)
            .background { shape.fill(fill(pressed)) }
            .overlay { shape.strokeBorder(edge(pressed), lineWidth: 1) }
            .overlay {
                // The thin reflection on the upper edge.
                shape.inset(by: 1).strokeBorder(.white.opacity(isEnabled ? shine : 0), lineWidth: 1)
                    .mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .center) }
            }
            .overlay(alignment: .bottom) {
                if isBusy { RunningLight(length: 90, period: 1.2).padding(.horizontal, radius) }
            }
            .shadow(color: halo.opacity(isEnabled ? 1 : 0), radius: 10)
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(Theme.Motion.press, value: pressed)
            .allowsHitTesting(!isBusy)
            .onChange(of: pressed) { onPress?(pressed) }
    }

    private func fill(_ pressed: Bool) -> LinearGradient {
        let colors: [Color] = switch (isEnabled, kind) {
        case (false, _): [Color(hex: 0x071230), Color(hex: 0x071230)]
        case (_, .normal): pressed ? [Color(hex: 0x17408F), Color(hex: 0x102E6C)] : [Theme.keyTop, Theme.keyBottom]
        case (_, .chosen): pressed ? [Color(hex: 0x17408F), Color(hex: 0x102E6C)] : [Color(hex: 0x17479F), Color(hex: 0x0F3278)]
        case (_, .lit): pressed ? [Color(hex: 0x1676D8), Color(hex: 0x0A5AC8)] : [Color(hex: 0x43BEFF), Color(hex: 0x1488FF)]
        case (_, .red): pressed ? [Color(hex: 0xA80F33), Color(hex: 0xA80F33)] : [Color(hex: 0xDD264D), Color(hex: 0xC9143F)]
        case (_, .quietRed): pressed ? [Color(hex: 0xDD264D), Color(hex: 0xC9143F)] : [Color(hex: 0x260A1F), Color(hex: 0x180717)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private func foreground(_ pressed: Bool) -> Color {
        guard isEnabled else { return Theme.text3 }
        return switch kind {
        case .normal: ink
        case .chosen, .red: .white
        case .lit: pressed ? .white : Theme.ink
        case .quietRed: pressed ? .white : Theme.redText
        }
    }

    private func edge(_ pressed: Bool) -> Color {
        guard isEnabled else { return Color(hex: 0x1A3365) }
        return switch kind {
        case .normal: pressed ? Theme.light : Theme.keyEdge
        case .chosen: Theme.liveEdge
        case .lit: Color(hex: 0xA6E1FF)
        case .red: Color(hex: 0xFF8FA8)
        case .quietRed: pressed ? Color(hex: 0xFF8FA8) : Theme.red.opacity(0.5)
        }
    }

    private var halo: Color {
        switch kind {
        case .normal, .quietRed: .clear
        case .chosen: Color(hex: 0x1278FF, opacity: 0.35)
        case .lit: Color(hex: 0x1278FF, opacity: 0.6)
        case .red: Color(hex: 0xFF285A, opacity: 0.42)
        }
    }

    private var shine: Double {
        switch kind {
        case .normal, .quietRed, .chosen: 0.09
        case .lit: 0.5
        case .red: 0.25
        }
    }
}

extension ButtonStyle where Self == KeyStyle {
    static var key: KeyStyle { KeyStyle() }
    static func key(_ kind: KeyStyle.Kind, height: CGFloat = 50, busy: Bool = false) -> KeyStyle {
        KeyStyle(kind: kind, height: height, isBusy: busy)
    }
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
            if let glyph { Icon(glyph, size: 22) }
            Text(title).type(.strong).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }
}

/// Icon over a word, for keys side by side.
struct StackedKeyLabel: View {
    let title: String
    let glyph: Glyph
    var role: TextRole = .key
    /// Colour of the icon; nil takes the one of the words.
    var tint: Color? = Theme.light

    init(_ title: String, _ glyph: Glyph, role: TextRole = .key, tint: Color? = Theme.light) {
        self.title = title
        self.glyph = glyph
        self.role = role
        self.tint = tint
    }

    var body: some View {
        VStack(spacing: 4) {
            if let tint { Icon(glyph, size: 23).foregroundStyle(tint) } else { Icon(glyph, size: 23) }
            Text(title).type(role).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6)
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
        .buttonStyle(KeyStyle(kind: kind, height: size, radius: Theme.Radius.icon, ink: Theme.light))
        .accessibilityLabel(name)
    }
}
