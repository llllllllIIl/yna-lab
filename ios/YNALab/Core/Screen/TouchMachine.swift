import CoreGraphics
import Foundation

/// Turns fingers into what a mouse does. Pure logic: the view passes every finger on the glass at each change, and
/// calls `tick` when `deadline` comes.
///
/// A tap presses the button at once and lets it go a moment later: a finger that comes back in the meantime finds it
/// still pressed and drags, as on the touchpad of a laptop. A press followed by another press on the same point would be
/// a double click, and dragging a file would open it.
struct TouchMachine {
    enum Mode: String {
        /// The finger pushes the pointer from wherever it is.
        case trackpad
        /// The pointer goes under the finger.
        case touch
    }

    enum Action: Equatable {
        /// The finger moved this much in this time.
        case move(CGSize, TimeInterval)
        /// The pointer goes to this place of the view.
        case point(CGPoint)
        /// The left button, where the pointer is.
        case press
        case release
        case rightClick
        /// The finger has rested enough to mean something else.
        case held
        case scroll(CGSize)
        /// Points per second when the fingers left.
        case scrollEnded(CGSize)
        case zoom(CGFloat, around: CGPoint, moved: CGSize)
        case keyboard
    }

    /// How long a tap keeps the button pressed.
    static let release: TimeInterval = 0.18
    static let longestTap: TimeInterval = 0.45
    static let hold: TimeInterval = 0.5
    /// A finger that lands rolls a little: for this long only a clear movement counts.
    static let landing: TimeInterval = 0.12

    var mode = Mode.trackpad
    /// The next tap is a right click: the key "Destro" in touch mode.
    var rightNext = false
    /// The key "Trascina": the button is held, or the next finger will hold it (touch mode).
    private(set) var isHolding = false
    /// The left button is pressed on the PC.
    private(set) var isDown = false

    private struct One {
        let id: Int
        /// Where the finger landed, and where its movement is counted from.
        let landed: CGPoint
        var start: CGPoint
        var last: CGPoint
        let began: TimeInterval
        var at: TimeInterval
        var hasMoved = false
        var hasSettled = false
        var isHeld = false
        /// It landed while the tap before was still pressing the button.
        var isAgain = false
        /// It landed soon after another tap in the same place: a double click must not move the pointer.
        var isSecond = false
    }

    private struct Two {
        enum Kind { case undecided, scroll, pinch }
        let ids: Set<Int>
        let start: CGPoint
        let startGap: CGFloat
        let began: TimeInterval
        var last: CGPoint
        var gap: CGFloat
        var at: TimeInterval
        var kind = Kind.undecided
        var speed = CGSize.zero
    }

    private enum Phase {
        case idle
        case one(One)
        case two(Two)
        case three(began: TimeInterval, start: CGPoint, hasMoved: Bool)
        /// Something ended with fingers still on the glass: nothing until they all leave.
        case waiting
    }

    private var phase = Phase.idle
    private var releaseAt: TimeInterval?
    private var lastTap: (at: TimeInterval, point: CGPoint)?

    /// When `tick` must be called.
    var deadline: TimeInterval? {
        var times = [releaseAt].compactMap(\.self)
        if mode == .touch, case .one(let one) = phase, !one.hasMoved, !one.isHeld, !one.isAgain { times.append(one.began + Self.hold) }
        return times.min()
    }

    mutating func tick(_ now: TimeInterval) -> [Action] {
        var actions: [Action] = []
        if let releaseAt, now >= releaseAt - 0.002 { actions += letGo() }
        if mode == .touch, case .one(var one) = phase, !one.hasMoved, !one.isHeld, !one.isAgain, now >= one.began + Self.hold - 0.002 {
            one.isHeld = true
            phase = .one(one)
            actions.append(.held)
        }
        return actions
    }

