import SwiftUI

/// The rectangular switch of the app.
struct NeonToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            Haptics.selection()
            withAnimation(Theme.Motion.panel) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                lever(configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }

    private func lever(_ on: Bool) -> some View {
        let frame = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return frame
            .fill(on ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x2FAEFF), Color(hex: 0x0F6CFF)], startPoint: .top, endPoint: .bottom))
                  : AnyShapeStyle(Color(hex: 0x071230)))
            .overlay { frame.strokeBorder(on ? Color(hex: 0x8FD6FF) : Color(hex: 0x365A9A), lineWidth: 1) }
            .overlay(alignment: on ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(on ? .white : Theme.text3)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(on ? 0.35 : 0), radius: 2, y: 1)
                    .padding(4)
            }
            .frame(width: 52, height: 30)
            .glow(opacity: on ? 0.5 : 0)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

extension ToggleStyle where Self == NeonToggleStyle {
    static var neon: NeonToggleStyle { NeonToggleStyle() }
}

/// Two to four choices side by side.
struct Segments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var space

    init(_ options: [(value: Value, title: String)], selection: Binding<Value>) {
        self.options = options
        _selection = selection
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button {
                    guard !isOn else { return }
                    Haptics.selection()
                    withAnimation(Theme.Motion.panel) { selection = option.value }
                } label: {
                    Text(option.title)
                        .type(.secondary).fontWeight(.semibold)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(isOn ? .white : Theme.text2)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(hex: 0x17479F), Color(hex: 0x0F3278)], startPoint: .top, endPoint: .bottom))
                                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.liveEdge, lineWidth: 1) }
                                    .glow(radius: 6, opacity: 0.35)
                                    .matchedGeometryEffect(id: "on", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.deep) }
        .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1) }
    }
}

/// The frame of a text field.
struct FieldFrame: ViewModifier {
    var isFocused = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        content
            .type(.body)
            .foregroundStyle(Theme.text)
            .tint(Theme.light)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background { shape.fill(Theme.deep) }
            .overlay { shape.strokeBorder(isFocused ? Theme.neon : Theme.keyEdge, lineWidth: 1) }
            .glow(radius: 7, opacity: isFocused ? 0.4 : 0)
            .animation(Theme.Motion.press, value: isFocused)
    }
}

extension View {
    func fieldFrame(focused: Bool = false) -> some View { modifier(FieldFrame(isFocused: focused)) }
}

/// Writes a prompt in the right colour: TextField(text: $x, prompt: .prompt("Rispondi a Claude"))
extension Text {
    static func prompt(_ text: String) -> Text { Text(text).foregroundStyle(Theme.text3) }
}
