import SwiftUI

/// The signature of the app: a graduated rule whose ticks wake up around a glowing index.
/// Used only where there is a position or a value.
struct Ruler: View, Animatable {
    /// 0…1
    var value: Double
    var ticks: Int
    var major = 5
    /// Lengths of the small and of the large ticks, and how much they grow near the index.
    var minorLength: CGFloat = 5
    var majorLength: CGFloat = 9
    var growth: CGFloat = 6
    var spread: CGFloat = 14
    var tone: Tone = .blue
    /// The ticks before the index are lit.
    var fills = true
    /// Only the ticks this near to the index are drawn.
    var reach: CGFloat?
    /// The ticks hang from the top edge instead of being centred.
    var hangs = false
    var showsIndex = true

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        LightCanvas { context, size in
            let x = size.width * min(1, max(0, value))
            for i in 0...max(1, ticks) {
                let tx = size.width * CGFloat(i) / CGFloat(max(1, ticks))
                let distance = abs(tx - x)
                if let reach, distance > reach { continue }
                let near = Falloff.gauss(distance, spread)
                let isMajor = i % major == 0
                let length = (isMajor ? majorLength : minorLength) + growth * near
                let isLit = fills && tx <= x + 0.5
                let color = isLit ? Color(hex: 0x1766E8).mix(with: Theme.light, by: near) : Theme.tick.mix(with: Theme.light, by: near * 0.85)
                let fade = reach.map { min(1, 1.15 - distance / $0) } ?? 1
                let top = hangs ? 0 : (size.height - length) / 2
                let line = Path { $0.move(to: CGPoint(x: tx, y: top)); $0.addLine(to: CGPoint(x: tx, y: top + length)) }
                context.stroke(line, with: .color(color.opacity(fade)), lineWidth: isMajor ? 1.7 : 1.4)
            }
            guard showsIndex else { return }
            let half = (majorLength + growth) / 2 + 3
            let middle = size.height / 2
            let line = Path {
                $0.move(to: CGPoint(x: x, y: hangs ? 1 : middle - half))
                $0.addLine(to: CGPoint(x: x, y: hangs ? majorLength + growth + 1 : middle + half))
            }
            context.index(line, tone: tone)
        }
        .accessibilityHidden(true)
    }
}

/// The same rule bent on an arc: gauges, the way to the next alarm.
struct ArcRuler: View, Animatable {
    /// 0…1
    var value: Double
    /// Degrees, 0 at the top, clockwise.
    var from: Double
    var to: Double
    var ticks: Int
    var major = 5
    var minorLength: CGFloat = 6
    var majorLength: CGFloat = 10
    var growth: CGFloat = 4
    /// Degrees.
    var spread: Double = 9
    var tone: Tone = .blue
    var isOn = true
    /// Centre and radius inside the view; by default the circle that fits.
    var center: UnitPoint = .center
    var radius: CGFloat?

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        LightCanvas { context, size in
            let r = radius ?? min(size.width, size.height) / 2
            let c = CGPoint(x: size.width * center.x, y: size.height * center.y)
            func point(_ radius: CGFloat, _ degrees: Double) -> CGPoint {
                let a = degrees * .pi / 180
                return CGPoint(x: c.x + radius * sin(a), y: c.y - radius * cos(a))
            }
            let position = from + (to - from) * min(1, max(0, value))
            for i in 0...ticks {
                let angle = from + (to - from) * Double(i) / Double(ticks)
                let near = isOn ? Falloff.gauss(angle - position, spread) : 0
                let isMajor = i % major == 0
                let length = (isMajor ? majorLength : minorLength) + growth * near
                let color: Color
                if isOn, angle <= position + 0.01 {
                    let along = (angle - from) / max(1, position - from)
                    color = Color(hex: 0x0C49D8).mix(with: Theme.neon, by: along).mix(with: Theme.light, by: near)
                } else {
                    color = Theme.tick.mix(with: Theme.light, by: near * 0.8)
                }
                let line = Path { $0.move(to: point(r, angle)); $0.addLine(to: point(r - length, angle)) }
                context.stroke(line, with: .color(color), lineWidth: isMajor ? 1.8 : 1.5)
            }
            if isOn {
                context.index(Path { $0.move(to: point(r + 4, position)); $0.addLine(to: point(r - majorLength - 6, position)) }, tone: tone)
            }
        }
        .accessibilityHidden(true)
    }
}
