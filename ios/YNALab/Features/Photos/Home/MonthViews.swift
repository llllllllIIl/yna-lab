import SwiftUI

/// The month in progress, or the first to begin with.
struct HeroMonth: View {
    let group: GroupSummary
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        Button(action: open) {
            VStack(spacing: 14) {
                let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                stack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.scope.title).type(.heading).foregroundStyle(Theme.text)
                        Text(group.details).type(.secondary).foregroundStyle(Color(hex: 0xD3E1FA))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The whole panel is the key: this is only its face.
                    Text(group.isStarted ? "Riprendi" : "Inizia").type(.strong).lineLimit(1)
                        .padding(.horizontal, 20)
                        .modifier(LitPlate())
                }
                ProgressIndex(value: group.progress).frame(height: 12)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, minHeight: 196, alignment: .bottom)
            .background {
                GeometryReader { space in
                    if let cover = group.cover { PhotoThumb(id: cover, size: space.size) }
                    LinearGradient(stops: [.init(color: Color(hex: 0x030A20, opacity: 0.06), location: 0.2),
                                           .init(color: Color(hex: 0x030A20, opacity: 0.9), location: 0.82)], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Theme.liveEdge, lineWidth: 1.5) }
            .contentShape(shape)
        }
        .buttonStyle(PressedPicture())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.isStarted ? "Riprendi" : "Inizia") \(group.scope.title), \(group.details)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hero-month")
        // After the rest, so that the place to touch does not grow with the light.
        .background { FloorLight(strength: 0.42).padding(.horizontal, -70).padding(.vertical, -60).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// The look of the lit key, for a word inside a panel that is itself the key.
private struct LitPlate: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        content
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 48)
            .background { shape.fill(LinearGradient(colors: [Color(hex: 0x43BEFF), Color(hex: 0x1488FF)], startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(Color(hex: 0xA6E1FF), lineWidth: 1) }
            .shadow(color: Color(hex: 0x1278FF, opacity: 0.6), radius: 10)
    }
}

/// How much was done, with the index of the rulers as its end.
private struct ProgressIndex: View {
    let value: Double

    var body: some View {
        LightCanvas { context, size in
            let y = size.height / 2, x = max(1.5, size.width * min(1, max(0, value)))
            func line(_ from: CGFloat, _ to: CGFloat) -> Path {
                Path { $0.move(to: CGPoint(x: from, y: y)); $0.addLine(to: CGPoint(x: to, y: y)) }
            }
            context.stroke(line(1, size.width - 1), with: .color(Color(hex: 0x2B4E92)), style: .neon(2))
            context.stroke(line(1, x), with: .color(Theme.neon), style: .neon(2))
            context.index(Path { $0.move(to: CGPoint(x: x, y: 1)); $0.addLine(to: CGPoint(x: x, y: size.height - 1)) }, width: 2.4)
        }
        .accessibilityHidden(true)
    }
}

/// Screenshots, heavy videos: groups worth a look when space is needed.
struct CollectionTile: View {
    let group: GroupSummary
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.scope.title).type(.strong).foregroundStyle(Theme.text)
                Text(group.amount).type(.note).foregroundStyle(Color(hex: 0xC4D4F2))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .background(alignment: .trailing) {
                if let cover = group.cover {
                    GeometryReader { space in
                        PhotoThumb(id: cover, size: CGSize(width: 84, height: space.size.height))
                            .opacity(0.75)
                            .mask { LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black, location: 1)], startPoint: .leading, endPoint: .trailing) }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            .panel()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedPicture())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.scope.title), \(group.amount)")
        .accessibilityAddTraits(.isButton)
    }
}

/// One month: its best photo fades in from the right, the line under it is how much was done.
struct MonthRow: View {
    let group: GroupSummary
    let open: () -> Void
    @ScaledMetric(relativeTo: .headline) private var height: CGFloat = 74

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Text(group.scope.title).type(.question).foregroundStyle(Theme.text)
                Text(group.details).type(.secondary).foregroundStyle(Theme.text2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, Theme.margin)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background {
                GeometryReader { space in
                    let width = space.size.width * 0.56
                    if let cover = group.cover {
                        PhotoThumb(id: cover, size: CGSize(width: width, height: space.size.height))
                            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.8), location: 0.8)], startPoint: .leading, endPoint: .trailing) }
                            .opacity(group.isFinished ? 0.4 : 1)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottomLeading) {
                    Hairline()
                    if group.isStarted {
                        GeometryReader { space in
                            Rectangle().fill(group.isFinished ? Color(hex: 0x2F6FD8) : Theme.neon).frame(width: space.size.width * group.progress)
                        }
                        .frame(height: 2)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedPicture())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.scope.title), \(group.details)")
        .accessibilityAddTraits(.isButton)
    }
}

/// A picture that can be touched becomes a little brighter under the finger.
struct PressedPicture: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.07 : 0)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}
