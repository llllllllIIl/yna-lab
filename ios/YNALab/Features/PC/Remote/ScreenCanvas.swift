import SwiftUI
import UIKit

/// The PC's picture under the fingers: the video, the pointer over it, and the glass that feels the touches.
struct ScreenCanvas: UIViewRepresentable {
    let remote: RemoteScreen
    let name: String

    func makeUIView(context: Context) -> CanvasView { CanvasView(remote: remote) }

    func updateUIView(_ canvas: CanvasView, context: Context) { canvas.glass.accessibilityLabel = name }
}

final class CanvasView: UIView {
    let glass: TouchGlass
    private let video = VideoSurface()
    private let pointer = PointerView()
    private let hand: RemoteHand

    init(remote: RemoteScreen) {
        hand = remote.hand
        glass = TouchGlass(hand: remote.hand, surface: .picture)
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        pointer.isHidden = true
        for view in [video, pointer, glass] { addSubview(view) }
        remote.show = { [weak self] packet, done in
            if let self { self.video.show(packet, done) } else { done(.skipped) }
        }
        remote.restarted = { [weak self] in self?.video.restart() }
        remote.shapeChanged = { [weak self] in self?.pointer.show($0) }
        hand.placed = { [weak self] in self?.place() }
        hand.clicked = { [weak self] in self?.pointer.ring() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        video.frame = bounds
        glass.frame = bounds
        hand.resize(to: bounds.size)
    }

    private func place() {
        let view = hand.viewport
        video.place(view.frame)
        guard let pixel = hand.pointer, view.isReady else {
            pointer.isHidden = true
            return
        }
        pointer.isHidden = !hand.isPointerVisible
        // As large as in the design with the whole monitor in view, and it grows less than the picture.
        let height = 36 * (view.content.width * view.fit / 562) * view.zoom.squareRoot()
        pointer.place(at: view.point(of: pixel), height: min(max(height, 24), 54))
    }
}

/// Feels every finger and passes them all on at each change.
final class TouchGlass: UIView {
    private let hand: RemoteHand
    private let surface: RemoteHand.Surface
    private var fingers: [UITouch: Int] = [:]
    private var nextFinger = 0

    init(hand: RemoteHand, surface: RemoteHand.Surface) {
        self.hand = hand
        self.surface = surface
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        // With VoiceOver the fingers go straight to the PC here.
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction
        accessibilityIdentifier = surface == .pad ? "pad" : "picture"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            fingers[touch] = nextFinger
            nextFinger += 1
        }
        tell(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { tell(event) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach { fingers[$0] = nil }
        tell(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        fingers = [:]
        hand.cancelTouches(on: surface)
    }

    private func tell(_ event: UIEvent?) {
        var places: [Int: CGPoint] = [:]
        for (touch, finger) in fingers { places[finger] = touch.location(in: self) }
        hand.touches(places, on: surface, at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime)
    }
}

/// The area under the picture when the phone is upright.
struct PadGlass: UIViewRepresentable {
    let hand: RemoteHand

    func makeUIView(context: Context) -> TouchGlass {
        let glass = TouchGlass(hand: hand, surface: .pad)
        glass.accessibilityLabel = "Trackpad"
        glass.accessibilityHint = "Muove il puntatore del PC"
        return glass
    }

    func updateUIView(_ glass: TouchGlass, context: Context) {}
}
