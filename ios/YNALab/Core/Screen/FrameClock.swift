import QuartzCore

/// Calls back at every frame of the display while something of ours moves by itself.
@MainActor
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    /// Receives the seconds since the frame before; false when there is nothing more to move.
    private let advance: (TimeInterval) -> Bool

    init(advance: @escaping (TimeInterval) -> Bool) { self.advance = advance }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        last = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The link keeps this object alive until it is stopped.
    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let time = link.targetTimestamp - last
        last = link.targetTimestamp
        if !advance(min(max(time, 0), 0.05)) { stop() }
    }
}
