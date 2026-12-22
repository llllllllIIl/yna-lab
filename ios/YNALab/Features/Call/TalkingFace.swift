import SwiftUI

/// A face that speaks: the picture goes through the shader of TalkingFace.metal at every frame.
struct TalkingFace: View {
    let face: Face
    /// Side of the square, in points; whoever uses it cuts a circle.
    let size: CGFloat
    /// The mouth follows the voice only while Claude speaks.
    var isSpeaking = false
    var level: () -> Double = { 0 }
    /// One fixed instant, for the pictures.
    var pose: FacePose?

    @State private var motion = FaceMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInFront) private var isInFront
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TimelineView(.animation(minimumInterval: FrameRate.interval, paused: pose != nil || !isInFront || phase != .active)) { time in
            let now = time.date.timeIntervalSinceReferenceDate
            let instant = pose ?? motion.pose(at: now, level: isSpeaking ? level() : 0, isStill: reduceMotion)
            Image(uiImage: face.image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size, height: size)
                .layerEffect(Self.shader(face.geometry, size: size, pose: instant),
                             maxSampleOffset: CGSize(width: size * 0.2, height: size * 0.2),
                             isEnabled: face.geometry != nil)
                // A little larger than the circle, so that the head can move without showing the border of the picture.
                .scaleEffect(1.05 + instant.breath)
                .rotationEffect(.degrees(instant.tilt))
                .offset(x: instant.x * size, y: instant.y * size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static func shader(_ geometry: AvatarGeometry?, size: CGFloat, pose: FacePose) -> Shader {
        let g = geometry ?? .drawn
        let half = max(0.01, g.mouthWidth / 2)
        let chin = max(0.05, g.chinY - g.mouthCenter.y)
        let nose = max(0.03, g.mouthCenter.y - (g.noseY ?? g.mouthCenter.y - chin * 0.6))
        let largest = min(half, chin * 0.36)
        let canBlink = g.leftEye != nil && g.rightEye != nil
        let light = g.light
        func eye(_ eye: AvatarGeometry.Eye?) -> Shader.Argument {
            .float4((eye?.x ?? 0) * size, (eye?.y ?? 0) * size, (eye?.halfWidth ?? 0.01) * size, (eye?.above ?? 0.01) * size)
        }
        return ShaderLibrary.talkingFace(
            .float4(g.mouthCenter.x * size, g.mouthCenter.y * size, half * size, (g.lipSag ?? 0) * size),
            .float4(chin * size, max(g.jawWidth / 2, half * 1.6) * size, nose * size, largest * size),
            eye(g.leftEye), eye(g.rightEye),
            .float2((g.leftEye?.below ?? 0.01) * size, (g.rightEye?.below ?? 0.01) * size),
            .float4(g.mouthWidth > 0 ? pose.opening : 0, canBlink ? pose.lids : 0, Double(g.roll ?? 0), pose.shape),
            .float3(light[0], light[1], light[2]))
    }

    /// The first use of a shader compiles it: better at the start of the app than at the first word of a call.
    static func warmUp() {
        Task { try? await shader(nil, size: 100, pose: FacePose()).compile(as: .layerEffect) }
    }
}

/// How often what moves with the voice is drawn.
enum FrameRate {
    static var interval: Double { ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 / 30 : 1 / 60 }
}
