import SwiftUI

/// The rectangular switch of the app. The whole row can be touched.
struct NeonToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            Haptics.selection()
            withAnimation(Theme.Motion.lever) { configuration.isOn.toggle() }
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
            .overlay { frame.strokeBorder(on ? Color(hex: 0x8FD6FF) : Color(hex: 0x446EB8), lineWidth: 1) }
            .overlay(alignment: on ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(on ? .white : Theme.text3)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(on ? 0.35 : 0), radius: 2, y: 1)
                    .padding(4)
            }
            .frame(width: 52, height: 30)
            .glow(radius: 7, opacity: on ? 0.6 : 0)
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
                    withAnimation(Theme.Motion.segment) { selection = option.value }
                } label: {
                    Text(option.title)
                        .type(.key)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(isOn ? .white : Theme.text2)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if isOn {
                                let plate = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                                plate.fill(Theme.chosen)
                                    .overlay { plate.strokeBorder(Theme.liveEdge, lineWidth: 1) }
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
        .background { RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous).fill(Theme.deep) }
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1) }
    }
}

/// A level: volume, speed. The thumb is an index; the drag starts from the value, never jumps to the finger.
struct NeonSlider: View {
    /// 0…1
    @Binding var value: Double
    /// For VoiceOver.
    let name: String
    /// What to write over the thumb while dragging, and to read aloud.
    var words: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
    var onEditing: (Bool) -> Void = { _ in }
    @State private var start: Double?

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let x = width * CGFloat(min(1, max(0, value)))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x1B3872)).frame(height: 4)
                RoundedRectangle(cornerRadius: 2).fill(Theme.neon).frame(width: x, height: 4)
                LightCanvas { context, size in
                    let half: CGFloat = start == nil ? 11 : 14
                    context.index(Path { path in
                        path.move(to: CGPoint(x: x, y: size.height / 2 - half))
                        path.addLine(to: CGPoint(x: x, y: size.height / 2 + half))
                    }, width: 3)
                }
                if start != nil {
                    Text(words(value)).type(.key).foregroundStyle(Theme.text)
                        .fixedSize()
                        .position(x: min(max(x, 22), width - 22), y: -8)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(AxisPan(.horizontal) { phase in
                switch phase {
                case .began:
                    start = value
                    onEditing(true)
                case .moved(let translation, _):
                    let new = min(1, max(0, (start ?? value) + Double(translation.x / max(1, width))))
                    if new != value, new == 0 || new == 1 { Haptics.selection() }
                    value = new
                case .ended:
                    start = nil
                    onEditing(false)
                }
            })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(words(value))
        .accessibilityAdjustableAction { direction in
            onEditing(true)
            value = min(1, max(0, value + (direction == .increment ? 0.05 : -0.05)))
            onEditing(false)
        }
    }
}

/// A drag along one axis that leaves the other one to the page that scrolls.
struct AxisPan: UIGestureRecognizerRepresentable {
    enum Phase {
        case began(CGPoint)
        /// Distance from the start and position of the finger.
        case moved(CGPoint, CGPoint)
        /// Speed when the finger left, zero when the gesture was interrupted.
        case ended(CGPoint)
    }

    let axis: Axis
    let onPhase: (Phase) -> Void

    init(_ axis: Axis, onPhase: @escaping (Phase) -> Void) {
        self.axis = axis
        self.onPhase = onPhase
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(axis) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let place = context.converter
        switch pan.state {
        case .began: onPhase(.began(place.localLocation))
        case .changed: onPhase(.moved(place.localTranslation ?? .zero, place.localLocation))
        case .ended: onPhase(.ended(place.localVelocity ?? .zero))
        case .cancelled, .failed: onPhase(.ended(.zero))
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let axis: Axis
        init(_ axis: Axis) { self.axis = axis }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return axis == .horizontal ? abs(speed.x) > abs(speed.y) : abs(speed.y) > abs(speed.x)
        }
    }
}

/// The frame of a text field.
struct FieldFrame: ViewModifier {
    var isFocused = false
    var hasError = false
    var height: CGFloat = 50

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        content
            .type(.body)
            .foregroundStyle(Theme.text)
            .tint(Theme.light)
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .background { shape.fill(Theme.deep) }
            .overlay { shape.strokeBorder(hasError ? Theme.red : isFocused ? Theme.neon : Theme.keyEdge, lineWidth: 1) }
            .glow(radius: 7, opacity: isFocused && !hasError ? 0.4 : 0)
            .animation(Theme.Motion.press, value: isFocused)
    }
}

extension View {
    func fieldFrame(focused: Bool = false, error: Bool = false, height: CGFloat = 50) -> some View {
        modifier(FieldFrame(isFocused: focused, hasError: error, height: height))
    }
}

extension Text {
    /// The words inside an empty field: TextField(text: $x, prompt: .prompt("Rispondi a Claude")) { … }
    static func prompt(_ text: String) -> Text { Text(text).foregroundStyle(Theme.text2) }
}