    /// The key "Trascina".
    mutating func setHolding(_ on: Bool) -> [Action] {
        guard on != isHolding else { return [] }
        isHolding = on
        releaseAt = nil
        if !on { return letGo() }
        return mode == .trackpad ? press() : []
    }

    /// The fingers are taken away by the phone, or the page closes: nothing stays pressed.
    mutating func cancel() -> [Action] {
        phase = .idle
        lastTap = nil
        isHolding = false
        rightNext = false
        return letGo()
    }

    /// The PC has let the button go by itself: the connection fell.
    mutating func forget() { _ = cancel() }

    /// `fingers`: every finger still on the glass.
    mutating func update(_ fingers: [Int: CGPoint], at now: TimeInterval) -> [Action] {
        let due = tick(now)
        switch phase {
        case .idle: return due + land(fingers, now)
        case .one(let one): return due + follow(one, fingers, now)
        case .two(let two): return due + follow(two, fingers, now)
        case .three(let began, let start, let hasMoved):
            if fingers.isEmpty {
                phase = .idle
                return due + (!hasMoved && now - began < Self.longestTap ? [.keyboard] : [])
            }
            let moves = fingers.count >= 3 && distance(middle(fingers), start) > 20
            phase = .three(began: began, start: start, hasMoved: hasMoved || moves)
            return due
        case .waiting:
            if fingers.isEmpty { phase = .idle }
            return due
        }
    }

    // MARK: One finger

    private mutating func land(_ fingers: [Int: CGPoint], _ now: TimeInterval) -> [Action] {
        guard let (id, point) = fingers.first else { return [] }
        guard fingers.count == 1 else { return more(fingers, now) }
        var one = One(id: id, landed: point, start: point, last: point, began: now, at: now)
        if let lastTap, now - lastTap.at < 0.35, mode == .trackpad || distance(lastTap.point, point) < 40 { one.isSecond = true }
        var actions: [Action] = []
        if releaseAt != nil {
            if one.isSecond {
                one.isAgain = true
                releaseAt = nil
            } else {
                actions = letGo()
            }
        }
        phase = .one(one)
        return actions
    }

    private mutating func follow(_ before: One, _ fingers: [Int: CGPoint], _ now: TimeInterval) -> [Action] {
        var one = before
        guard let point = fingers[one.id] else { return leave(one, fingers, now) }
        if fingers.count > 1, !(isDown && (one.hasMoved || isHolding)) {
            let actions = one.isAgain ? letGo() : []
            lastTap = nil
            return actions + more(fingers, one.began)
        }
        if one.hasMoved {
            let step = CGSize(width: point.x - one.last.x, height: point.y - one.last.y)
            guard step != .zero else { return [] }
            let time = max(now - one.at, 1.0 / 240)
            one.last = point
            one.at = now
            phase = .one(one)
            return mode == .trackpad ? [.move(step, time)] : [.point(point)]
        }

        // The distance covered before it counts as a movement is not sent: the pointer would jump.
        let isLanding = now - one.began <= Self.landing
        if !isLanding, !one.hasSettled {
            one.hasSettled = true
            one.start = one.last
        }
        one.last = point
        one.at = now
        defer { phase = .one(one) }
        guard distance(point, one.start) > (isLanding ? 8 : 3) else { return [] }
        one.hasMoved = true
        guard mode == .touch else { return isHolding ? press() : [] }
        if !isDown, one.isHeld || isHolding { return [.point(one.landed)] + press() + [.point(point)] }
        return [.point(point)]
    }

    private mutating func leave(_ one: One, _ fingers: [Int: CGPoint], _ now: TimeInterval) -> [Action] {
        phase = fingers.isEmpty ? .idle : .waiting
        let isTap = !one.hasMoved && now - one.began < Self.longestTap
        if one.isAgain {
            guard isTap else { return letGo() }
            return letGo() + tap(one.landed, now)
        }
        if one.hasMoved {
            guard mode == .touch, isDown else { return [] }
            isHolding = false
            return letGo()
        }
        if one.isHeld {
            isHolding = false
            return [.point(one.landed), .rightClick]
        }
        guard isTap else { return [] }
        if isHolding {
            isHolding = false
            if mode == .trackpad { return letGo() }
        }
        let place: [Action] = mode == .touch && !one.isSecond ? [.point(one.landed)] : []
        if rightNext {
            rightNext = false
            return place + [.rightClick]
        }
        return place + tap(one.landed, now)
    }

