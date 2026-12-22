import SwiftUI

/// The photos around the one in front: the ones already decided, with their mark, and the next ones.
/// Touching one already decided brings it back.
struct FilmStrip: View {
    static let height: CGFloat = 53

    let session: TidySession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            let reach = Int(space.size.width / 2 / 45) + 1
            ZStack {
                ForEach(session.strip(around: reach)) { frame in
                    StripFrame(frame: frame, engine: session.engine) { session.goBack(to: frame.id) }
                        .position(x: space.size.width / 2 + Self.offset(frame.place), y: Self.height / 2)
                        .zIndex(frame.place == 0 ? 1 : 0)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: session.current?.id)
        }
        .frame(height: Self.height)
        .clipped()
        .accessibilityHidden(true)
    }

    /// The one in front is 50 wide, the others 38, with 7 between them.
    static func offset(_ place: Int) -> CGFloat {
        place == 0 ? 0 : (place > 0 ? 1 : -1) * (51 + CGFloat(abs(place) - 1) * 45)
    }
}

private struct StripFrame: View {
    let frame: TidySession.Frame
    let engine: DeckEngine
    let back: () -> Void

    var body: some View {
        let isFront = frame.place == 0
        PhotoThumb(id: frame.id, size: CGSize(width: 50, height: 50))
            .clipShape(RoundedRectangle(cornerRadius: isFront ? 8 : 9, style: .continuous))
            .opacity(isFront ? 1 : frame.choice == .bin ? 0.4 : frame.place > 0 ? 0.8 : 1)
            .overlay {
                if isFront {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).inset(by: -1)
                        .stroke(engine.armed == .left ? Theme.red : Color(hex: 0x8FD8FF), lineWidth: 2)
                }
            }
            .scaleEffect(isFront ? 1 : 38 / 50)
            .frame(width: isFront ? 50 : 45, height: 50)
            .overlay(alignment: .bottom) {
                if let choice = frame.choice {
                    RoundedRectangle(cornerRadius: 1.5).fill(choice == .bin ? Theme.red : Theme.neon).frame(width: 22, height: 3).offset(y: 1.5)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if frame.place < 0 { back() } }
    }
}
