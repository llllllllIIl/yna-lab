import SwiftUI

/// The call over what covers the tabs, such as the remote screen: only the face, at one side, wherever the user drags it.
struct CallChip: View {
    static let size: CGFloat = 56

    @Environment(CallCenter.self) private var call
    /// Kept here and only saved outside: a change of `@AppStorage` does not follow the animation, and the face jumped
    /// off the screen before coming back.
    @State private var isOnRight = UserDefaults.standard.bool(forKey: "callChipOnRight")
    /// Of the free height.
    @State private var height = UserDefaults.standard.object(forKey: "callChipHeight") as? Double ?? 0.42
    @State private var drag = CGSize.zero

    var body: some View {
        GeometryReader { space in
            let free = CGSize(width: space.size.width - Self.size - 8, height: space.size.height - Self.size)
            let place = CGPoint(x: isOnRight ? free.width + 4 : 4, y: free.height * height)
            Button { call.isExpanded = true } label: { face }
                .buttonStyle(.plain)
                .accessibilityLabel("Torna alla chiamata")
                .accessibilityValue(CallBar.state(call.scene))
                .offset(x: place.x + drag.width, y: place.y + drag.height)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { drag = $0.translation }
                        .onEnded { value in
                            let end = CGPoint(x: place.x + value.predictedEndTranslation.width, y: place.y + value.translation.height)
                            withAnimation(Theme.Motion.panel) {
                                drag = .zero
                                isOnRight = end.x > free.width / 2
                                height = free.height > 0 ? min(1, max(0, end.y / free.height)) : 0
                            }
                            UserDefaults.standard.set(isOnRight, forKey: "callChipOnRight")
                            UserDefaults.standard.set(height, forKey: "callChipHeight")
                        })
        }
    }

    private var face: some View {
        let scene = call.scene
        let mood = FaceRing.Mood(scene)
        let needsAnswer = scene.approval != nil && scene.approval?.outcome == nil
        return FaceRing(radius: 17, mood: mood, level: mood == .speaking ? call.meter.claude : call.meter.user)
            .frame(width: Self.size, height: Self.size)
            .background { Circle().fill(Theme.bar.opacity(0.94)) }
            .overlay { Circle().strokeBorder(needsAnswer ? Theme.violet : Theme.liveEdge, lineWidth: needsAnswer ? 2 : 1) }
            .contentShape(Circle())
    }
}
