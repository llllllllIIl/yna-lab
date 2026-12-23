import Foundation
import Observation

/// The user's hand on the PC: the pointer that the phone draws, the part of the monitor in view, buttons, wheel and
/// words. It knows nothing about the network: what it does goes out through `send`.
@MainActor
@Observable
final class RemoteHand {
    enum Surface {
        /// The PC's picture.
        case picture
        /// The empty area under it when the phone is upright: always a trackpad.
        case pad
    }

    private(set) var mode = TouchMachine.Mode.trackpad
    /// "Trascina" is lit: the left button is held, or the next finger will hold it.
    private(set) var isDragging = false
    /// "Destro" is lit: the next tap is a right click.
    private(set) var isRightNext = false
    private(set) var modifiers = Modifiers()
    /// What is in the field; the PC has the same words.
    private(set) var text = ""
    /// The PC listens to us now.
    private(set) var isReady = false
    /// Fingers have been on the pad since the page was opened.
    private(set) var hasUsedPad = false

    @ObservationIgnored private(set) var viewport = Viewport()
    /// In pixels of the monitor; nil until the PC says where it is.
    @ObservationIgnored private(set) var pointer: CGPoint?
    @ObservationIgnored private(set) var isPointerVisible = true

    @ObservationIgnored var send: (ScreenInput) -> Void = { _ in }
    /// The picture or the pointer have to be placed again.
    @ObservationIgnored var placed: () -> Void = {}
    /// A click: the ring around the pointer.
    @ObservationIgnored var clicked: () -> Void = {}
    @ObservationIgnored var wantsKeyboard: () -> Void = {}

    @ObservationIgnored private var machine = TouchMachine()
    @ObservationIgnored private var surface: Surface?
    @ObservationIgnored private var lastTouch: CGPoint?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var wheel = WheelMotion()
    @ObservationIgnored private var clock: FrameClock?
    /// The words the PC already has.
    @ObservationIgnored private var sent = ""
    @ObservationIgnored private var movedAt = -Double.infinity
    /// What the PC said about its pointer while the finger was moving it.
    @ObservationIgnored private var latePointer: CGPoint?
    @ObservationIgnored private var lateCheck: Task<Void, Never>?

    /// The PC answers with old positions for a while after the finger stops.
    private static let echo: TimeInterval = 0.6

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Connection

    /// When the PC stops listening it lets go of everything by itself; the words wait here until it is back.
    func listen(_ on: Bool) {
        guard on != isReady else { return }
        isReady = on
        if on {
            if text != sent { write(text) }
        } else {
            machine.forget()
            stopWheel()
            showKeys()
        }
    }

    /// The page closes or something covers it: nothing stays pressed.
    func letGo() {
        perform(machine.cancel())
        surface = nil
        stopWheel()
        showKeys()
    }

    // MARK: Picture

    func resize(to size: CGSize) {
        viewport.resize(to: size)
        if let pointer { viewport.follow(pointer) }
        placed()
    }

    func show(monitor size: CGSize) {
        if size != viewport.content { pointer = nil }
        viewport.show(size)
        placed()
    }

