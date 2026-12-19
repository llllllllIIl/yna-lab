import SwiftUI

/// Grouped container like a native inset list, with a thin neon border.
struct NeonGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).fill(Theme.cell))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
            .shadow(color: Theme.primary.opacity(0.14), radius: 14)
    }
}

/// Section caption above a group ("SCHERMO", "AZIONI").
struct NeonCaption: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.neon.opacity(0.8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }
}

/// One row of a group; draws its own top separator unless it is the first.
struct NeonRow<Trailing: View>: View {
    var icon: String? = nil
    var iconColor: Color = Theme.primary
    let title: String
    var titleColor: Color = Theme.text
    var first = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(iconColor))
            }
            Text(title).font(.body).foregroundStyle(titleColor)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
        .overlay(alignment: .top) {
            if !first {
                Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, icon == nil ? 16 : 57)
            }
        }
        .contentShape(Rectangle())
    }
}

extension NeonRow where Trailing == EmptyView {
    init(icon: String? = nil, iconColor: Color = Theme.primary, title: String, titleColor: Color = Theme.text, first: Bool = false) {
        self.init(icon: icon, iconColor: iconColor, title: title, titleColor: titleColor, first: first) { EmptyView() }
    }
}

/// Large title with a blue glow, plus optional trailing buttons.
struct NeonTitle<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Spacer(); trailing }
                .frame(height: 34)
                .foregroundStyle(Theme.neon)
            Text(title)
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(Theme.text)
                .neonGlow(radius: 12)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
    }
}

extension NeonTitle where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Small coloured dot + text, e.g. "Online".
struct StatusDot: View {
    let online: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(online ? Theme.neon : Theme.danger).frame(width: 8, height: 8)
                .neonGlow(online ? Theme.neon : Theme.danger, radius: 4)
            Text(online ? "Online" : "Offline").foregroundStyle(Theme.text)
        }
    }
}

/// Card with the neon border, for content that is not a list (previews, players, hints).
struct NeonCard: ViewModifier {
    var padding: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).fill(Theme.cell))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder((tint ?? Theme.neon).opacity(tint == nil ? 0.28 : 0.6), lineWidth: 1))
            .shadow(color: (tint ?? Theme.primary).opacity(tint == nil ? 0.14 : 0.35), radius: 14)
    }
}

extension View {
    func glassCard(padding: CGFloat = 16, tint: Color? = nil) -> some View {
        modifier(NeonCard(padding: padding, tint: tint))
    }
}
