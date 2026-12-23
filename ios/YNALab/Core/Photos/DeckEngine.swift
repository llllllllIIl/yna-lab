import Observation
import QuartzCore

/// Where a card is on the table.
struct CardPose: Equatable {
    /// From the centre of the table.
    var offset = CGPoint.zero
    var angle = 0.0
    /// The point of the card it turns around: the one under the finger.
    var anchor = CGPoint.zero
    /// 0 in front, 1 under it, from 2 on it cannot be seen.
    var depth = 0.0
    var opacity = 1.0
}

/// Which way a card is going and how near it is to being decided, 1 when it is.
struct CardSignal: Equatable {
    var side = SwipeSide.none
    var amount = 0.0
}

/// A photo on the table. It keeps its picture and its movement as long as it is there: they never pass to another photo.
@MainActor
@Observable
final class CardNode: Identifiable {
    enum Phase: Equatable {
        case resting, held
        case leaving(SwipeSide)
    }

    let id: String
    let media: CardMedia
    fileprivate(set) var item: PhotoItem
    fileprivate(set) var pose: CardPose
    fileprivate(set) var signal = CardSignal()
    /// Order of drawing.
    fileprivate(set) var level = 0
    @ObservationIgnored fileprivate(set) var phase = Phase.resting
    @ObservationIgnored fileprivate var lever = 0.6
    @ObservationIgnored fileprivate var speed = CGPoint.zero
    @ObservationIgnored fileprivate var spin = 0.0
    @ObservationIgnored fileprivate var sink = 0.0
    @ObservationIgnored fileprivate var spring = SpringValue.Shape.back
    /// Seconds since it was called back by an undo, while its light opens again.
    @ObservationIgnored fileprivate var recalled: Double?
    /// Thrown by a key: it leans while it goes, nobody is holding it.
    @ObservationIgnored fileprivate var leansWhileLeaving = false

    init(_ item: PhotoItem, media: CardMedia, pose: CardPose = CardPose()) {
        id = item.id
        self.item = item
        self.media = media
        self.pose = pose
    }

    var isLeaving: Bool {
        if case .leaving = phase { true } else { false }
    }
}

/// Moves the cards: under the finger, back to their place, off the table. What is on screen is always the real position,
/// so a card can be caught at any moment and the next one never waits for the one that is leaving.
@MainActor
@Observable
final class DeckEngine {
    /// The table the cards lie on.
    struct Table: Equatable {
        var size = CGSize(width: 361, height: 520)
        var screenWidth: CGFloat = 393
        /// From the centre of the table to the top of the screen.
        var above: CGFloat = 376

        var threshold: CGFloat { SwipePhysics.threshold(screenWidth: screenWidth) }
    }

    enum Refusal: Equatable { case cannotDelete, notSeen }

    /// The pile, from the card in front, then the cards flying away.
    private(set) var cards: [CardNode] = []
    /// How the card in front is being pulled, for what is around the table.
    private(set) var pull = CardSignal()
    /// Letting go now decides.
    private(set) var armed = SwipeSide.none
    /// Why the card in front does not let itself be deleted, while it is asked to.
    private(set) var refusal: Refusal?
    var table = Table()
    @ObservationIgnored var reduceMotion = false
    /// Takes the decision; false if the photo is no longer the one to decide.
    @ObservationIgnored var decide: @MainActor (String, SwipeSide) -> Bool = { _, _ in false }
    @ObservationIgnored var time: () -> CFTimeInterval = CACurrentMediaTime
    @ObservationIgnored private let clock: FrameClock
    @ObservationIgnored private var latch = ThresholdLatch()
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var startTranslation = CGPoint.zero
    @ObservationIgnored private var frontSince: CFTimeInterval = 0

    init(clock: FrameClock? = nil) {
        self.clock = clock ?? ScreenClock()
        self.clock.onFrame = { [weak self] dt in self?.step(dt) }
    }

    var front: CardNode? { cards.first { !$0.isLeaving } }

    // MARK: Which cards

