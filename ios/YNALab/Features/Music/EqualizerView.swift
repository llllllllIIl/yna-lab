import SwiftUI

/// 10-band equalizer for the audio that reaches the phone.
struct EqualizerView: View {
    @Environment(AppModel.self) private var model
    @Bindable var vm: MusicViewModel

    private let labels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        VStack(spacing: 18) {
            Text("Equalizzatore").font(.title2.weight(.bold)).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                ForEach(["flat", "bass", "vocal", "treble"], id: \.self) { name in
                    Button { Task { await vm.applyPreset(name, model.client) } } label: {
                        Text(MusicViewModel.presetNames[name] ?? name)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(vm.eq.preset == name ? Theme.background : Theme.text)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(vm.eq.preset == name ? Theme.neon : Theme.cell))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.pressable)
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<10, id: \.self) { i in
                    VStack(spacing: 6) {
                        Text(String(format: "%+.0f", vm.eq.gainsDb[safe: i] ?? 0))
                            .font(.caption2.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        BandSlider(value: Binding(
                            get: { vm.eq.gainsDb[safe: i] ?? 0 },
                            set: { g in Task { await vm.setBand(i, g.rounded(), model.client) } }))
                            .frame(height: 170)
                        Text(labels[i]).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .animation(Theme.spring, value: vm.eq.gainsDb)
            Text("Cambia solo l'audio che arriva al telefono.").font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .padding(20)
        .presentationBackground(Theme.background)
    }
}

/// Vertical -12…+12 dB slider with a glowing fill.
struct BandSlider: View {
    @Binding var value: Float

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let fraction = CGFloat((value + 12) / 24)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4).fill(Theme.cell)
                RoundedRectangle(cornerRadius: 4).fill(Theme.neon).frame(height: max(6, h * fraction)).shadow(color: Theme.neon.opacity(0.7), radius: 6)
            }
            .frame(width: 22)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let f = 1 - min(max(v.location.y / h, 0), 1)
                value = Float(f * 24 - 12)
            })
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
