import SwiftUI

/// The signature of the app: a graduated rule whose ticks wake up around a glowing index.
/// Used only where there is a position or a value.
struct Ruler: View, Animatable {
    /// 0…1
    var value: Double
    var ticks = 60
    var major = 10
    /// Lengths of the small and of the large ticks, and how much they grow near the index.
    var minorLength: CGFloat = 6
    var majorLength: CGFloat = 10
    var growth: CGFloat = 8
    /// How far from the index the ticks wake up, in points.
    var spread: CGFloat = 13
    var tone: Tone = .blue
    /// The ticks before the index are lit.
    var fills = true
    /// Only the ticks this near to the index are drawn.
    var reach: CGFloat?
    /// The ticks stand on the bottom edge or hang from the top one.
    var edge: VerticalEdge = .bottom
    /// nil: no index, nothing to point at.
    var indexLength: CGFloat? = 24
    var indexWidth: CGFloat = 2.6

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        LightCanvas { context, size in
            let x = size.width * CGFloat(min(1, max(0, value)))
            let base = edge == .bottom ? size.height : 0
            let direction: CGFloat = edge == .bottom ? -1 : 1
            for i in 0...max(1, ticks) {
                let tx = size.width * CGFloat(i) / CGFloat(max(1, ticks))
                let distance = abs(tx - x)
                if let reach, distance > reach { continue }
                let near: Double = indexLength == nil ? 0 : Falloff.gauss(Double(distance), Double(spread))
                let isMajor = i % major == 0
                let length = (isMajor ? majorLength : minorLength) + growth * CGFloat(near)
                let isLit = fills && indexLength != nil && tx <= x + 0.5
                let color = isLit ? Color(hex: 0x1766E8).mix(with: Theme.light, by: near) : Theme.tick.mix(with: Theme.light, by: near * 0.85)
                let fade: Double = reach.map { min(1, 1.15 - Double(distance / $0)) } ?? 1
                context.stroke(vertical(tx, base, base + direction * length), with: .color(color.opacity(fade)), lineWidth: isMajor ? 1.7 : 1.4)
            }
            guard let indexLength else { return }
            // On the bottom edge the index also sinks a little under the ticks.
            let from = edge == .bottom ? base + indexLength * 0.2 : 1
            context.index(vertical(x, from, from + direction * indexLength), width: indexWidth, tone: tone)
        }
        .accessibilityHidden(true)
    }

    private func vertical(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: x, y: from))
            path.addLine(to: CGPoint(x: x, y: to))
        }
    }
}

/// The same rule bent on an arc: gauges, the night before the next alarm.
struct ArcRuler: View, Animatable {
    /// 0…1; nil: no value, everything sleeps.
    var value: Double?
    /// Degrees, 0 at the top, clockwise.
    var from: Double
    var to: Double
    /// Intervals between ticks.
    var ticks: Int
    var major = 11
    /// The first long tick.
    var phase = 0
    var minorLength: CGFloat = 6
    var majorLength: CGFloat = 10
    var growth: CGFloat = 4
    /// Degrees.
    var spread: Double = 9
    var tone: Tone = .blue
    /// Centre and radius inside the view; by default the circle that fits.
    var center: UnitPoint = .center
    var radius: CGFloat?

    var animatableData: Double {
        get { value ?? 0 }
        set { if value != nil { value = newValue } }
    }

    var body: some View {
        LightCanvas { context, size in
            let r = radius ?? min(size.width, size.height) / 2
            let c = CGPoint(x: size.width * center.x, y: size.height * center.y)
            func spoke(_ angle: Double, _ outer: CGFloat, _ inner: CGFloat) -> Path {
                let a = angle * .pi / 180
                let dx: Double = sin(a), dy: Double = -cos(a)
                let direction = CGPoint(x: dx, y: dy)
                return Path { path in
                    path.move(to: CGPoint(x: c.x + direction.x * outer, y: c.y + direction.y * outer))
                    path.addLine(to: CGPoint(x: c.x + direction.x * inner, y: c.y + direction.y * inner))
                }
            }
            let position = value.map { from + (to - from) * min(1, max(0, $0)) }
            for i in 0...ticks {
                let angle = from + (to - from) * Double(i) / Double(ticks)
                let near = position.map { Falloff.gauss(angle - $0, spread) } ?? 0
                let isMajor = i % major == phase
                let length = (isMajor ? majorLength : minorLength) + growth * CGFloat(near)
                var color = Theme.tick.mix(with: Theme.light, by: near * 0.8)
                if let position, angle <= position + 0.01 {
                    let along = (angle - from) / max(1, position - from)
                    color = Color(hex: 0x0C49D8).mix(with: Theme.neon, by: along).mix(with: Theme.light, by: near)
                }
                context.stroke(spoke(angle, r, r - length), with: .color(color), lineWidth: isMajor ? 1.8 : 1.5)
            }
            if let position { context.index(spoke(position, r + 4, r - 14), tone: tone) }
        }
        .accessibilityHidden(true)
    }
}
