import SwiftUI

struct GlassCard: ViewModifier {
    var padding: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        if let tint {
                            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                                .fill(tint.opacity(0.10))
                        }
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder((tint ?? .white).opacity(tint == nil ? 0.12 : 0.45), lineWidth: 1)
            }
            .shadow(color: (tint ?? .clear).opacity(0.35), radius: tint == nil ? 0 : 14)
    }
}

extension View {
    func glassCard(padding: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(GlassCard(padding: padding, tint: tint))
    }
}

/// Small rounded label with a glowing dot, e.g. "PC Online".
struct StatusPill: View {
    let text: String
    var color: Color = Theme.primary
    var pulsing = true
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color, radius: pulse ? 6 : 2)
                .scaleEffect(pulse ? 1.25 : 0.9)
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 1))
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}
