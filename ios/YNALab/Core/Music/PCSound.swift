import AVFAudio
import Observation

/// The PC's sound on the phone, for hours, also with the screen off: it finds the PC again by itself,
/// makes room for calls and alarms, and says how things really are.
@MainActor
@Observable
final class PCSound {
    enum State: Equatable {
        case off
        /// The first time.
        case connecting
        case playing
        /// The link fell: it tries again by itself.
        case waiting
        case paused(Reason)
    }

    enum Reason: Equatable {
        /// A call with Claude, an alarm, a ringtone.
        case app
        /// A phone call, another app that took the sound.
        case phone
        /// The headphones went away: the music must not come out of the loudspeaker.
        case headphones
    }

    private(set) var state = State.off
    /// Between the PC and the ear, in tenths of a second; nil until it is known.
    private(set) var delay: Double?

    var isOn: Bool { state != .off }

    @ObservationIgnored let engine: SoundEngine
    /// It gave up, with a sentence for the user.
    @ObservationIgnored var onEnd: (String) -> Void = { _ in }

    @ObservationIgnored private let connection: Connection
    @ObservationIgnored private let sound: AudioSessionOwner
    @ObservationIgnored private var lease: AudioSessionOwner.Lease?
    @ObservationIgnored private var link: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var socket: BridgeSocket?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var restarts: [Date] = []
    /// The network of the house could not carry the plain samples.
    @ObservationIgnored private var needsLess = false

    init(connection: Connection, sound: AudioSessionOwner, engine: SoundEngine) {
        self.connection = connection
        self.sound = sound
        self.engine = engine
        engine.onStop = { [weak self] in self?.engineStopped() }
        connection.onChange { [weak self] state in
            if state == .online { self?.nap?.cancel() }
        }
    }

    // MARK: On and off

    func start() throws {
        guard !isOn else { return }
        lease = try sound.take(.playback) { [weak self] paused in self?.makeRoom(paused) }
        observe()
        needsLess = false
        restarts = []
        state = .connecting
        // Taken while a call goes on: the owner has already told us to wait.
        if lease?.isPaused == true { state = .paused(.app) } else { connect() }
    }

    func stop() {
        guard isOn else { return }
        state = .off
        disconnect()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        sound.release(lease)
        lease = nil
    }

    /// After the headphones, or a phone call that did not give the sound back.
    func resume() {
        guard case .paused(let reason) = state, reason != .app else { return }
        do {
            try sound.reassert()
            state = .connecting
            connect()
        } catch {
            PhoneLog.warning(.audio, "sound not given back", ["error": "\(error)"])
        }
    }

    /// The app is in front again: a phone call may have ended without a word.
    func becameActive() {
        if state == .paused(.phone) { resume() }
    }

    private func pause(_ reason: Reason) {
        guard isOn else { return }
        state = .paused(reason)
        disconnect()
    }

    private func makeRoom(_ needed: Bool) {
        if needed {
            // The headphones wait for the user's finger, also after a call.
            if state != .paused(.headphones) { pause(.app) }
        } else if state == .paused(.app) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                guard self.state == .paused(.app), self.lease?.isPaused == false else { return }
                self.state = .connecting
                self.connect()
            }
        }
    }

    private func disconnect() {
        link?.cancel()
        link = nil
        nap?.cancel()
        socket?.close()
        socket = nil
        engine.stop()
        engine.buffer.clear()
        delay = nil
    }

    // MARK: The link

    private func connect() {
        link?.cancel()
        link = Task { [weak self] in await self?.stayConnected() }
    }

    private func stayConnected() async {
        var backoff = Backoff(), lost: Date?
        while !Task.isCancelled {
            let began = Date()
            let problem = await listen()
            guard !Task.isCancelled else { return }
            if let problem { return give(up: problem) }
            if Date().timeIntervalSince(began) > 10 {
                backoff.worked()
                lost = nil
            }
            let since = lost ?? Date()
            lost = since
            if Date().timeIntervalSince(since) > 600 { return give(up: "Il PC non risponde da dieci minuti.") }
            state = .waiting
            delay = nil
            let wait = backoff.next()
            let nap = Task { _ = try? await Task.sleep(for: .seconds(wait)) }
            self.nap = nap
            await nap.value
        }
    }

    private func give(up reason: String) {
        stop()
        onEnd(reason)
    }

    /// One connection, until it falls. Returns a sentence when trying again is useless.
    private func listen() async -> String? {
        let isHome = [.lan, .hotspot].contains(connection.current?.kind) && !needsLess
        guard let request = connection.client.socket("/ws/audio", [URLQueryItem(name: "codec", value: isHome ? "pcm16" : "aac")]) else { return nil }
        let socket = BridgeSocket(request)
        self.socket = socket
        let feed = SoundFeed(buffer: engine.buffer, isHome: isHome)
        let watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { self?.check(feed, socket) }
            }
        }
        defer {
            watch.cancel()
            socket.close()
            if self.socket === socket { self.socket = nil }
        }
        socket.connect()
        do {
            for try await event in feed.events(socket) {
                switch event {
                case .format(let format): try engine.start(sampleRate: format.sampleRate)
                case .refused(let sentence): return sentence
                }
            }
        } catch let error as SoundEngine.Failure {
            PhoneLog.error(.audio, "engine", ["error": "\(error)"])
            return "Il telefono non riesce a riprodurre l'audio."
        } catch {
            if !Task.isCancelled { connection.report(BridgeError.offline) }
        }
        return nil
    }

    /// Two or three times a second: is sound still arriving, is there enough of it?
    private func check(_ feed: SoundFeed, _ socket: BridgeSocket) {
        guard self.socket === socket else { return }
        let news = feed.look(at: Date.timeIntervalSinceReferenceDate)
        if news.silentFor > 2.5 { return socket.close() }
        if news.dryOuts >= 3, !needsLess, [.lan, .hotspot].contains(connection.current?.kind) {
            PhoneLog.warning(.audio, "network too slow for plain samples")
            needsLess = true
            return socket.close()
        }
        guard news.hasFormat, engine.isRunning else { return }
        if state != .playing { state = .playing }
        let session = AVAudioSession.sharedInstance()
        let seconds = 0.04 + Double(connection.latencyMs ?? 0) / 2000 + news.ready + session.outputLatency + session.ioBufferDuration
        let rounded = (seconds * 10).rounded(.up) / 10
        if delay == nil || abs((delay ?? 0) - seconds) > 0.1 { delay = rounded }
    }

    // MARK: What the system says

    private func observe() {
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (Notification) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { act(note) }
            })
        }
        on(AVAudioSession.interruptionNotification) { [weak self] in self?.interrupted($0) }
        on(AVAudioSession.routeChangeNotification) { [weak self] in self?.routeChanged($0) }
        on(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in self?.engineStopped() }
    }

    private func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        switch AVAudioSession.InterruptionType(rawValue: raw) {
        case .began:
            if case .paused = state { return }
            pause(.phone)
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if state == .paused(.phone), options.contains(.shouldResume) { resume() }
        default: break
        }
    }

    private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, state != .off else { return }
        if case .paused = state { return }
        pause(.headphones)
    }

    /// Another output with another rhythm: the engine starts again, unless it stops continuously.
    private func engineStopped() {
        guard link != nil else { return }
        let now = Date()
        restarts = restarts.filter { now.timeIntervalSince($0) < 10 } + [now]
        guard restarts.count <= 5 else { return give(up: "Il telefono non riesce a riprodurre l'audio.") }
        do {
            try sound.reassert()
        } catch {
            return pause(.phone)
        }
        engine.stop()
        engine.buffer.clear()
        connect()
    }
}

