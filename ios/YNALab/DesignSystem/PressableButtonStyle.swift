import SwiftUI

/// Slight press-down and a light haptic.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Theme.tap() }
            }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// Round call button (answer / hang up / mute).
struct CircleIconButton: View {
    let systemImage: String
    var color: Color = Theme.danger
    var size: CGFloat = 70
    var filled = true

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(filled ? color : Theme.cell))
            .overlay(Circle().strokeBorder(filled ? .clear : Theme.border, lineWidth: 1))
            .shadow(color: filled ? color.opacity(0.7) : .clear, radius: 16)
    }
}

/// Main call-to-action: solid neon fill.
struct GlowButtonLabel: View {
    let title: String
    let systemImage: String
    var color: Color = Theme.neon

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.background)
            .padding(.horizontal, 22).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color))
            .shadow(color: color.opacity(0.6), radius: 12)
    }
}
