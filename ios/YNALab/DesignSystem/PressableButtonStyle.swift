import SwiftUI

/// Shrinks to 0.94 while pressed, springs back, and gives a light haptic.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Theme.spring, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Theme.tap() }
            }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// Filled call-to-action with the brand gradient.
struct GlowButtonLabel: View {
    let title: String
    let systemImage: String
    var color: Color = Theme.primary

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Capsule().fill(color))
            .shadow(color: color.opacity(0.6), radius: 12)
    }
}