    /// Makes the pile match these photos. The cards already there stay the same objects, with their place and their picture.
    func show(_ photos: [(PhotoItem, CardMedia)], animated: Bool = true) {
        let old = front?.id
        let wanted = Set(photos.map(\.0.id))
        let flying = cards.filter { $0.isLeaving && !wanted.contains($0.id) }
        let pile = photos.enumerated().map { place, photo -> CardNode in
            if let node = cards.first(where: { $0.id == photo.0.id }) {
                if node.isLeaving { node.phase = .resting }
                if node.item != photo.0 { node.item = photo.0 }
                return node
            }
            return CardNode(photo.0, media: photo.1, pose: CardPose(depth: Double(place) + (animated ? 1 : 0)))
        }
        for (place, node) in pile.enumerated() where node.level != -place { node.level = -place }
        // Only the one in front can be in the hand.
        for node in pile.dropFirst() where node.phase == .held { node.phase = .resting }
        // The first to leave was above the others.
        for (place, node) in flying.enumerated() where node.level != 100 + place { node.level = 100 + place }
        cards = pile + flying
        if front?.id != old {
            frontSince = time()
            if old != nil { release() }
        }
        clock.start()
    }

    /// Before `show`, when a decision is taken back: the card comes in from the side it left. One still leaving is simply caught.
    func recall(_ item: PhotoItem, media: CardMedia, from side: SwipeSide) {
        let node: CardNode
        if let known = cards.first(where: { $0.id == item.id }) {
            node = known
            cards.removeAll { $0 === known }
        } else {
            let size = CardLayout.card(item.pixels, in: table.size)
            var pose = CardPose()
            if reduceMotion {
                pose.opacity = 0
            } else if side == .up {
                pose.offset.y = -(table.above + size.height / 2)
            } else {
                let way: CGFloat = side == .left ? -1 : 1
                pose.angle = SwipePhysics.maxTilt * 0.6 * Double(way)
                pose.offset.x = way * SwipePhysics.offscreenX(angle: pose.angle, card: size, screenWidth: table.screenWidth)
            }
            node = CardNode(item, media: media, pose: pose)
        }
        node.phase = .resting
        node.spring = .undo
        node.recalled = 0
        node.signal = CardSignal(side: side, amount: 1)
        cards.insert(node, at: 0)
        frontSince = time()
        release()
        Haptics.soft()
        clock.start()
    }

    /// Nothing is held any more.
    private func release() {
        latch = ThresholdLatch()
        armed = .none
        refusal = nil
        pull = CardSignal()
    }

    // MARK: Finger

    /// - location: on the table, from its upper left corner.
    func dragBegan(at location: CGPoint, translation: CGPoint) {
        guard let card = front else { return }
        Haptics.prepare()
        let finger = CGPoint(x: location.x - table.size.width / 2, y: location.y - table.size.height / 2)
        let grab = SwipePhysics.cardPoint(at: finger, offset: card.pose.offset, anchor: card.pose.anchor, angle: card.pose.angle)
        start = SwipePhysics.reanchored(offset: card.pose.offset, from: card.pose.anchor, to: grab, angle: card.pose.angle)
        if start.x < 0, Self.refusal(card) != nil { start.x = SwipePhysics.unbanded(start.x, limit: SwipePhysics.lockedLimit) }
        startTranslation = translation
        card.lever = SwipePhysics.lever(grabY: grab.y, cardHeight: CardLayout.card(card.item.pixels, in: table.size).height)
        card.pose.anchor = grab
        // With the new pivot the card must not move: `dragMoved` puts it at `start`.
        card.pose.opacity = 1
        card.speed = .zero
        card.recalled = nil
        card.phase = .held
        latch = ThresholdLatch()
        dragMoved(translation)
    }