    private mutating func tap(_ point: CGPoint, _ now: TimeInterval) -> [Action] {
        lastTap = (now, lastTap.map { now - $0.at < 0.8 && distance($0.point, point) < 40 ? $0.point : point } ?? point)
        let actions = press()
        releaseAt = now + Self.release
        return actions
    }

    private mutating func press() -> [Action] {
        guard !isDown else { return [] }
        isDown = true
        return [.press]
    }

    private mutating func letGo() -> [Action] {
        releaseAt = nil
        guard isDown else { return [] }
        isDown = false
        return [.release]
    }

    // MARK: More fingers

    private mutating func more(_ fingers: [Int: CGPoint], _ began: TimeInterval) -> [Action] {
        let actions = isHolding ? [] : letGo()
        let place = middle(fingers), gap = self.gap(fingers)
        phase = fingers.count == 2
            ? .two(Two(ids: Set(fingers.keys), start: place, startGap: gap, began: began, last: place, gap: gap, at: began))
            : .three(began: began, start: place, hasMoved: false)
        return actions
    }

    private mutating func follow(_ before: Two, _ fingers: [Int: CGPoint], _ now: TimeInterval) -> [Action] {
        var two = before
        if fingers.count >= 3 {
            if two.kind == .undecided { phase = .three(began: two.began, start: middle(fingers), hasMoved: false) }
            return []
        }
        guard Set(fingers.keys) == two.ids else {
            phase = fingers.isEmpty ? .idle : .waiting
            switch two.kind {
            case .undecided:
                guard now - two.began < Self.longestTap else { return [] }
                return (mode == .touch ? [.point(two.start)] : []) + [.rightClick]
            case .scroll: return [.scrollEnded(now - two.at < 0.06 ? two.speed : .zero)]
            case .pinch: return []
            }
        }
        let place = middle(fingers), gap = self.gap(fingers)
        if two.kind == .undecided {
            let spread = abs(gap - two.startGap), travel = distance(place, two.start)
            if spread > 16, spread > travel {
                two.kind = .pinch
            } else if travel > 8 {
                two.kind = .scroll
            } else {
                return []
            }
            two.last = place
            two.gap = gap
            two.at = now
            phase = .two(two)
            // The wheel turns what is under the pointer.
            return two.kind == .scroll && mode == .touch ? [.point(two.start)] : []
        }
        let step = CGSize(width: place.x - two.last.x, height: place.y - two.last.y)
        let factor = two.gap > 1 ? gap / two.gap : 1
        let time = CGFloat(max(now - two.at, 1.0 / 240))
        two.speed = CGSize(width: two.speed.width * 0.6 + step.width / time * 0.4, height: two.speed.height * 0.6 + step.height / time * 0.4)
        two.last = place
        two.gap = gap
        two.at = now
        phase = .two(two)
        if two.kind == .pinch { return [.zoom(factor, around: place, moved: step)] }
        return step == .zero ? [] : [.scroll(step)]
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func middle(_ fingers: [Int: CGPoint]) -> CGPoint {
        let count = CGFloat(max(1, fingers.count))
        let x = fingers.values.map(\.x).reduce(0, +), y = fingers.values.map(\.y).reduce(0, +)
        return CGPoint(x: x / count, y: y / count)
    }

    private func gap(_ fingers: [Int: CGPoint]) -> CGFloat {
        let points = Array(fingers.values)
        return points.count < 2 ? 0 : distance(points[0], points[1])
    }
}
