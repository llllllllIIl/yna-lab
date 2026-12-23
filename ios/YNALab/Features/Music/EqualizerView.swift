import SwiftUI

/// The curve that the finger bends, for the sound that reaches the phone.
struct EqualizerView: View {
    @Environment(MusicModel.self) private var music
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The last band touched.
    @State private var band: Int?

    var body: some View {
        let isOn = music.equalizer.isOn
        VStack(spacing: 0) {
            PageHeader("Equalizzatore", subtitle: "Solo sull'audio del telefono", back: { router.music = [] }) {
                Toggle(isOn: Binding(get: { isOn }, set: { music.switchEqualizer($0) })) { Color.clear.frame(width: 0, height: 0) }
                    .toggleStyle(.neon)
                    .fixedSize()
                    .accessibilityLabel("Equalizzatore")
            }
            GeometryReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        readout.padding(.horizontal, Theme.margin).padding(.top, 14)
                        CurveEditor(band: $band)
                            // It takes the room that is left, within what a finger can use well.
                            .frame(height: min(430, max(300, space.size.height - 334)))
                            .padding(.top, 26)
                            .disabled(!isOn)
                        Group {
                            presets.padding(.top, 20)
                            keys.padding(.top, 16)
                            Text("Tieni premuto «Senti l'originale» per il confronto.").type(.secondary).foregroundStyle(Theme.text2)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 14)
                        }
                        .padding(.horizontal, Theme.margin)
                        .opacity(isOn ? 1 : 0.45)
                        .disabled(!isOn)
                    }
                    .padding(.bottom, 12)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .page()
        .onAppear {
            if LaunchOptions.step == "band" { band = 1 }
        }
        .onDisappear { music.hearsOriginal = false }
    }

    /// "+5 dB a 64 Hz", or the name of the preset.
    private var readout: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            if !music.equalizer.isOn {
                Text("Spento").type(.numeral(60)).foregroundStyle(Theme.text3)
            } else if music.hearsOriginal {
                Text("Originale").type(.numeral(60)).foregroundStyle(Theme.text)
            } else if let band {
                Text(EqMath.text(music.equalizer.gains[band])).type(.numeral(68)).foregroundStyle(Theme.text)
                    .contentTransition(.numericText(value: music.equalizer.gains[band]))
                Text("dB a \(EqMath.unit(band))").type(.numeral(24)).foregroundStyle(Theme.text2)
            } else {
                Text(music.equalizer.preset.name).type(.numeral(60)).foregroundStyle(Theme.text)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .frame(height: 82, alignment: .bottomLeading)
        .animation(Theme.Motion.press, value: music.equalizer.gains)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("readout")
    }

    private var presets: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(EqChoice.Preset.allCases, id: \.self) { preset in
                let isChosen = music.equalizer.preset == preset
                Button {
                    Haptics.soft()
                    band = nil
                    music.choose(preset)
                } label: {
                    VStack(spacing: 9) {
                        CurveIcon(gains: music.equalizer.gains(of: preset), isLit: true, color: isChosen ? .white : Theme.neon).frame(width: 42, height: 20)
                        Text(preset.name).type(.key).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.key(isChosen ? .chosen : .normal, height: 76))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private var keys: some View {
        HStack(spacing: 10) {
            Button {
                // With VoiceOver a key cannot be held: a few seconds of it.
                guard UIAccessibility.isVoiceOverRunning else { return }
                music.hearsOriginal = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    music.hearsOriginal = false
                }
            } label: { KeyLabel("Senti l'originale", .voice) }
                .buttonStyle(KeyStyle(kind: music.hearsOriginal ? .lit : .normal) { music.hearsOriginal = $0 })
            Button {
                Haptics.soft()
                band = nil
                music.resetEqualizer()
            } label: { KeyLabel("Azzera", .undo) }
                .buttonStyle(.key)
                .frame(width: 124)
        }
    }
}

// MARK: - The curve

/// Ten columns; the finger moves the value of the column it touched, wherever it touched it.
private struct CurveEditor: View {
    @Binding var band: Int?
    @Environment(MusicModel.self) private var music
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var motion = CurveMotion(gains: Array(repeating: 0, count: EqMath.bands.count))
    @State private var isMoving = false
    @State private var hold: Hold?
    @State private var lastTap: (band: Int, at: Date)?

    private struct Hold {
        let band: Int
        let gain: Double
        var hasMoved = false
    }

