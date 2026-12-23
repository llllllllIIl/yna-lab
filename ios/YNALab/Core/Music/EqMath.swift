import Foundation

/// The ten bands of the equalizer and what they do to the sound.
enum EqMath {
    static let bands: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let limit = 12.0
    /// Width of a band in octaves: Q = 1.
    static let octaves = 1.388

    /// "64", "1k", "16k"
    static func name(_ band: Int) -> String { bands[band] >= 1000 ? "\(Int(bands[band] / 1000))k" : "\(Int(bands[band]))" }

    /// "64 Hz", "2 kHz"
    static func unit(_ band: Int) -> String { bands[band] >= 1000 ? "\(Int(bands[band] / 1000)) kHz" : "\(Int(bands[band])) Hz" }

    /// "+5", "0", "−3" with the real minus sign.
    static func text(_ gain: Double) -> String {
        let value = Int(gain.rounded())
        return value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0"
    }

    static func spoken(_ gain: Double) -> String {
        let value = Int(gain.rounded())
        return "\(value > 0 ? "più " : value < 0 ? "meno " : "")\(abs(value)) decibel"
    }

    /// What all the bands together do at one frequency, in dB: the filters overlap.
    static func response(_ gains: [Double], at frequency: Double, sampleRate: Double = 44100) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        return zip(bands, gains).reduce(0) { sum, band in
            let (center, gain) = band
            guard gain != 0, center < sampleRate / 2 else { return sum }
            let a = pow(10, gain / 40), w0 = 2 * Double.pi * center / sampleRate, alpha = sin(w0) / 2
            func power(_ x: Double) -> Double {
                // |b0 + b1 z⁻¹ + b2 z⁻²|² with b0 = 1 + x, b1 = -2 cos w0, b2 = 1 - x
                let b0 = 1 + x, b1 = -2 * cos(w0), b2 = 1 - x
                let re = b0 + b1 * cos(w) + b2 * cos(2 * w), im = b1 * sin(w) + b2 * sin(2 * w)
                return re * re + im * im
            }
            return sum + 10 * log10(power(alpha * a) / power(alpha / a))
        }
    }

    /// The highest point of the curve, never below zero.
    static func peak(_ gains: [Double]) -> Double {
        (0...180).map { response(gains, at: 20 * pow(1000, Double($0) / 180)) }.max().map { max(0, $0) } ?? 0
    }

    /// Room for the boosted bands. The limiter takes care of the last bit, so that the music does not become too quiet.
    static func preamp(_ gains: [Double]) -> Double { -0.75 * peak(gains) }
}

/// What the user chose, kept on the phone.
struct EqChoice: Codable, Equatable, Sendable {
    enum Preset: String, Codable, CaseIterable, Sendable {
        case flat, bass, vocal, treble, mine

        var name: String {
            switch self {
            case .flat: "Normale"
            case .bass: "Bassi"
            case .vocal: "Voce"
            case .treble: "Alti"
            case .mine: "Mio"
            }
        }

        fileprivate var gains: [Double]? {
            switch self {
            case .flat: Array(repeating: 0, count: 10)
            case .bass: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
            case .vocal: [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1]
            case .treble: [0, 0, 0, 0, 0, 1, 3, 5, 6, 6]
            case .mine: nil
            }
        }
    }

    var isOn = true
    var preset = Preset.flat
    /// The user's own curve, also while another preset is chosen.
    var mine: [Double] = Array(repeating: 0, count: 10)

    var gains: [Double] { gains(of: preset) }
    func gains(of preset: Preset) -> [Double] { preset.gains ?? mine }

    /// Moving a band starts from what is heard now and becomes "Mio".
    mutating func set(_ band: Int, to gain: Double) {
        var new = gains
        new[band] = min(EqMath.limit, max(-EqMath.limit, gain.rounded()))
        mine = new
        preset = .mine
    }

    /// The equalizer of version 1 lived on the PC.
    init(_ old: EqInfo) {
        preset = switch old.preset {
        case "flat": .flat
        case "bass": .bass
        case "vocal": .vocal
        case "treble": .treble
        default: .mine
        }
        if old.gainsDb.count == 10 { mine = old.gainsDb.map { min(EqMath.limit, max(-EqMath.limit, Double($0).rounded())) } }
    }

    init() {}

    private static let key = "equalizer"

    /// nil the first time.
    static func read(_ defaults: UserDefaults) -> EqChoice? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(EqChoice.self, from: $0) }.flatMap { $0.mine.count == 10 ? $0 : nil }
    }

    func save(_ defaults: UserDefaults) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}
