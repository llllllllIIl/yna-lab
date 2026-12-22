import Foundation

/// The last second of a voice, as the ring shows it: the newest sound at the bottom, where the mouth is, the oldest at the top.
final class VoiceTrail {
    /// From the top of the ring to the bottom, on one side.
    static let count = 61

    private var levels = [Double](repeating: 0, count: VoiceTrail.count)
    private var current = 0.0
    private var last: Double?
    private var rest = 0.0

    /// Heights of the ticks from the top (0) to the bottom (60), 0…1, at this instant.
    func heights(at time: Double, level: Double) -> [Double] {
        let elapsed = min(0.25, max(0, time - (last ?? time)))
        last = time
        // Sixty steps a second, however often it is drawn.
        rest += elapsed * 60
        let target = min(1, max(0, level))
        while rest >= 1 {
            rest -= 1
            current += (target - current) * (1 - exp(-(1 / 60) / (target > current ? 0.04 : 0.16)))
            levels.removeFirst()
            levels.append(current)
        }
        return levels
    }

    /// Ticks side by side are never all the same, like the strings of an instrument. Fixed, so that nothing flickers.
    static let grain: [Double] = (0..<count).map { i in
        let wave: Double = sin(Double(i) * 12.9898) * 43758.5453
        return 0.62 + 0.38 * (wave - wave.rounded(.down))
    }

    /// The sound weakens while it climbs.
    static func reach(_ index: Int) -> Double {
        let t = Double(index) / Double(count - 1)
        return 0.18 + 0.82 * t * t
    }
}
