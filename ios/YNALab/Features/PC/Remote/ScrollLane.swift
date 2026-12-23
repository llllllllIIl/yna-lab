import SwiftUI

/// "Scorri": the wheel of the mouse. Its arrows turn it by one notch and go on while they are held; a finger that
/// moves along it scrolls the page as two fingers on the picture do.
struct ScrollLane: View {
    let hand: RemoteHand
    @State private var last: CGFloat?
    @State private var isMoving = false
    @State private var going: Task<Void, Never>?
    @State private var hasRepeated = false
    /// The arrow under the finger.
    @State private var pressed: VerticalEdge?

    var body: some View {
        GeometryReader { space in
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
            VStack(spacing: 0) {
                Icon(.up, size: 24).foregroundStyle(pressed == .top ? Theme.light : Theme.text)
                Spacer(minLength: 0)
                Text("Scorri").type(.key).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Icon(.down, size: 24).foregroundStyle(pressed == .bottom ? Theme.light : Theme.text)
            }
            .padding(.vertical, 12)
            .frame(width: space.size.width, height: space.size.height)
            .background {
                shape.fill(LinearGradient(colors: last == nil ? [Theme.keyTop, Theme.keyBottom] : [Color(hex: 0x17408F), Color(hex: 0x102E6C)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .overlay { shape.strokeBorder(last == nil ? Theme.keyEdge : Theme.light, lineWidth: 1) }
            .contentShape(shape)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { move($0, height: space.size.height) }
                .onEnded { end($0, height: space.size.height) })
        }
        .onDisappear { going?.cancel() }
        .accessibilityElement()
        .accessibilityLabel("Scorri")
        .accessibilityHint("Gira la rotella del mouse")
        .accessibilityAdjustableAction { hand.notch(up: $0 == .increment) }
    }

    private func move(_ drag: DragGesture.Value, height: CGFloat) {
        guard let last else {
            hand.stopWheel()
            self.last = drag.location.y
            isMoving = false
            hasRepeated = false
            let up = drag.startLocation.y < height / 2
            pressed = up ? .top : .bottom
            going = Task {
                try? await Task.sleep(for: .milliseconds(350))
                while !Task.isCancelled {
                    hasRepeated = true
                    hand.notch(up: up)
                    try? await Task.sleep(for: .milliseconds(110))
                }
            }
            return
        }
        if !isMoving {
            guard abs(drag.translation.height) > 5 else { return }
            isMoving = true
            pressed = nil
            going?.cancel()
        } else {
            hand.turn(CGSize(width: 0, height: drag.location.y - last))
        }
        self.last = drag.location.y
    }

    private func end(_ drag: DragGesture.Value, height: CGFloat) {
        going?.cancel()
        if isMoving {
            hand.coast(CGSize(width: 0, height: drag.velocity.height))
        } else if !hasRepeated {
            Haptics.selection()
            hand.notch(up: drag.startLocation.y < height / 2)
        }
        last = nil
        isMoving = false
        pressed = nil
    }
}
