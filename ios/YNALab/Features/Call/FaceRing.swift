import SwiftUI

/// Claude's face in its ring of light. The ring says how the call is going, the mouth follows the voice.
struct FaceRing: View, Animatable {
    enum Mood {
        case connecting, listening, thinking, speaking
        /// Claude asked something and waits.
        case waiting
        case muted, problem
    }

    /// Of the face; the ring needs 1.52 times this around the centre.
    var radius: CGFloat
    var mood: Mood
    /// The voice now, 0…1, asked at every frame: Claude's while speaking, the user's while listening.
    var level: () -> Double = { 0 }
    /// Another face than the one of the calls, while the user chooses.
    var face: Face?
    /// One fixed instant of the face, for the pictures.
    var pose: FacePose?

    @Environment(AvatarStore.self) private var avatar

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    var body: some View {
        ZStack {
            RingTicks(radius: radius, mood: mood, level: level)
            RingTube(radius: radius, light: mood.isLit ? 1 : 0, halo: mood == .speaking ? 1 : 0.6)
                .animation(.easeOut(duration: 0.25), value: mood)
            if mood == .speaking { RingBreath(radius: radius, level: level) }
            if let period = mood.turn { RingArc(radius: radius, period: period) }
            if mood == .problem { problemMark }
            TalkingFace(face: face ?? avatar.face, size: radius * 2, isSpeaking: mood == .speaking, level: level, pose: pose)
                .overlay { Theme.night.opacity(mood == .muted || mood == .problem ? 0.35 : 0) }
                .animation(.easeOut(duration: 0.25), value: mood)
                .clipShape(Circle().inset(by: 1))
        }
        .frame(width: radius * 3.04, height: radius * 3.04)
        .accessibilityElement()
        .accessibilityLabel("Volto di Claude")
    }

    private var problemMark: some View {
        LightCanvas { context, size in
            context.index(Path { path in
                path.move(to: CGPoint(x: size.width / 2, y: 1.5))
                path.addLine(to: CGPoint(x: size.width / 2, y: size.height - 1.5))
            }, width: 3, tone: .red)
        }
        .frame(width: 8, height: 14 * radius / 66 + 4)
        .offset(y: -radius - (14 * radius / 66 - 4) / 2)
    }
}

extension FaceRing.Mood {
    /// The whole tube is on; otherwise it is glass.
    var isLit: Bool {
        switch self {
        case .listening, .speaking, .waiting: true
        case .connecting, .thinking, .muted, .problem: false
        }
    }

    /// Seconds for one turn of the arc of light; nil: nothing turns.
    var turn: Double? {
        switch self {
        case .connecting: 1.2
        case .thinking: 2.4
        default: nil
        }
    }

    /// Something in the ring moves by itself or with a voice.
    fileprivate var isMoving: Bool {
        switch self {
        case .connecting, .listening, .thinking, .speaking: true
        case .waiting, .muted, .problem: false
        }
    }
}

/// The angle of the light that goes around, the same for the arc and for the ticks beside it.
private enum Turn {
    static func degrees(at time: Double, period: Double) -> Double {
        time.truncatingRemainder(dividingBy: period) / period * 360
    }
}

private struct RingTube: View, Animatable {
    var radius: CGFloat
    var light: Double
    var halo: Double

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<Double, Double>> {
        get { AnimatablePair(radius, AnimatablePair(light, halo)) }
        set {
            radius = newValue.first
            light = newValue.second.first
            halo = newValue.second.second
        }
    }

    var body: some View {
        let width = RingSize.tube(radius)
        LightCanvas(bleed: 44) { context, size in
            let circle = Path(ellipseIn: CGRect(origin: .zero, size: size))
            if light < 1 { context.glass(circle, width: min(3.2, width)) }
            if light > 0 {
                context.opacity = light
                context.tube(circle, width: width, halo: halo)
            }
        }
        .frame(width: radius * 2 + 4, height: radius * 2 + 4)
    }
}

private enum RingSize {
    static func tube(_ radius: CGFloat) -> CGFloat { 3.4 * (radius / 66).squareRoot() }
}

/// 120 ticks, 3 degrees each, drawn in one go.
private struct RingTicks: View {
    let radius: CGFloat
    let mood: FaceRing.Mood
    let level: () -> Double

