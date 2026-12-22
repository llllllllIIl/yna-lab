import SwiftUI

struct TalkingFace: View {
    let image: UIImage
    let g: AvatarGeometry
    let size: CGFloat
    /// 0…1 loudness heard right now (CallAudioEngine.mouthLevel).
    let level: () -> Double
    @State private var motion = FaceMotion()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation) { context in
            let f = motion.frame(at: context.date.timeIntervalSinceReferenceDate, level: level(), still: still)
            Image(uiImage: image)
                .resizable().scaledToFill()
                .frame(width: size, height: size)
                .layerEffect(shader(f), maxSampleOffset: CGSize(width: size * 0.15, height: size * 0.15))
                .scaleEffect(1.05 + f.breath)
                .rotationEffect(.degrees(f.tilt))
                .offset(x: f.x * size, y: f.y * size)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
    }

    private func shader(_ f: FaceMotion.Frame) -> Shader {
        let half = g.mouthWidth / 2
        let chin = max(0.05, g.chinY - g.mouthCenter.y)
        let nose = max(0.03, g.mouthCenter.y - (g.noseY ?? g.mouthCenter.y - chin * 0.6))
        let a = g.leftEye, b = g.rightEye
        let blink = a != nil && b != nil ? f.blink : 0
        func eye(_ e: AvatarGeometry.Eye?) -> Shader.Argument {
            .float4((e?.x ?? 0) * size, (e?.y ?? 0) * size, (e?.halfWidth ?? 0.01) * size, (e?.top ?? 0) * size)
        }
        return ShaderLibrary.talkingFace(
            .float4(g.mouthCenter.x * size, g.mouthCenter.y * size, half * size, (g.lipSag ?? 0) * size),
            .float4(chin * size, max(g.jawWidth / 2, half * 1.6) * size, nose * size, min(half, chin * 0.36) * size),
            eye(a), eye(b),
            .float2((a?.bottom ?? 0) * size, (b?.bottom ?? 0) * size),
            .float3(f.open, blink, Double(g.roll ?? 0)))
    }
}

/// Smooths the mouth, decides blinks, adds a little life. Not observable: TimelineView already redraws.
final class FaceMotion {
    struct Frame { var open = 0.0, blink = 0.0, tilt = 0.0, x = 0.0, y = 0.0, breath = 0.0 }
    private var last = 0.0, open = 0.0, nextBlink = 0.0

    func frame(at t: Double, level: Double, still: Bool) -> Frame {
        let dt = last == 0 ? 0.016 : min(0.1, max(0.001, t - last))
        last = t
        let target = min(0.75, level * 0.85)
        open += (target - open) * (1 - exp(-dt / (target > open ? 0.035 : 0.11)))
        if nextBlink == 0 || t > nextBlink + 1 { nextBlink = t + .random(in: 1...3) }

        var f = Frame()
        f.open = open < 0.02 ? 0 : open
        let b = (t - nextBlink) / 0.15                        // 150 ms, closes faster than it opens
        if b >= 0 && b < 1 { f.blink = b < 0.4 ? b / 0.4 : 1 - (b - 0.4) / 0.6 }
        if b >= 1 { nextBlink = t + (Double.random(in: 0...1) < 0.12 ? 0.18 : .random(in: 2.5...5.5)) }
        guard !still else { return f }
        f.tilt = 0.5 * sin(t * 0.61) + 0.3 * sin(t * 1.07 + 1) + open * 0.4 * sin(t * 2.3)
        f.x = 0.004 * sin(t * 0.43)
        f.y = 0.003 * sin(t * 0.71 + 2) - open * 0.004
        f.breath = 0.006 * sin(t * 2 * .pi / 4.2)
        return f
    }
}
