import SwiftUI

/// While something is being read for the first time: the shape of what will come, crossed by one light.
/// Nothing is shown for the first 0.3 seconds. Old content, when there is some, is better than this.
struct LoadingRows: View {
    var rows = 3
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 14) {
                    LoadingBlock().frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 9) {
                        LoadingBlock().frame(width: [150, 200, 120][row % 3], height: 14)
                        LoadingBlock(isFaint: true).frame(width: [210, 130, 180][row % 3], height: 11)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 14)
                Hairline().padding(.leading, 38)
            }
        }
        .modifier(CrossingLight())
        .opacity(isShown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 0.2)) { isShown = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Caricamento")
    }
}

struct LoadingBlock: View {
    var isFaint = false

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(isFaint ? Color(hex: 0x0D1F48) : Color(hex: 0x12295C))
    }
}

struct CrossingLight: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInFront) private var isInFront

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                GeometryReader { space in
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !isInFront)) { time in
                        let t = CGFloat(time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4)
                        LinearGradient(colors: [.clear, Theme.light.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 120)
                            .offset(x: (space.size.width + 240) * t - 180)
                    }
                }
                .mask { content }
                .allowsHitTesting(false)
            }
        }
    }
}
