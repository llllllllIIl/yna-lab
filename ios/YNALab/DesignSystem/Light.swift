import SwiftUI

/// Neon light in a Canvas. Three levels, never more: a plain line, the index of a ruler, a tube.
extension GraphicsContext {
    /// Level 2: one bright line with a tight halo. Where you are, what is chosen, now.
    func index(_ path: Path, width: CGFloat = 2.2, tone: Tone = .blue, strength: Double = 1) {
        halo(path, tone.deep, width: width * 3.6, blur: 3.6, opacity: 0.55 * strength)
        halo(path, tone.mid, width: width * 1.9, blur: 1.8, opacity: 0.75 * strength)
        stroke(path, with: .color(tone.index.opacity(strength)), style: .neon(width))
    }

    /// Level 3: a wide halo, a near halo, the coloured gas and its white-hot core. One per screen.
    func tube(_ path: Path, width: CGFloat = 4, tone: Tone = .blue, halo strength: Double = 1) {
        halo(path, tone.deep, width: width * 3.4, blur: 13, opacity: 0.6 * strength)
        halo(path, tone.mid, width: width * 1.7, blur: 3.6, opacity: 0.8 * strength)
        stroke(path, with: .color(tone.body), style: .neon(width))
        stroke(path, with: .color(tone.core), style: .neon(width * 0.44))
    }

    /// The same tube, switched off.
    func glass(_ path: Path, width: CGFloat = 4) {
        stroke(path, with: .color(Color(hex: 0x4A6CAC)), style: .neon(width))
        stroke(path, with: .color(Color(hex: 0x071230)), style: .neon(max(0.5, width - 1.7)))
    }

    private func halo(_ path: Path, _ color: Color, width: CGFloat, blur: CGFloat, opacity: Double) {
        guard opacity > 0 else { return }
        drawLayer { layer in
            layer.addFilter(.blur(radius: blur))
            layer.stroke(path, with: .color(color.opacity(opacity)), style: .neon(width))
        }
    }
}

extension StrokeStyle {
    static func neon(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
}

extension View {
    /// The soft light around something that is on.
    func glow(_ color: Color = Theme.glow, radius: CGFloat = 10, opacity: Double = 0.6) -> some View {
        shadow(color: color.opacity(opacity), radius: radius)
    }
}

/// A canvas that can draw a little outside its bounds, where the halo of the light goes.
struct LightCanvas: View {
    let bleed: CGFloat
    let draw: (inout GraphicsContext, CGSize) -> Void

    init(bleed: CGFloat = 16, draw: @escaping (inout GraphicsContext, CGSize) -> Void) {
        self.bleed = bleed
        self.draw = draw
    }

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: bleed, y: bleed)
            draw(&context, CGSize(width: size.width - bleed * 2, height: size.height - bleed * 2))
        }
        .padding(-bleed)
        .allowsHitTesting(false)
    }
}

/// A shape drawn with a tube of light: the hero of a screen.
struct Tube<S: Shape>: View, Animatable {
    var shape: S
    var width: CGFloat = 4
    var tone: Tone = .blue
    /// 0 is the glass switched off, 1 fully lit.
    var light: Double = 1

    var animatableData: AnimatablePair<S.AnimatableData, Double> {
        get { AnimatablePair(shape.animatableData, light) }
        set {
            shape.animatableData = newValue.first
            light = newValue.second
        }
    }

    var body: some View {
        LightCanvas(bleed: 44) { context, size in
            let path = shape.path(in: CGRect(origin: .zero, size: size))
            if light < 1 { context.glass(path, width: width) }
            if light > 0 {
                context.opacity = min(1, light)
                context.tube(path, width: width, tone: tone)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The light that a hero throws on what is behind it.
struct FloorLight: View {
    var strength = 0.5

    var body: some View {
        EllipticalGradient(stops: [
            .init(color: Color(hex: 0x1256FF, opacity: strength), location: 0),
            .init(color: Color(hex: 0x1256FF, opacity: strength * 0.34), location: 0.45),
            .init(color: Color(hex: 0x1256FF, opacity: 0), location: 1),
        ], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The light that runs along a line while something is at work.
struct RunningLight: View {
    var length: CGFloat = 120
    /// Seconds for one crossing.
    var period = 2.2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInFront) private var isInFront

    var body: some View {
        if reduceMotion {
            Rectangle().fill(Theme.neon.opacity(0.6)).frame(height: 1)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !isInFront)) { time in
                Canvas { context, size in
                    let t = CGFloat(time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period)
                    let head: CGFloat = (size.width + length) * t
                    let line = CGRect(x: head - length, y: size.height / 2 - 1, width: length, height: 2)
                    let light = Gradient(colors: [Theme.neon.opacity(0), Theme.neon, Theme.core])
                    context.fill(Path(roundedRect: line, cornerRadius: 1),
                                 with: .linearGradient(light, startPoint: CGPoint(x: line.minX, y: 0), endPoint: CGPoint(x: line.maxX, y: 0)))
                }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
    }
}

/// Ticks near the index are brighter and longer.
enum Falloff {
    static func gauss(_ distance: Double, _ sigma: Double) -> Double { exp(-(distance * distance) / (2 * sigma * sigma)) }
}
