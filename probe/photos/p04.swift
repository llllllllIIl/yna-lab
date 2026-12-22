// DeckEngine.swift
import Observation
import QuartzCore
import UIKit

struct CardPose: Equatable {
    var x: CGFloat = 0, y: CGFloat = 0
    var angle: Double = 0
    var depth: Double = 0
    var opacity: Double = 1
    var anchor: CGPoint = .zero
}

@MainActor
@Observable
final class CardNode: Identifiable {
    enum Phase: Equatable { case stacked, dragging, leaving(SwipePhysics.Outcome) }

    let id: String
    let item: PhotoItem
    let media: CardMedia
    fileprivate(set) var pose: CardPose
    fileprivate(set) var level = 0                 // drawing order; changes rarely, so the container is not redrawn per frame
    @ObservationIgnored fileprivate(set) var phase: Phase = .stacked
    @ObservationIgnored fileprivate var lever = 0.35
    @ObservationIgnored fileprivate var speed = CGPoint.zero
    @ObservationIgnored fileprivate var spin = 0.0
    @ObservationIgnored fileprivate var sink = 0.0
    @ObservationIgnored fileprivate var spring = SpringValue.Shape(response: 0.38, damping: 0.78)

    init(item: PhotoItem, media: CardMedia, pose: CardPose) {
        id = item.id; self.item = item; self.media = media; self.pose = pose
    }
    var isLeaving: Bool { if case .leaving = phase { true } else { false } }
}

@MainActor
@Observable
final class DeckEngine {
    private(set) var cards: [CardNode] = []        // stack first, then the cards flying away
    private(set) var latch = ThresholdLatch()
    @ObservationIgnored var metrics = SwipePhysics.Metrics(card: CGSize(width: 361, height: 560), container: CGSize(width: 393, height: 600))
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored var commit: @MainActor (String, CleanupDeck.Choice) -> Bool = { _, _ in false }
    @ObservationIgnored var mayTrash: @MainActor (CardNode) -> Bool = { $0.media.image != nil }
    @ObservationIgnored private let frames: FrameSource
    @ObservationIgnored private let haptics = DeckHaptics()
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var startTranslation = CGPoint.zero
    @ObservationIgnored private var topSince: CFTimeInterval = 0

    /// Not a default argument: in Swift 5 mode default arguments are not main-actor isolated.
    init(frames: FrameSource? = nil) {
        let source = frames ?? DisplayLinkFrames()
        self.frames = source
        source.onFrame = { [weak self] dt in self?.step(dt) }
    }

    var top: CardNode? { cards.first { !$0.isLeaving } }

    /// Makes the stack match the deck. Existing cards keep their object, so they keep position and image.
    func show(_ window: [(PhotoItem, CardMedia)], animated: Bool = true) {
        let oldTop = top?.id
        let flying = cards.filter(\.isLeaving)
        let stack: [CardNode] = window.enumerated().map { index, entry in
            if let node = cards.first(where: { $0.id == entry.0.id && !$0.isLeaving }) { return node }
            let depth = Double(index) + (animated ? 1 : 0)
            return CardNode(item: entry.0, media: entry.1, pose: CardPose(depth: depth))
        }
        for (index, node) in stack.enumerated() { node.level = -index }
        for node in flying { node.level = 100 }
        cards = stack + flying
        if top?.id != oldTop { topSince = CACurrentMediaTime() }
        frames.start()
    }

    /// Call before `show` when a choice is undone. A card still on its way out is simply caught.
    func bringBack(_ item: PhotoItem, media: CardMedia, from choice: CleanupDeck.Choice) {
        latch = ThresholdLatch()
        if let node = cards.first(where: { $0.id == item.id }) {
            node.phase = .stacked
            node.spring = .init(response: 0.42, damping: 0.82)
            cards.removeAll { $0 === node }
            cards.insert(node, at: 0)
        } else {
            var pose = CardPose()
            let far = SwipePhysics.offscreenX(angle: 0.2, metrics: metrics)
            switch choice {
            case .trash: pose.x = -far; pose.angle = -0.2
            case .keep, .skip: pose.x = far; pose.angle = 0.2
            case .favorite: pose.y = -metrics.container.height
            }
            if reduceMotion { pose = CardPose(opacity: 0) }
            let node = CardNode(item: item, media: media, pose: pose)
            node.spring = .init(response: 0.42, damping: 0.82)
            cards.insert(node, at: 0)
        }
        haptics.soft()
        frames.start()
    }