    var body: some View {
        let isOn = music.equalizer.isOn
        let gains = music.hearsOriginal ? Array(repeating: 0, count: EqMath.bands.count) : music.equalizer.gains
        GeometryReader { space in
            let grid = EqGrid(size: space.size)
            ZStack(alignment: .topLeading) {
                GridLines(grid: grid, band: isOn ? band : nil)
                TimelineView(.animation(paused: !isMoving)) { time in
                    let points = grid.points(motion.gains(at: time.date))
                    ZStack {
                        CurveArea(points: points, bottom: grid.bottom)
                            .fill(LinearGradient(stops: [
                                .init(color: Color(hex: 0x1F86FF, opacity: 0.55), location: 0.17),
                                .init(color: Color(hex: 0x1257E0, opacity: 0.2), location: 0.5),
                                .init(color: Color(hex: 0x1257E0, opacity: 0), location: 1),
                            ], startPoint: UnitPoint(x: 0, y: grid.top / space.size.height), endPoint: UnitPoint(x: 0, y: grid.bottom / space.size.height)))
                            .opacity(isOn ? 1 : 0)
                        Tube(shape: Curve(points: points), width: 4.4, light: isOn ? 1 : 0)
                        ForEach(EqMath.bands.indices, id: \.self) { i in
                            Handle(isTouched: isOn && band == i).position(points[i + 1])
                        }
                        .opacity(isOn ? 1 : 0.45)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: isOn)
                labels(grid, isOn: isOn)
                sliders(grid)
            }
            .contentShape(Rectangle())
            .highPriorityGesture(drag(grid), isEnabled: isOn)
        }
        .onAppear { motion = CurveMotion(gains: gains) }
        .onChange(of: gains) { _, new in follow(new) }
    }

    /// The finger is followed at once; a preset arrives as a wave from the low notes to the high ones.
    private func follow(_ gains: [Double]) {
        guard hold == nil, !reduceMotion else {
            motion = CurveMotion(gains: gains)
            isMoving = false
            return
        }
        motion = CurveMotion(from: motion.gains(at: Date()), to: gains, start: Date())
        isMoving = true
        let mine = motion
        Task {
            try? await Task.sleep(for: .seconds(CurveMotion.duration))
            if motion == mine { isMoving = false }
        }
    }

    private func drag(_ grid: EqGrid) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let now: Hold
                if let hold { now = hold } else {
                    now = Hold(band: grid.band(at: value.startLocation.x), gain: music.equalizer.gains[grid.band(at: value.startLocation.x)])
                    if band != now.band { Haptics.selection() }
                    band = now.band
                    Haptics.prepare()
                }
                hold = now
                guard now.hasMoved || abs(value.translation.height) > 3 else { return }
                hold?.hasMoved = true
                let gain = min(EqMath.limit, max(-EqMath.limit, (now.gain - Double(value.translation.height / grid.decibel)).rounded()))
                guard gain != music.equalizer.gains[now.band] else { return }
                if gain == 0 { Haptics.threshold() } else { Haptics.selection() }
                music.setBand(now.band, to: gain)
            }
            .onEnded { _ in
                guard let ended = hold else { return }
                hold = nil
                guard !ended.hasMoved else { return lastTap = nil }
                // Two taps on a column bring it back to zero.
                if let tap = lastTap, tap.band == ended.band, Date().timeIntervalSince(tap.at) < 0.4 {
                    lastTap = nil
                    Haptics.threshold()
                    music.setBand(ended.band, to: 0)
                } else {
                    lastTap = (ended.band, Date())
                }
            }
    }

    private func labels(_ grid: EqGrid, isOn: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(EqMath.bands.indices, id: \.self) { i in
                Text(EqMath.name(i)).type(.key)
                    .foregroundStyle(isOn && band == i ? Theme.light : Theme.text2)
                    .position(x: grid.x(i), y: grid.bottom + 28)
            }
            Text("+12 dB").type(.tag).foregroundStyle(Theme.text3).position(x: grid.size.width - Theme.margin - 22, y: grid.top - 12)
            Text("−12 dB").type(.tag).foregroundStyle(Theme.text3).position(x: grid.size.width - Theme.margin - 22, y: grid.bottom + 9)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .opacity(isOn ? 1 : 0.45)
        .accessibilityHidden(true)
    }

    /// For VoiceOver and for the tests: ten sliders over the columns.
    private func sliders(_ grid: EqGrid) -> some View {
        ForEach(EqMath.bands.indices, id: \.self) { i in
            Color.clear
                .frame(width: grid.step, height: grid.bottom - grid.top)
                .accessibilityElement()
                .accessibilityLabel(EqMath.bands[i] >= 1000 ? "\(Int(EqMath.bands[i] / 1000)) chilohertz" : "\(Int(EqMath.bands[i])) hertz")
                .accessibilityValue(EqMath.spoken(music.equalizer.gains[i]))
                .accessibilityAdjustableAction { direction in
                    band = i
                    music.setBand(i, to: music.equalizer.gains[i] + (direction == .increment ? 1 : -1))
                }
                .accessibilityIdentifier("band-\(i)")
                .position(x: grid.x(i), y: (grid.top + grid.bottom) / 2)
        }
    }
}

/// Where values and frequencies are on the page.
struct EqGrid: Equatable {
    let size: CGSize
    let top: CGFloat = 20
    /// Between two columns.
    var step: CGFloat { (size.width - 60) / 9 }
    var bottom: CGFloat { size.height - 40 }
    /// Height of one dB.
    var decibel: CGFloat { (bottom - top) / 24 }

    func x(_ band: Int) -> CGFloat { 30 + step * CGFloat(band) }
    func y(_ gain: Double) -> CGFloat { top + CGFloat(EqMath.limit - gain) * decibel }
    func band(at x: CGFloat) -> Int { min(9, max(0, Int(((x - 30) / step).rounded()))) }