    @State private var trail = VoiceTrail()
    @Environment(\.isInFront) private var isInFront
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: FrameRate.interval, paused: !mood.isMoving || reduceMotion || !isInFront || phase != .active)) { time in
            let ticks = heights(at: time.date.timeIntervalSinceReferenceDate)
            Canvas { context, size in draw(ticks, in: &context, size) }
        }
        .frame(width: radius * 3.04, height: radius * 3.04)
        .allowsHitTesting(false)
    }

    /// 0…1 for each of the 120 ticks, clockwise from the top.
    private func heights(at time: Double) -> [Double] {
        if let period = mood.turn {
            let head = reduceMotion ? 0 : Turn.degrees(at: time, period: period)
            return (0..<120).map { i in
                let angle = abs((Double(i) * 3 - head + 540).truncatingRemainder(dividingBy: 360) - 180)
                return 0.7 * Falloff.gauss(angle, 17)
            }
        }
        let side: [Double]
        switch mood {
        case .speaking where !reduceMotion:
            let voice = trail.heights(at: time, level: level())
            side = voice.indices.map { 0.05 + voice[$0] * VoiceTrail.reach($0) * VoiceTrail.grain[$0] }
        case .listening where !reduceMotion:
            let voice = trail.heights(at: time, level: level())
            side = voice.indices.map { 0.16 + 0.55 * voice[$0] * VoiceTrail.reach($0) }
        case .speaking, .listening, .waiting:
            side = [Double](repeating: 0.16, count: VoiceTrail.count)
        default:
            side = [Double](repeating: 0, count: VoiceTrail.count)
        }
        return (0..<120).map { side[$0 <= 60 ? $0 : 120 - $0] }
    }

    private func draw(_ ticks: [Double], in context: inout GraphicsContext, _ size: CGSize) {
        let k = radius / 66
        let style = StrokeStyle(lineWidth: 1.9 * k.squareRoot(), lineCap: .round)
        let isDark = mood == .muted || mood == .problem || mood == .connecting
        for (i, height) in ticks.enumerated() {
            let angle = Double(i) * .pi / 60
            let direction = CGPoint(x: sin(angle), y: -cos(angle))
            let inner = radius + 9 * k, outer = radius + (12.5 + 22 * CGFloat(min(1, height))) * k
            var tick = Path()
            tick.move(to: CGPoint(x: size.width / 2 + direction.x * inner, y: size.height / 2 + direction.y * inner))
            tick.addLine(to: CGPoint(x: size.width / 2 + direction.x * outer, y: size.height / 2 + direction.y * outer))
            context.stroke(tick, with: .color(Self.color(height, isDark: isDark, turns: mood.turn != nil)), style: style)
        }
    }

    private static func color(_ height: Double, isDark: Bool, turns: Bool) -> Color {
        if isDark, height < 0.02 { return Color(hex: 0x294778) }
        let step = min(1, 1.3 * height + (turns ? 0 : 0.06))
        return colors[Int((step * Double(colors.count - 1)).rounded())]
    }

    /// From a tick that sleeps to one that is awake.
    private static let colors: [Color] = (0...32).map { Color(hex: 0x2C5DB8).mix(with: Theme.light, by: Double($0) / 32) }
}

/// The arc of light that goes around while Claude connects or thinks.
private struct RingArc: View {
    let radius: CGFloat
    let period: Double
    @Environment(\.isInFront) private var isInFront
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: FrameRate.interval, paused: !isInFront || phase != .active)) { time in
            let now = time.date.timeIntervalSinceReferenceDate
            let pulse: Double = 0.7 + 0.3 * sin(now * 2 * .pi / period)
            Arc(radius: radius)
                .equatable()
                .rotationEffect(.degrees(reduceMotion ? 0 : Turn.degrees(at: now, period: period)))
                .opacity(reduceMotion ? pulse : 1)
        }
    }

    /// Drawn once, then only turned.
    private struct Arc: View, Equatable {
        let radius: CGFloat

        var body: some View {
            LightCanvas(bleed: 44) { context, size in
                let path = Path { path in
                    path.addArc(center: CGPoint(x: size.width / 2, y: size.height / 2), radius: size.width / 2,
                                startAngle: .degrees(-124), endAngle: .degrees(-56), clockwise: false)
                }
                context.tube(path, width: min(3, RingSize.tube(radius)))
            }
            .frame(width: radius * 2 + 4, height: radius * 2 + 4)
        }
    }
}

/// With Reduce Motion the ticks stay still and the voice is in the strength of the halo.
private struct RingBreath: View {
    let radius: CGFloat
    let level: () -> Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInFront) private var isInFront
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !isInFront || phase != .active)) { _ in
                Circle()
                    .stroke(Theme.electric, lineWidth: 9)
                    .blur(radius: 9)
                    .opacity(min(1, level()))
            }
            .frame(width: radius * 2 + 4, height: radius * 2 + 4)
        }
    }
}
