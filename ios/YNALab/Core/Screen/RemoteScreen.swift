import Foundation
import Observation

/// One monitor of the PC, seen and used from the phone through /ws/video. It connects again by itself.
@MainActor
@Observable
final class RemoteScreen {
    enum Phase: Equatable {
        case opening
        case live
        /// The program in front runs as administrator and ignores us.
        case elevated
        /// Windows shows its lock screen, or one of its questions, to nobody.
        case locked
        case missing
        /// The PC is starting the picture again.
        case restarting
        /// No connection, trying again.
        case lost
        /// It cannot be done, with the PC's own sentence.
        case refused(String)

        var canBeUsed: Bool { self == .live || self == .elevated }
    }

    private(set) var phase = Phase.opening
    /// A picture of this monitor has arrived since it was opened.
    private(set) var hasPicture = false

    /// Width over height of the monitor.
    private(set) var proportions: CGFloat = 16 / 9

    let hand = RemoteHand()

    enum Outcome {
        case shown
        /// It continues a picture that is not here: it needs a complete one.
        case skipped
        case failed
    }

    /// Shows a picture and says how it went.
    @ObservationIgnored var show: (VideoPacket, @escaping @MainActor (Outcome) -> Void) -> Void = { _, done in done(.shown) }
    /// The next picture will be a complete one.
    @ObservationIgnored var restarted: () -> Void = {}
    @ObservationIgnored var shapeChanged: (PointerShape) -> Void = { _ in }

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var socket: BridgeSocket?
    @ObservationIgnored private var outbox = Outbox()
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var shapes: [Int: PointerShape] = [:]
    /// This phone could not decode the PC's video: single pictures instead.
    @ObservationIgnored private var wantsPictures = false
    @ObservationIgnored private var troubles = 0
    @ObservationIgnored private var askedAt = Date.distantPast
    @ObservationIgnored private var shown = 0
    @ObservationIgnored private var delays: [Double] = []
    @ObservationIgnored private var usedAt = Date.distantPast
    @ObservationIgnored private var waker: Task<Void, Never>?

    init(connection: Connection) {
        self.connection = connection
        hand.send = { [weak self] in
            self?.send($0)
            self?.stayAwake()
        }
    }

    // MARK: Life

