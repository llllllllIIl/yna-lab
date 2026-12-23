import Foundation

/// One instant of the face.
struct FacePose: Equatable {
    /// 0 closed, 1 as wide as the shader can.
    var opening = 0.0
    /// 0 open, 1 closed.
    var lids = 0.0
    /// -1 wide, as in "e"; 1 round, as in "o".
    var shape = 0.0
    /// Degrees.
    var tilt = 0.0
    /// Fractions of the size of the face.
    var x = 0.0, y = 0.0
    var breath = 0.0
}

/// Turns the loudness of the voice into a mouth, decides when the eyes blink and gives the head a little life.
/// The time comes from outside, so that a second always looks the same in the tests.
final class FaceMotion {
    /// Speech never needs more; beyond this a photo looks like it is shouting.
    static let widest = 0.62

    private let random: () -> Double
    private var last: Double?
    private var opening = 0.0
    private var shape = 0.0
    private var nextShape = 0.0
    private var wasRising = false
    private var nextBlink: Double?

    /// `random`: 0…1.
    init(random: @escaping () -> Double = { .random(in: 0...1) }) { self.random = random }

    /// `level`: loudness heard at this instant, 0…1. `isStill`: only what is needed, for Reduce Motion.
    func pose(at time: Double, level: Double, isStill: Bool = false) -> FacePose {
        let step = min(0.1, max(0, time - (last ?? time)))
        last = time

        let loud = min(1, max(0, level))
        // Breath and noise do not open the mouth.
        let target = loud < 0.05 ? 0 : min(Self.widest, pow((loud - 0.05) / 0.95, 0.8) * 0.72)
        // Lips open quicker than they close.
        let isRising = target > opening
        opening += (target - opening) * (1 - exp(-step / (isRising ? 0.04 : 0.085)))
        if target == 0, opening < 0.015 { opening = 0 }
        // Every syllable has its own shape.
        if isRising, !wasRising { nextShape = random() * 1.8 - 0.9 }
        wasRising = isRising
        shape += (nextShape - shape) * (1 - exp(-step / 0.09))

        var pose = FacePose(opening: opening, lids: lids(at: time), shape: shape)
        guard !isStill else { return pose }
        // Slow waves of different lengths never repeat in a way one can notice.
        pose.tilt = 0.45 * sin(time * 0.61) + 0.3 * sin(time * 1.07 + 1) + opening * 0.5 * sin(time * 2.3)
        pose.x = 0.004 * sin(time * 0.43)
        pose.y = 0.003 * sin(time * 0.71 + 2) - opening * 0.005
        pose.breath = 0.005 * sin(time * 2 * .pi / 4.2)
        return pose
    }

    /// A blink lasts 160 ms, closes quicker than it opens and comes every 2.5 to 5.5 s; sometimes there are two.
    private func lids(at time: Double) -> Double {
        guard let start = nextBlink, time - start < 1 else {
            nextBlink = time + 1 + 2 * random()
            return 0
        }
        let t = (time - start) / 0.16
        if t < 0 { return 0 }
        if t < 1 { return t < 0.4 ? t / 0.4 : 1 - (t - 0.4) / 0.6 }
        nextBlink = time + (random() < 0.12 ? 0.2 : 2.5 + 3 * random())
        return 0
    }
}