    /// The ten values, and one more on each side so that the light runs off the screen.
    func points(_ gains: [Double]) -> [CGPoint] {
        guard let first = gains.first, let last = gains.last else { return [] }
        return [CGPoint(x: -30, y: y(first * 0.7))] + gains.enumerated().map { CGPoint(x: x($0.offset), y: y($0.element)) }
            + [CGPoint(x: size.width + 30, y: y(last * 0.7))]
    }
}

/// From one curve to another: every band starts a little after the one before.
struct CurveMotion: Equatable {
    private let from: [Double]
    private let to: [Double]
    private let start: Date?

    static let delay = 0.025
    static let duration = 1.0
    private static let spring = Spring(response: 0.34, dampingRatio: 0.8)

    init(gains: [Double]) { (from, to, start) = (gains, gains, nil) }

    init(from: [Double], to: [Double], start: Date) {
        self.from = from.count == to.count ? from : to
        self.to = to
        self.start = start
    }

    func gains(at date: Date) -> [Double] {
        guard let start else { return to }
        let time = date.timeIntervalSince(start)
        guard time < Self.duration else { return to }
        return to.indices.map { i in
            let own = time - Self.delay * Double(i)
            return own <= 0 ? from[i] : from[i] + Self.spring.value(target: to[i] - from[i], initialVelocity: 0, time: own)
        }
    }
}

/// A smooth line that never goes past a value the user did not choose.
struct Curve: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for i in 0..<(points.count - 1) {
                let a = points[max(i - 1, 0)], b = points[i], c = points[i + 1], d = points[min(i + 2, points.count - 1)]
                let low = min(b.y, c.y), high = max(b.y, c.y)
                path.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: min(max(b.y + (c.y - a.y) / 6, low), high)),
                              control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: min(max(c.y - (d.y - b.y) / 6, low), high)))
            }
        }
    }
}

private struct CurveArea: Shape {
    let points: [CGPoint]
    let bottom: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Curve(points: points).path(in: rect)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: bottom))
        path.addLine(to: CGPoint(x: first.x, y: bottom))
        path.closeSubpath()
        return path
    }
}

private struct GridLines: View {
    let grid: EqGrid
    let band: Int?

    var body: some View {
        LightCanvas { context, size in
            for gain in stride(from: -12.0, through: 12, by: 6) {
                let y = grid.y(gain)
                let line = Path { path in
                    path.move(to: CGPoint(x: Theme.margin, y: y))
                    path.addLine(to: CGPoint(x: size.width - Theme.margin, y: y))
                }
                context.stroke(line, with: .color(Theme.hairline.opacity(gain == 0 ? 1 : 0.7)),
                               style: gain == 0 ? StrokeStyle(lineWidth: 1.4) : StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            for i in EqMath.bands.indices where i != band {
                context.stroke(vertical(grid.x(i), grid.top, grid.bottom), with: .color(Theme.hairline.opacity(0.7)), lineWidth: 1)
            }
            guard let band else { return }
            // The column being used: its index, and a tick for every dB.
            let x = grid.x(band)
            for step in 0...24 {
                let y = grid.top + CGFloat(step) * grid.decibel, isLong = step % 6 == 0
                for side: CGFloat in [-1, 1] {
                    let from = x + side * 13, to = from + side * (isLong ? 15 : 8)
                    context.stroke(Path { path in
                        path.move(to: CGPoint(x: from, y: y))
                        path.addLine(to: CGPoint(x: to, y: y))
                    }, with: .color(Theme.tick), lineWidth: isLong ? 1.7 : 1.4)
                }
            }
            context.index(vertical(x, grid.top, grid.bottom), width: 2)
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

private struct Handle: View {
    let isTouched: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: isTouched ? 5.5 : 3, style: .continuous)
            .fill(isTouched ? Color(hex: 0xF2FAFF) : Theme.core)
            .overlay {
                if !isTouched { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color(hex: 0x0A3EA8), lineWidth: 1.5) }
            }
            .overlay { if isTouched { Capsule().fill(Color(hex: 0x1766E8)).frame(width: 12, height: 2.4) } }
            .frame(width: isTouched ? 26 : 10, height: isTouched ? 16 : 10)
            .glow(radius: 8, opacity: isTouched ? 0.8 : 0)
            .animation(Theme.Motion.press, value: isTouched)
    }
}

/// The curve in miniature.
struct CurveIcon: View {
    let gains: [Double]
    let isLit: Bool
    var color = Theme.neon

    var body: some View {
        GeometryReader { space in
            let size = space.size
            let points = gains.enumerated().map { i, gain in
                CGPoint(x: size.width * CGFloat(i) / CGFloat(max(1, gains.count - 1)), y: size.height / 2 * (1 - CGFloat(gain / 9)))
            }
            Path { path in
                path.move(to: CGPoint(x: 0, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            }
            .stroke(Theme.hairline, lineWidth: 1)
            Curve(points: points).stroke(isLit ? color : Theme.text3, style: .neon(2.2)).glow(radius: 4, opacity: isLit ? 0.5 : 0)
        }
        .accessibilityHidden(true)
    }
}
