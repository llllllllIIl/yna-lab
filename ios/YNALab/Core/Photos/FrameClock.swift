import QuartzCore

/// Calls back before every frame while something moves.
@MainActor
protocol FrameClock: AnyObject {
    var onFrame: ((Double) -> Void)? { get set }
    func start()
    func stop()
}

/// The clock of the screen, up to 120 times a second. It runs only between `start` and `stop`.
@MainActor
final class ScreenClock: FrameClock {
    var onFrame: ((Double) -> Void)?
    private var link: CADisplayLink?
    private var last: CFTimeInterval?

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: Target(self), selector: #selector(Target.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        last = nil
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    private func tick(_ link: CADisplayLink) {
        let dt = last.map { link.targetTimestamp - $0 } ?? (link.targetTimestamp - link.timestamp)
        last = link.targetTimestamp
        // A hitch slows the card down instead of making it jump.
        onFrame?(min(max(dt, 1.0 / 240), 1.0 / 20))
    }

    /// The link keeps its target alive: this one stands in between, so that the clock can go away.
    @MainActor
    private final class Target: NSObject {
        weak var owner: ScreenClock?
        init(_ owner: ScreenClock) { self.owner = owner }

        @objc func tick(_ link: CADisplayLink) {
            if let owner { owner.tick(link) } else { link.invalidate() }
        }
    }
}