    // MARK: Finger

    func dragBegan(at location: CGPoint, translation: CGPoint) {
        guard let card = top else { return }
        haptics.prepare()
        let finger = CGPoint(x: location.x - metrics.container.width / 2, y: location.y - metrics.container.height / 2)
        let offset = CGPoint(x: card.pose.x, y: card.pose.y)
        let grab = SwipePhysics.cardPoint(atScreen: finger, offset: offset, anchor: card.pose.anchor, angle: card.pose.angle)
        start = SwipePhysics.reanchored(offset: offset, from: card.pose.anchor, to: grab, angle: card.pose.angle)
        startTranslation = translation
        card.lever = SwipePhysics.lever(grabY: grab.y, metrics: metrics)
        var pose = card.pose
        pose.anchor = grab; pose.x = start.x; pose.y = start.y
        card.pose = pose
        card.speed = .zero
        card.phase = .dragging
        frames.start()
    }

    func dragMoved(_ translation: CGPoint) {
        guard let card = top, card.phase == .dragging else { return }
        var x = start.x + translation.x - startTranslation.x
        let y = start.y + translation.y - startTranslation.y
        if x < 0, !mayTrash(card) { x = SwipePhysics.rubberBand(x, limit: 90) }
        card.pose.x = x
        card.pose.y = y
        if latch.update(CGPoint(x: x, y: y), metrics: metrics) {
            if latch.side == .none { haptics.soft() } else { haptics.snap() }
        }
        frames.start()
    }

    func dragEnded(velocity: CGPoint) {
        guard let card = top, card.phase == .dragging else { return }
        resolve(card, SwipePhysics.outcome(offset: CGPoint(x: card.pose.x, y: card.pose.y), velocity: velocity,
                                           armed: latch.side, metrics: metrics), velocity: velocity)
    }

    func dragCancelled() {
        guard let card = top, card.phase == .dragging else { return }
        resolve(card, .back, velocity: .zero)
    }

    /// Buttons and VoiceOver. A card must have been on top for a moment, so a double tap decides only one.
    func press(_ outcome: SwipePhysics.Outcome) {
        guard let card = top, card.phase == .stacked, CACurrentMediaTime() - topSince > 0.18 else { return }
        resolve(card, outcome, velocity: .zero)
    }

    private func resolve(_ card: CardNode, _ outcome: SwipePhysics.Outcome, velocity: CGPoint) {
        let armed = latch.side != .none
        latch = ThresholdLatch()
        card.speed = velocity
        card.spring = .init(response: 0.38, damping: 0.78)
        let choice: CleanupDeck.Choice? = switch outcome {
        case .back: nil
        case .trash: mayTrash(card) ? CleanupDeck.Choice.trash : nil
        case .keep: CleanupDeck.Choice.keep
        case .favorite: CleanupDeck.Choice.favorite
        }
        card.phase = .stacked
        if let choice {
            card.phase = .leaving(outcome)            // before commit: show() must not drop this node
            if commit(card.id, choice) {
                if !armed { haptics.snap() }
            } else { card.phase = .stacked }
        }
        frames.start()
    }

    // MARK: Time