    /// The PC says where its pointer is: moved by its own mouse, by a program, or by us a moment ago.
    func pointerMoved(to pixel: CGPoint, isVisible: Bool) {
        isPointerVisible = isVisible
        guard pointer == nil || (surface == nil && now - movedAt > Self.echo) else {
            latePointer = pixel
            lateCheck?.cancel()
            lateCheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.echo + 0.1))
                guard !Task.isCancelled, let self, let pixel = self.latePointer else { return }
                self.pointerMoved(to: pixel, isVisible: self.isPointerVisible)
            }
            return
        }
        latePointer = nil
        pointer = pixel
        viewport.follow(pixel)
        placed()
    }

    // MARK: Fingers

    func touches(_ fingers: [Int: CGPoint], on surface: Surface, at time: TimeInterval) {
        if self.surface == nil {
            guard !fingers.isEmpty else { return }
            self.surface = surface
            machine.mode = surface == .pad ? .trackpad : mode
            stopWheel()
            lastTouch = nil
            if surface == .pad { hasUsedPad = true }
        }
        guard self.surface == surface else { return }
        perform(machine.update(fingers, at: time))
        if fingers.isEmpty {
            self.surface = nil
            machine.mode = mode
        }
        schedule()
        showKeys()
    }

    func cancelTouches(on surface: Surface) {
        guard self.surface == surface else { return }
        letGo()
    }

    private func schedule() {
        deadline?.cancel()
        guard let at = machine.deadline else { return }
        deadline = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(max(0, at - self.now)))
            guard !Task.isCancelled else { return }
            self.perform(self.machine.tick(self.now))
            self.schedule()
            self.showKeys()
        }
    }

    private func perform(_ actions: [TouchMachine.Action]) {
        for action in actions {
            switch action {
            case .move(let step, let time): push(step, time)
            case .point(let place): point(place)
            case .press:
                forgetWords()
                tell(.button(.left, down: true))
                clicked()
                Haptics.soft()
            case .release: tell(.button(.left, down: false))
            case .rightClick: rightClick()
            case .held: Haptics.threshold()
            case .scroll(let step): turn(step)
            case .scrollEnded(let speed): coast(speed)
            case .zoom(let factor, let place, let moved):
                if surface == .pad {
                    viewport.pinch(factor, around: pointer.map(viewport.point(of:)) ?? middle)
                } else {
                    viewport.pinch(factor, around: place)
                    viewport.pan(moved)
                }
                placed()
            case .keyboard: wantsKeyboard()
            }
        }
    }

    private var middle: CGPoint { CGPoint(x: viewport.container.width / 2, y: viewport.container.height / 2) }

    private func push(_ step: CGSize, _ time: TimeInterval) {
        guard isReady else { return }
        var from = pointer ?? viewport.pixel(at: middle)
        // After looking at another part of the enlarged picture the pointer comes there, not the picture back to it.
        if viewport.isZoomed, !CGRect(origin: .zero, size: viewport.container).contains(viewport.point(of: from)) {
            from = viewport.pixel(at: middle)
        }
        let far = PointerMotion.delta(step, time: time, scale: viewport.scale)
        move(to: CGPoint(x: from.x + far.width, y: from.y + far.height))
        if let pointer { viewport.follow(pointer) }
        placed()
    }

    private func point(_ place: CGPoint) {
        guard isReady else { return }
        if let lastTouch { viewport.lean(place, CGSize(width: place.x - lastTouch.x, height: place.y - lastTouch.y)) }
        lastTouch = place
        move(to: viewport.pixel(at: place))
        placed()
    }

    private func move(to pixel: CGPoint) {
        let size = viewport.content
        guard size.width > 1, size.height > 1 else { return }
        let inside = CGPoint(x: min(max(pixel.x, 0), size.width - 1), y: min(max(pixel.y, 0), size.height - 1))
        pointer = inside
        movedAt = now
        latePointer = nil
        func share(_ value: CGFloat, _ length: CGFloat) -> Double { (Double(value / (length - 1)) * 100_000).rounded() / 100_000 }
        tell(.move(x: share(inside.x, size.width), y: share(inside.y, size.height)))
    }

    // MARK: Buttons

    func use(_ mode: TouchMachine.Mode) {
        guard mode != self.mode else { return }
        letGo()
        self.mode = mode
        machine.mode = mode
    }

    /// "Trascina": takes what is under the pointer, or lets it go.
    func toggleDrag() {
        guard isReady else { return refuse() }
        perform(machine.setHolding(!isDragging))
        showKeys()
    }

    /// "Destro": at once where the pointer is; in touch mode on the next tap, because the finger decides where.
    func rightKey() {
        guard isReady else { return refuse() }
        if mode == .trackpad { rightClick() } else { machine.rightNext.toggle() }
        showKeys()
    }

    private func rightClick() {
        forgetWords()
        tell(.button(.right, down: true))
        tell(.button(.right, down: false))
        clicked()
        Haptics.soft()
    }

    private func showKeys() {
        if isDragging != machine.isHolding { isDragging = machine.isHolding }
        if isRightNext != machine.rightNext { isRightNext = machine.rightNext }
    }

    // MARK: Wheel

    /// Fingers that scroll, on the picture or on the lane "Scorri".
    func turn(_ step: CGSize) {
        let (dx, dy) = wheel.units(step)
        if dx != 0 || dy != 0 { tell(.wheel(dx: dx, dy: dy)) }
    }

    /// The fingers left at this speed: the page runs on and slows down.
    func coast(_ speed: CGSize) {
        guard isReady else { return }
        wheel.run(speed)
        guard wheel.isRunning else { return }
        let clock = self.clock ?? ScreenClock()
        clock.onFrame = { [weak self] time in
            guard let self else { return }
            turn(wheel.step(time))
            if !wheel.isRunning { self.clock?.stop() }
        }
        self.clock = clock
        clock.start()
    }

    /// The arrows of the lane: up or down by one notch.
    func notch(up: Bool) {
        guard isReady else { return refuse() }
        stopWheel()
        tell(.wheel(dx: 0, dy: up ? WheelMotion.notch : -WheelMotion.notch))
    }

    func stopWheel() {
        clock?.stop()
        wheel.stop()
    }

    // MARK: Words and keys

    /// The field has changed. The PC gets the difference: letters, corrections of the keyboard, dictated words.
    func write(_ new: String) {
        if text != new { text = new }
        guard isReady else { return }
        let edit = TypingDiff.edit(from: sent, to: new)
        sent = new
        var rest = Substring(edit.text), erase = edit.erase
        while erase > 0 || !rest.isEmpty {
            tell(.text(String(rest.prefix(1000)), erase: erase))
            rest = rest.dropFirst(1000)
            erase = 0
        }
    }

    /// Several lines pasted at once: a new line in them never presses Enter.
    func paste(_ lines: String) {
        guard isReady else { return refuse() }
        write(text + lines)
        forgetWords()
    }

    /// One character from the iPhone's keyboard with Ctrl, Alt or Win lit. False: it has to be written.
    func combine(_ character: String) -> Bool {
        guard modifiers.isActive, let name = Modifiers.name(of: character) else { return false }
        press(name)
        return true
    }

    /// A key of the PC, together with the modifiers that are lit.
    func press(_ key: String) {
        guard isReady else { return refuse() }
        forgetWords()
        tell(.key(modifiers.combine(key)))
    }

    /// While there are words in the field it takes away the last letter there and on the PC.
    func backspace() {
        if text.isEmpty || modifiers.isActive { press("backspace") } else { write(String(text.dropLast())) }
    }

    func tap(_ modifier: Modifiers.Key) { modifiers.tap(modifier, at: now) }

    /// The cursor on the PC has moved: what was written before cannot be corrected any more from here.
    private func forgetWords() {
        guard isReady else { return }
        if !text.isEmpty { text = "" }
        sent = ""
    }

    private func tell(_ input: ScreenInput) {
        if isReady { send(input) }
    }

    private func refuse() { Haptics.warning() }
}
