import SwiftUI

/// Animated equalizer bars; still when not active.
struct Waveform: View {
    var active: Bool
    var bars = 28
    var height: CGFloat = 36

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 4) {
                ForEach(0..<bars, id: \.self) { i in
                    let phase = Double(i) * 0.55
                    let level = active ? 0.25 + 0.75 * abs(sin(t * 3.1 + phase) * cos(t * 1.7 + phase * 0.6)) : 0.15
                    Capsule()
                        .fill(i % 4 == 0 ? Theme.accent : Theme.primary)
                        .frame(width: 4, height: max(4, height * level))
                        .shadow(color: Theme.primary.opacity(0.5), radius: 3)
                }
            }
            .frame(height: height)
        }
    }
}
