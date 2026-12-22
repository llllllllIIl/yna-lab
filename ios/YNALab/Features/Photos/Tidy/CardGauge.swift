import SwiftUI

/// The edge of the card that becomes a tube of light. It begins in the middle of the side that stays on the screen, runs both ways
/// and closes when the threshold is reached.
struct CardGauge: Shape {
    /// 0…1, 1 is the closed loop.
    var progress: CGFloat
    /// Where the card is going: the light begins on the opposite side.
    var side: SwipeSide
    var radius: CGFloat = Theme.Radius.panel

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let half = min(max(progress, 0), 1) / 2
        guard half > 0 else { return Path() }
        let full = outline(rect)
        if half >= 0.5 { return full }
        var out = full.trimmedPath(from: 0, to: half)
        out.addPath(full.trimmedPath(from: 1 - half, to: 1))
        return out
    }

    private func outline(_ r: CGRect) -> Path {
        let start: CGPoint, corners: [CGPoint]
        let topLeft = CGPoint(x: r.minX, y: r.minY), topRight = CGPoint(x: r.maxX, y: r.minY)
        let bottomLeft = CGPoint(x: r.minX, y: r.maxY), bottomRight = CGPoint(x: r.maxX, y: r.maxY)
        switch side {
        case .left, .none: (start, corners) = (CGPoint(x: r.maxX, y: r.midY), [bottomRight, bottomLeft, topLeft, topRight])
        case .right: (start, corners) = (CGPoint(x: r.minX, y: r.midY), [bottomLeft, bottomRight, topRight, topLeft])
        case .up: (start, corners) = (CGPoint(x: r.midX, y: r.maxY), [bottomRight, topRight, topLeft, bottomLeft])
        }
        var path = Path()
        path.move(to: start)
        for (place, corner) in corners.enumerated() {
            path.addArc(tangent1End: corner, tangent2End: place < 3 ? corners[place + 1] : start, radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

/// A heart bent from the same glass as the letters.
struct HeartOutline: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.5, 1))
        path.addCurve(to: p(0, 0.31), control1: p(0.2, 0.76), control2: p(0, 0.55))
        path.addCurve(to: p(0.27, 0), control1: p(0, 0.13), control2: p(0.12, 0))
        path.addCurve(to: p(0.5, 0.17), control1: p(0.37, 0), control2: p(0.45, 0.06))
        path.addCurve(to: p(0.73, 0), control1: p(0.55, 0.06), control2: p(0.63, 0))
        path.addCurve(to: p(1, 0.31), control1: p(0.88, 0), control2: p(1, 0.13))
        path.addCurve(to: p(0.5, 1), control1: p(1, 0.55), control2: p(0.8, 0.76))
        path.closeSubpath()
        return path
    }
}

/// What appears on a card while it is being pulled: the light along its edge, the word, a shade under it and a wash of the same colour.
struct CardStamp: View {
    let node: CardNode
    let size: CGSize

    var body: some View {
        let signal = node.signal
        if signal.side != .none, signal.amount > 0 {
            let tone: Tone = signal.side == .left ? .red : .blue
            ZStack(alignment: signal.side == .left ? .topTrailing : signal.side == .right ? .topLeading : .bottom) {
                Color.clear
                Group {
                    // Going up it is the lower edge that stays on the screen.
                    shade.scaleEffect(y: signal.side == .up ? -1 : 1)
                    wash(signal.side).opacity(signal.amount)
                }
                .opacity(min(1, signal.amount * 2))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                word(signal.side, tone)
                    .opacity(min(1, 0.25 + signal.amount))
                    .padding(26 * scale)
                Tube(shape: CardGauge(progress: signal.amount, side: signal.side), width: 4, tone: tone)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The word is 42 high, less only on a card too narrow for it.
    private var scale: CGFloat { min(1, (size.width - 44) / TubeLetters.width("ELIMINA", height: 42)) }

    @ViewBuilder
    private func word(_ side: SwipeSide, _ tone: Tone) -> some View {
        if side == .up {
            Tube(shape: HeartOutline(), width: 3.6, tone: tone).frame(width: 52, height: 46)
        } else {
            TubeText(text: side == .left ? "ELIMINA" : "TIENI", height: 42 * scale, tone: tone)
        }
    }

    private var shade: some View {
        let night = Color(hex: 0x020512)
        return LinearGradient(stops: [
            .init(color: night.opacity(0.72), location: 0),
            .init(color: night.opacity(0.4), location: 84 / max(size.height, 160)),
            .init(color: night.opacity(0), location: min(1, 160 / max(size.height, 160))),
        ], startPoint: .top, endPoint: .bottom)
    }

    private func wash(_ side: SwipeSide) -> some View {
        let color = side == .left ? Color(hex: 0xFF1450, opacity: 0.36) : Color(hex: 0x0A5AFF, opacity: 0.36)
        let (from, to): (UnitPoint, UnitPoint) = switch side {
        case .right: (.trailing, .leading)
        case .up: (.top, .bottom)
        default: (.leading, .trailing)
        }
        return LinearGradient(stops: [.init(color: color, location: 0), .init(color: color.opacity(0), location: 0.55)], startPoint: from, endPoint: to)
    }
}