/// Reads one connection away from the main thread and keeps the account of what arrives.
final class SoundFeed: @unchecked Sendable {
    enum Event: Sendable {
        case format(SoundFormat)
        /// The PC cannot: its sentence.
        case refused(String)
    }

    struct News: Equatable {
        var hasFormat = false
        /// Seconds without packets.
        var silentFor = 0.0
        /// Seconds of sound in the buffer.
        var ready = 0.0
        /// How many times it ran out in the last minute.
        var dryOuts = 0
    }

    private let buffer: SoundBuffer
    private let lock = NSLock()
    private var policy: JitterPolicy
    private var format: SoundFormat?
    private var decoder: SoundDecoder?
    private var lastPacket: TimeInterval
    private var isQuiet = true
    private var seenEmpty: Int
    private var dryOuts: [TimeInterval] = []

    init(buffer: SoundBuffer, isHome: Bool, now: TimeInterval = Date.timeIntervalSinceReferenceDate) {
        self.buffer = buffer
        policy = JitterPolicy(isHome: isHome, now: now)
        // The PC may need a moment to start: the first packet can take longer than the next ones.
        lastPacket = now + 3
        seenEmpty = buffer.timesEmpty
    }

    /// Only what the main actor must know; the samples go straight to the buffer.
    func events(_ socket: BridgeSocket) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { out in
            let reading = Task.detached(priority: .high) {
                do {
                    for try await message in socket.messages {
                        if let event = self.receive(message, now: Date.timeIntervalSinceReferenceDate) { out.yield(event) }
                    }
                    out.finish()
                } catch {
                    out.finish(throwing: error)
                }
            }
            out.onTermination = { _ in reading.cancel() }
        }
    }

    func receive(_ message: BridgeSocket.Message, now: TimeInterval) -> Event? {
        switch message {
        case .text(let data):
            struct Kind: Decodable { let type: String; let message: String? }
            guard let kind = try? BridgeJSON.decoder.decode(Kind.self, from: data) else { return nil }
            if kind.type == "error" { return .refused(kind.message ?? "Il PC non riesce a catturare il suo audio.") }
            guard kind.type == "format", let format = try? BridgeJSON.decoder.decode(SoundFormat.self, from: data) else { return nil }
            buffer.clear()
            guard let decoder = SoundDecoder(format, into: buffer) else { return .refused("Il telefono non conosce il formato dell'audio del PC.") }
            lock.withLock {
                self.format = format
                self.decoder = decoder
                lastPacket = now
                isQuiet = true
                buffer.setTarget(Int(policy.target * format.sampleRate))
            }
            return .format(format)
        case .binary(let data):
            guard let packet = SoundPacket(data), let decoder = lock.withLock({ self.decoder }) else { return nil }
            decoder.take(packet)
            lock.withLock {
                lastPacket = now
                isQuiet = decoder.isQuiet
            }
            return nil
        }
    }

    /// Called regularly: also decides how much sound to keep ready.
    func look(at now: TimeInterval) -> News {
        lock.withLock {
            guard let format else { return News(silentFor: now - lastPacket) }
            let empty = buffer.timesEmpty
            // When the PC is quiet there is nothing to run out of.
            if empty != seenEmpty, !isQuiet {
                policy.ranOut(now: now)
                dryOuts.append(now)
            } else {
                policy.packet(now: now)
            }
            seenEmpty = empty
            dryOuts.removeAll { now - $0 > 60 }
            buffer.setTarget(Int(policy.target * format.sampleRate))
            return News(hasFormat: true, silentFor: now - lastPacket, ready: Double(buffer.length) / format.sampleRate, dryOuts: dryOuts.count)
        }
    }
}