    func open(_ screen: Int) {
        close()
        enter(.opening)
        hasPicture = false
        loop = Task { [weak self] in
            var wait = 0.3, refusals = 0
            while !Task.isCancelled {
                guard let self else { return }
                let didWork = await self.watch(screen)
                if Task.isCancelled { return }
                if case .refused = self.phase { return }
                // Everything else on the PC answers, this page does not: trying for ever would not help.
                refusals = didWork || !self.connection.isOnline ? 0 : refusals + 1
                if refusals > 5 { return self.enter(.refused("Il programma sul PC non apre questa pagina. Aggiornalo, oppure chiudilo e riaprilo.")) }
                if self.phase != .missing { self.enter(.lost) }
                self.connection.report(BridgeError.offline)
                wait = didWork ? 0.3 : min(wait * 1.7, 2.5)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Whatever was pressed is let go first. The PC does the same by itself when the connection ends.
    func close() {
        hand.letGo()
        hand.listen(false)
        loop?.cancel()
        loop = nil
        waker?.cancel()
        waker = nil
        guard let socket else { return }
        self.socket = nil
        let last = outbox.waiting.filter { !$0.isHousekeeping }
        outbox = Outbox()
        Task {
            for input in last { try? await socket.send(input) }
            socket.close()
        }
        if shown > 0 {
            let delay = delays.isEmpty ? 0 : delays.reduce(0, +) / Double(delays.count)
            PhoneLog.info(.screen, "closed", ["pictures": "\(shown)", "delay": "\(Int(delay))", "jpeg": "\(wantsPictures)"])
        }
        shown = 0
        delays = []
    }

    private func enter(_ new: Phase) {
        guard phase != new else { return }
        phase = new
        hand.listen(new.canBeUsed)
    }

    /// One connection, until it ends. True when the PC had answered.
    private func watch(_ screen: Int) async -> Bool {
        let query = [URLQueryItem(name: "screen", value: String(screen)), URLQueryItem(name: "codec", value: wantsPictures ? "jpeg" : "h264")]
        guard var request = connection.client.socket("/ws/video", query) else { return false }
        request.networkServiceType = .responsiveData
        let socket = BridgeSocket(request, maximumMessageSize: 8 << 20, pingEvery: 3)
        self.socket = socket
        outbox = Outbox()
        isSending = false
        shapes = [:]
        restarted()
        socket.connect()
        let pings = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.ping()
            }
        }
        var didWork = false
        do {
            for try await message in socket.messages {
                guard self.socket === socket else { break }
                didWork = true
                switch message {
                case .binary(let data): if let packet = VideoPacket(data) { receive(packet, from: socket) }
                case .text(let data): receive(data)
                }
            }
        } catch {
            PhoneLog.info(.screen, "connection ended")
        }
        pings.cancel()
        socket.close()
        if self.socket === socket { self.socket = nil }
        return didWork
    }

    // MARK: From the PC

    private func receive(_ packet: VideoPacket, from socket: BridgeSocket) {
        show(packet) { [weak self] outcome in
            guard let self, self.socket === socket else { return }
            guard outcome == .shown else { return self.needsCompletePicture(isTrouble: outcome == .failed) }
            // The PC sends fewer pictures when these come late.
            self.send(.ack(packet.number))
            self.shown += 1
            if !self.hasPicture { self.hasPicture = true }
            if packet.isKey { self.troubles = 0 }
        }
    }

    /// When complete pictures cannot be decoded either, single pictures always work.
    private func needsCompletePicture(isTrouble: Bool) {
        guard Date().timeIntervalSince(askedAt) > 0.7 else { return }
        askedAt = Date()
        if isTrouble { troubles += 1 }
        if troubles > 3, !wantsPictures {
            PhoneLog.warning(.screen, "video not decoded, asking for single pictures")
            wantsPictures = true
            socket?.close()
        } else {
            send(.refresh)
        }
    }

    private func receive(_ data: Data) {
        guard let news = try? BridgeJSON.decoder.decode(ScreenNews.self, from: data) else {
            return PhoneLog.warning(.screen, "message not understood")
        }
        switch news.type {
        case "video":
            guard let width = news.width, let height = news.height, width > 0, height > 0 else { return }
            if proportions != width / height { proportions = width / height }
            hand.show(monitor: CGSize(width: width, height: height))
        case "state":
            switch news.state {
            case "ok": enter(.live)
            case "elevated": enter(.elevated)
            case "locked": enter(.locked)
            case "missing": enter(.missing)
            default: enter(.restarting)
            }
        case "cursor": hand.pointerMoved(to: CGPoint(x: news.x ?? 0, y: news.y ?? 0), isVisible: news.visible ?? true)
        case "cursorShape":
            guard let id = news.id else { return }
            if let shape = PointerShape(news) { shapes[id] = shape }
            if let shape = shapes[id] { shapeChanged(shape) }
        case "pong":
            if let t = news.t {
                delays.append(max(0, Date().timeIntervalSinceReferenceDate * 1000 - t))
                if delays.count > 60 { delays.removeFirst() }
            }
        case "error": enter(.refused(news.message ?? "Il PC non riesce a mostrare questo schermo."))
        default: break
        }
    }

    // MARK: To the PC

    private func ping() { send(.ping(Date().timeIntervalSinceReferenceDate * 1000)) }

    /// The radio of the phone rests after a tenth of a second of silence, and what arrives then waits for it: measured on
    /// the mobile network, twice as long. While the user is at it, and a little after, small messages keep it awake.
    private func stayAwake() {
        usedAt = Date()
        guard waker == nil else { return }
        waker = Task { [weak self] in
            while let self, !Task.isCancelled, Date().timeIntervalSince(self.usedAt) < 2 {
                self.ping()
                try? await Task.sleep(for: .milliseconds(30))
            }
            if !Task.isCancelled { self?.waker = nil }
        }
    }

    /// One message at a time: while the network takes one, the positions of the pointer that follow become a single one.
    private func send(_ input: ScreenInput) {
        guard let socket else { return }
        outbox.add(input)
        guard !isSending else { return }
        isSending = true
        Task { [weak self] in
            while let self, self.socket === socket, let next = self.outbox.next() {
                do { try await socket.send(next) } catch { break }
            }
            if let self, self.socket === socket { self.isSending = false }
        }
    }
}