    func dragMoved(_ translation: CGPoint) {
        guard let card = front, card.phase == .held else { return }
        var offset = CGPoint(x: start.x + translation.x - startTranslation.x, y: start.y + translation.y - startTranslation.y)
        var reason: Refusal?
        if offset.x < 0, let why = Self.refusal(card) {
            if offset.x < -12, !SwipePhysics.isUpward(offset) { reason = why }
            offset.x = SwipePhysics.rubberBand(offset.x, limit: SwipePhysics.lockedLimit)
        }
        if refusal != reason { refusal = reason }
        card.pose.offset = offset
        let signal = SwipePhysics.pull(offset, threshold: table.threshold)
        card.signal = reason == nil ? CardSignal(side: signal.side, amount: signal.amount) : CardSignal()
        pull = card.signal
        if latch.update(offset, threshold: table.threshold) {
            armed = latch.side
            if armed == .none { Haptics.soft() } else { Haptics.threshold() }
        }
        clock.start()
    }

    func dragEnded(velocity: CGPoint) {
        guard let card = front, card.phase == .held else { return }
        let side = SwipePhysics.outcome(offset: card.pose.offset, velocity: velocity, armed: latch.side, threshold: table.threshold)
        let isRefused = side == .left && Self.refusal(card) != nil
        send(card, isRefused ? .none : side, velocity: velocity)
    }

    /// iOS took the finger away: a call, an alert, a gesture of the system.
    func dragCancelled() {
        guard let card = front, card.phase == .held else { return }
        send(card, .none, velocity: .zero)
    }

    /// Keys and VoiceOver. A photo must have been in front for a moment: a double tap decides only one.
    @discardableResult
    func press(_ side: SwipeSide) -> Bool {
        guard let card = front, card.phase == .resting, time() - frontSince > 0.18 else { return false }
        if side == .left, let why = Self.refusal(card) {
            // It only shudders, and says why.
            card.speed.x = -700
            refusal = why
            Haptics.warning()
            clock.start()
            return false
        }
        card.leansWhileLeaving = true
        send(card, side, velocity: .zero)
        return card.isLeaving
    }

    private static func refusal(_ card: CardNode) -> Refusal? {
        if !card.media.canDelete { return .cannotDelete }
        return card.media.image == nil ? .notSeen : nil
    }

    private func send(_ card: CardNode, _ side: SwipeSide, velocity: CGPoint) {
        let wasArmed = latch.side != .none
        card.speed = velocity
        card.spring = .back
        card.phase = .resting
        if side != .none {
            // Before the decision: it changes the pile, and this card must stay among the ones that leave.
            card.phase = .leaving(side)
            frontSince = time() // of the next one
            card.recalled = nil
            if decide(card.id, side) {
                card.signal = CardSignal(side: side, amount: 1)
                if !wasArmed { Haptics.threshold() }
            } else {
                card.phase = .resting
            }
        }
        release()
        clock.start()
    }

    // MARK: Time

    func step(_ dt: Double) {
        var isMoving = false
        let pile = cards.filter { !$0.isLeaving }
        let pulled = pile.first.map { SwipePhysics.pull($0.pose.offset, threshold: table.threshold).amount } ?? 0
        for (place, card) in pile.enumerated() {
            var pose = card.pose
            if card.phase == .held {
                if lean(&pose, card, dt) { isMoving = true }
            } else {
                if goHome(&pose, card, dt) { isMoving = true }
                if place == 0 { fade(card, pose, dt) }
            }
            let depth = place == 0 ? 0 : Double(place) - pulled
            var sink = SpringValue(value: pose.depth, velocity: card.sink)
            sink.advance(to: depth, .rise, dt: dt)
            if !sink.settle(at: depth, within: 0.002, speed: 0.02) { isMoving = true }
            pose.depth = sink.value
            card.sink = sink.velocity
            // A card that did not move is not drawn again.
            if pose != card.pose { card.pose = pose }
        }
        let flying = cards.filter { $0.isLeaving }
        for card in flying { leave(card, dt) }
        if flying.contains(where: isGone) { cards.removeAll { $0.isLeaving && isGone($0) } }
        if !isMoving, !cards.contains(where: { $0.isLeaving }) { clock.stop() }
    }

