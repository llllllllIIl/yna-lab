import SwiftUI

/// Neon light in a Canvas. Three levels, never more: a coloured line, the index of a ruler, a tube.
extension GraphicsContext {
    /// Level 2: one bright line with a tight halo.
    func index(_ path: Path, width: CGFloat = 2.2, tone: Tone = .blue, strength: Double = 1) {
        halo(path, tone.deep, width: width * 3.6, blur: 3.6, opacity: 0.55 * strength)
        halo(path, tone.mid, width: width * 1.9, blur: 1.8, opacity: 0.75 * strength)
        stroke(path, with: .color(tone.core.opacity(strength)), style: .neon(width))
    }

    /// Level 3: a wide halo, a near halo, the coloured gas and its white-hot core.
    func tube(_ path: Path, width: CGFloat = 4, tone: Tone = .blue, halo strength: Double = 1) {
        halo(path, tone.deep, width: width * 3.4, blur: 13, opacity: 0.6 * strength)
        halo(path, tone.mid, width: width * 1.7, blur: 3.6, opacity: 0.8 * strength)
        stroke(path, with: .color(tone.body), style: .neon(width))
        stroke(path, with: .color(tone == .blue ? Theme.core : tone.core), style: .neon(width * 0.44))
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
    func glow(_ color: Color = Theme.blue, radius: CGFloat = 10, opacity: Double = 0.6) -> some View {
        shadow(color: color.opacity(opacity), radius: radius)
    }
}

/// A canvas that can draw a little outside its bounds, where the halo of the light goes.
struct LightCanvas: View {
    var bleed: CGFloat = 16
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

/// Ticks near the index are brighter and longer.
enum Falloff {
    static func gauss(_ distance: Double, _ sigma: Double) -> Double { exp(-(distance * distance) / (2 * sigma * sigma)) }
}