    /// Internal, not private: the tests call it with a fixed dt.
    func step(_ dt: Double) {
        var moving = false
        let stack = cards.filter { !$0.isLeaving }
        let pulled = stack.first.map { max(abs($0.pose.x) / metrics.side, max(0, -$0.pose.y) / metrics.up) } ?? 0
        for (index, card) in stack.enumerated() {
            var p = card.pose
            if card.phase == .dragging {
                var a = SpringValue(value: p.angle, velocity: card.spin)
                let target = SwipePhysics.tilt(dx: p.x, lever: card.lever, metrics: metrics)
                a.advance(to: target, .init(response: 0.12, damping: 0.95), dt: dt)
                if !a.settle(at: target, within: 0.0005, speed: 0.01) { moving = true }
                p.angle = a.value; card.spin = a.velocity
            } else {
                var x = SpringValue(value: Double(p.x), velocity: Double(card.speed.x))
                var y = SpringValue(value: Double(p.y), velocity: Double(card.speed.y))
                var a = SpringValue(value: p.angle, velocity: card.spin)
                x.advance(to: 0, card.spring, dt: dt); y.advance(to: 0, card.spring, dt: dt); a.advance(to: 0, card.spring, dt: dt)
                let rested = [x.settle(at: 0, within: 0.3, speed: 6), y.settle(at: 0, within: 0.3, speed: 6), a.settle(at: 0, within: 0.0005, speed: 0.01)]
                if rested.contains(false) { moving = true }
                p.x = CGFloat(x.value); p.y = CGFloat(y.value); p.angle = a.value
                card.speed = CGPoint(x: x.velocity, y: y.velocity); card.spin = a.velocity
                if p.opacity < 1 { p.opacity = min(1, p.opacity + dt / 0.18); moving = true }
            }
            let depth = index == 0 ? 0 : Double(index) - min(1, Double(pulled))
            var d = SpringValue(value: p.depth, velocity: card.sink)
            d.advance(to: depth, .init(response: 0.30, damping: 0.86), dt: dt)
            if !d.settle(at: depth, within: 0.002, speed: 0.02) { moving = true }
            p.depth = d.value; card.sink = d.velocity
            if p != card.pose { card.pose = p }          // unchanged cards do not redraw
        }
        for card in cards where card.isLeaving { leave(card, dt); moving = true }
        cards.removeAll { $0.isLeaving && isOut($0) }
        if !moving { frames.stop() }
    }

    private func leave(_ card: CardNode, _ dt: Double) {
        guard case .leaving(let outcome) = card.phase else { return }
        let t = CGFloat(dt)
        var p = card.pose
        if reduceMotion {
            p.opacity = max(0, p.opacity - dt / 0.18)
        } else if outcome == .favorite {
            card.speed.y = min(card.speed.y, -900) - 3000 * t
            p.y += card.speed.y * t; p.x += card.speed.x * t
        } else {
            let way: CGFloat = outcome == .keep ? 1 : -1
            card.speed.x = way * (max(way * card.speed.x, 900) + 3000 * t)
            p.x += card.speed.x * t; p.y += card.speed.y * t
            p.angle += Double(way) * 0.6 * dt * (card.lever < 0 ? -1 : 1)
        }
        card.pose = p
    }

    private func isOut(_ card: CardNode) -> Bool {
        card.pose.opacity <= 0 || abs(card.pose.x) > SwipePhysics.offscreenX(angle: card.pose.angle, metrics: metrics)
            || card.pose.y < -metrics.container.height
    }
}

@MainActor
protocol FrameSource: AnyObject {
    var onFrame: ((Double) -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
final class DisplayLinkFrames: FrameSource {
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
    func stop() { link?.invalidate(); link = nil }

    private func tick(_ link: CADisplayLink) {
        let dt = last.map { link.targetTimestamp - $0 } ?? (link.targetTimestamp - link.timestamp)
        last = link.targetTimestamp
        onFrame?(min(max(dt, 1.0 / 240), 1.0 / 20))     // a hitch slows the card down instead of teleporting it
    }

    /// CADisplayLink retains its target: a weak middle-man avoids the cycle.
    @MainActor
    private final class Target: NSObject {
        weak var owner: DisplayLinkFrames?
        init(_ owner: DisplayLinkFrames) { self.owner = owner }
        @objc func tick(_ link: CADisplayLink) { owner?.tick(link) }
    }
}

@MainActor
final class DeckHaptics {
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let gentle = UIImpactFeedbackGenerator(style: .soft)
    func prepare() { rigid.prepare(); gentle.prepare() }
    func snap() { rigid.impactOccurred(); rigid.prepare() }
    func soft() { gentle.impactOccurred(intensity: 0.5); gentle.prepare() }
}