    /// Under the finger: the place is the finger's, only the angle follows with a little weight.
    private func lean(_ pose: inout CardPose, _ card: CardNode, _ dt: Double) -> Bool {
        let target = reduceMotion ? 0 : SwipePhysics.tilt(dx: pose.offset.x, lever: card.lever, screenWidth: table.screenWidth)
        var angle = SpringValue(value: pose.angle, velocity: card.spin)
        angle.advance(to: target, .tilt, dt: dt)
        let isStill = angle.settle(at: target, within: 0.0005, speed: 0.01)
        pose.angle = angle.value
        card.spin = angle.velocity
        return !isStill
    }

    /// Back to its place with the speed the finger gave it. True while it is still on its way.
    private func goHome(_ pose: inout CardPose, _ card: CardNode, _ dt: Double) -> Bool {
        var x = SpringValue(value: Double(pose.offset.x), velocity: Double(card.speed.x))
        var y = SpringValue(value: Double(pose.offset.y), velocity: Double(card.speed.y))
        var angle = SpringValue(value: pose.angle, velocity: card.spin)
        x.advance(to: 0, card.spring, dt: dt)
        y.advance(to: 0, card.spring, dt: dt)
        angle.advance(to: 0, card.spring, dt: dt)
        let isStill = [x.settle(at: 0, within: 0.3, speed: 6), y.settle(at: 0, within: 0.3, speed: 6),
                       angle.settle(at: 0, within: 0.0005, speed: 0.01)].allSatisfy { $0 }
        pose.offset = CGPoint(x: x.value, y: y.value)
        pose.angle = angle.value
        card.speed = CGPoint(x: x.velocity, y: y.velocity)
        card.spin = angle.velocity
        if pose.opacity < 1 { pose.opacity = min(1, pose.opacity + dt / 0.18) }
        return !isStill || pose.opacity < 1 || card.recalled != nil
    }

    /// The light of a card that comes back goes out as it arrives.
    private func fade(_ card: CardNode, _ pose: CardPose, _ dt: Double) {
        var signal = card.signal
        if let seconds = card.recalled {
            // Closed for the first instants, so that one sees which side it came from.
            let now = seconds + dt
            signal.amount = min(1, max(0, 1 - (now - 0.2) / 0.25))
            card.recalled = now < 0.45 ? now : nil
        } else if signal.side != .none {
            let o = pose.offset
            let along: CGFloat = switch signal.side {
            case .left: -o.x / table.threshold
            case .right: o.x / table.threshold
            case .up: -o.y / SwipePhysics.upThreshold
            case .none: 0
            }
            signal.amount = Double(min(1, max(0, along)))
        }
        if signal.amount == 0 { signal.side = .none }
        if signal != card.signal { card.signal = signal }
        let seen = card.recalled == nil && card.phase == .resting ? signal : CardSignal()
        if seen != pull { pull = seen }
        if refusal != nil, pose.offset == .zero { refusal = nil }
    }

    private func leave(_ card: CardNode, _ dt: Double) {
        guard case .leaving(let side) = card.phase else { return }
        let t = CGFloat(dt)
        var pose = card.pose
        if reduceMotion {
            pose.opacity = max(0, pose.opacity - dt / 0.18)
        } else if side == .up {
            card.speed.y = min(card.speed.y, -900) - 3000 * t
            pose.offset.x += card.speed.x * t
            pose.offset.y += card.speed.y * t
        } else {
            let way: CGFloat = side == .right ? 1 : -1
            card.speed.x = way * (max(way * card.speed.x, 900) + 3000 * t)
            pose.offset.x += card.speed.x * t
            pose.offset.y += card.speed.y * t
            if card.leansWhileLeaving {
                pose.angle = SwipePhysics.tilt(dx: pose.offset.x, lever: 0.6, screenWidth: table.screenWidth)
            }
        }
        card.pose = pose
    }

    private func isGone(_ card: CardNode) -> Bool {
        let size = CardLayout.card(card.item.pixels, in: table.size)
        let far = SwipePhysics.offscreenX(angle: card.pose.angle, card: size, screenWidth: table.screenWidth)
        return card.pose.opacity <= 0 || abs(card.pose.offset.x) > far || card.pose.offset.y < -(table.above + size.height / 2 + 44)
    }
}
