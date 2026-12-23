import SwiftUI

/// How busy the PC is: processor, memory and graphics card.
struct LoadRow: View {
    let open: (Load) -> Void
    @Environment(PCModel.self) private var pc
    @Environment(EventStream.self) private var events
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            RowGroup(inset: 14) {
                ForEach(Load.allCases) { load in
                    key(load) { LoadLine(load: load, value: value(load), isNearlyFull: pc.lastMinute.isNearlyFull(load)) }
                }
            }
        } else {
            HStack(spacing: 0) {
                ForEach(Load.allCases) { load in
                    key(load) { Gauge(load: load, value: value(load), isNearlyFull: pc.lastMinute.isNearlyFull(load)) }
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func key(_ load: Load, @ViewBuilder label: () -> some View) -> some View {
        Button { open(load) } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(load.name)
            .accessibilityValue(value(load).map { "\(Int(($0 * 100).rounded())) per cento" + (pc.lastMinute.isNearlyFull(load) ? ", quasi piena" : "") } ?? "nessun dato")
            .accessibilityHint("Mostra l'ultimo minuto")
            .accessibilityAddTraits(.isButton)
    }

    private func value(_ load: Load) -> Double? {
        guard events.isLive, let status = events.status else { return nil }
        return load.value(in: status)
    }
}

private struct Gauge: View {
    let load: Load
    let value: Double?
    let isNearlyFull: Bool

    var body: some View {
        ArcRuler(value: value, from: -132, to: 132, ticks: 44)
            .frame(width: 104, height: 104)
            .overlay {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value.map { String(Int(($0 * 100).rounded())) } ?? "–").type(.numeral(31)).foregroundStyle(Theme.text)
                        .contentTransition(.numericText())
                    if value != nil { Text("%").font(.system(size: 16, weight: .light)).foregroundStyle(Theme.text2) }
                }
            }
            .overlay(alignment: .bottom) {
                Text(load.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text2)
                    .padding(.bottom, 5)
                    .overlay(alignment: .bottom) {
                        if isNearlyFull { Text("Quasi piena").type(.tag).foregroundStyle(Theme.text).fixedSize().offset(y: 12) }
                    }
            }
            .animation(Theme.Motion.needle, value: value)
    }
}

/// The same for very large text: name, value and a line.
private struct LoadLine: View {
    let load: Load
    let value: Double?
    let isNearlyFull: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isNearlyFull ? "\(load.name), quasi piena" : load.name).type(.strong).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–").type(.strong).foregroundStyle(Theme.text)
            }
            GeometryReader { space in
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x1B3872))
                RoundedRectangle(cornerRadius: 2).fill(Theme.neon).frame(width: space.size.width * CGFloat(value ?? 0))
            }
            .frame(height: 4)
            .animation(Theme.Motion.needle, value: value)
        }
        .padding(14)
    }
}

/// The last minute of one of the three, as a plain line that goes on while one looks.
struct LoadSheet: View {
    let load: Load
    @Environment(PCModel.self) private var pc

    var body: some View {
        let line = pc.lastMinute.line(load)
        let values = line.map(\.value)
        SheetPage(load.name, text: text(values)) {
            Canvas { context, size in
                for level in [0.0, 0.5, 1.0] {
                    let y = size.height * CGFloat(1 - level)
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(Theme.hairline), lineWidth: 1)
                }
                guard line.count > 1 else { return }
                let points = line.map { CGPoint(x: size.width * CGFloat(1 - $0.ago / 60), y: size.height * CGFloat(1 - $0.value)) }
                let curve = Path { path in
                    path.move(to: points[0])
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                var under = curve
                under.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
                under.addLine(to: CGPoint(x: points[0].x, y: size.height))
                under.closeSubpath()
                context.fill(under, with: .linearGradient(Gradient(colors: [Theme.neon.opacity(0.22), Theme.neon.opacity(0)]),
                                                          startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(curve, with: .color(Theme.neon), style: .neon(2))
            }
            .frame(height: 150)
            .padding(.trailing, 44)
            .overlay(alignment: .trailing) {
                VStack(alignment: .trailing) {
                    Text("100%")
                    Spacer()
                    Text("50%")
                    Spacer()
                    Text("0%")
                }
                .type(.note).foregroundStyle(Theme.text2)
                .frame(height: 166)
            }
            .padding(.top, 8)
            .accessibilityHidden(true)
            HStack {
                Text("Un minuto fa")
                Spacer()
                Text("Adesso")
            }
            .type(.note).foregroundStyle(Theme.text2)
            .padding(.trailing, 44)
            .accessibilityHidden(true)
        }
    }

    private func text(_ values: [Double]) -> String {
        guard let low = values.min(), let high = values.max(), values.count > 2 else { return "Raccolgo i valori dell'ultimo minuto." }
        func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
        return percent(low) == percent(high) ? "Nell'ultimo minuto è rimasta al \(percent(high))." : "Nell'ultimo minuto tra il \(percent(low)) e il \(percent(high))."
    }
}
