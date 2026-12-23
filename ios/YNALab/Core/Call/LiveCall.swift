@preconcurrency import AVFoundation
import UIKit

/// A call while it lasts: takes what happens to `CallMachine` and does what the machine says.
@MainActor
final class LiveCall {
    /// At every change of what the user sees.
    var onScene: (CallScene) -> Void = { _ in }
    var onEnd: (String?) -> Void = { _ in }

    private let eye: PhoneEye
    private let app: AppModel
    private let kind: CallKind
    private var machine: CallMachine
    private let sound: CallSound
    private let voice: CallVoice
    private let ear: Ear
    private var link: CallLink!
    private var listener: (any Listener)?
    private let notices: CallNotices

    private let id = UUID().uuidString.lowercased()
    private var context = CallContext()
    /// What the PC already knows; nil: nothing.
    private var toldContext: CallContext?
    /// The PC is not there and the phone already spoke for it: when the PC comes, it must not say good morning again.
    private var readsTheDay = false

    /// Requests of Claude that the phone is carrying out.
    private var working: Set<String> = []

    private var turn = EndOfTurn()
    private var isSettling = false
    private var hearsSince: Date?
    /// What the microphone is listened to for, now.
    private var attention = CallMachine.Ear.closed
    private var clock: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var hearing: Task<Void, Never>?
    private var isInFront = true
    private var watchers: [NSObjectProtocol] = []

    init(_ kind: CallKind, chat: String?, app: AppModel) {
        self.kind = kind
        self.app = app
        machine = CallMachine(kind: kind, chat: chat, at: Self.now)
        let ear = Ear()
        self.ear = ear
        sound = CallSound(owner: app.sound) { ear.hear($0) }
        voice = CallVoice(output: sound.output, maker: PhoneSpeech.maker(app.voices.phoneVoice), usesPC: app.voices.pcVoice != nil, speed: app.voices.speed)
        eye = PhoneEye(client: { app.connection.client })
        notices = CallNotices(app.notifications)
        connect()
    }

    /// Seconds that never go back, also when the phone changes its clock.
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func connect() {
        link = CallLink(request: { [weak self] in self?.app.connection.client.socket("/ws/call") }, hello: { [weak self] in self?.hello($0) })
        link.onMessage = { [weak self] message in
            guard let self else { return }
            if case .noAudio(let id) = message { voice.noSound(for: id) }
            happens(.fromPC(message))
        }
        link.onSound = { [weak self] in self?.voice.receive(sound: $2, rate: $1, for: $0) }
        link.onLost = { [weak self] in
            self?.app.connection.report(BridgeError.offline)
            self?.happens(.linkLost)
        }
        voice.onBegin = { [weak self] in self?.happens(.saying($0)) }
        voice.onProgress = { [weak self] in self?.happens(.said($0)) }
        voice.onEnd = { [weak self] in self?.happens(.finished($0)) }
        ear.onTalksOver = { [weak self] in self?.happens(.talksOver) }
        ear.onVoice = { [weak self] in self?.voiceIsThere() }
        sound.onState = { [weak self] in self?.soundBecame($0) }
        sound.onRoute = { [weak self] in self?.happens(.headphones(SoundWatch.isOnHeadphones)) }
        eye.onSeen = { [weak self] in self?.happens(.phoneSeen($0)) }
        notices.onAnswer = { [weak self] answer in
            switch answer {
            case .allow(let allow): self?.happens(.answer(allow))
            case .resume: self?.happens(.retry)
            }
        }
    }

    // MARK: Life

    func start() {
        onScene(machine.scene)
        PhoneLog.info(.call, "start", ["kind": kind.rawValue, "voice": app.voices.pcVoice == nil ? "phone" : "pc"])
        watchTheApp()
        link.open()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                self?.beat()
            }
        }
        starting = Task { [weak self] in
            guard let self else { return }
            #if !targetEnvironment(simulator)
            if await !AVAudioApplication.requestRecordPermission() {
                happens(.mute(true))
                explainMicrophone()
            }
            #endif
            guard !Task.isCancelled else { return }
            async let ears: Void = startListening()
            await sound.start()
            await ears
            #if !targetEnvironment(simulator)
            // Claude can ask for something also when the phone is in a pocket.
            if !Task.isCancelled, await app.notifications.isAllowed() == nil { _ = await app.notifications.askPermission() }
            #endif
        }
    }

    func say(_ text: String) { happens(.typed(text)) }
    func interrupt() { happens(.interrupt) }
    func answer(_ allow: Bool) { happens(.answer(allow)) }
    func read(chat: String) { happens(.read(chat: chat)) }
    func hangUp() { happens(.hangUp) }

    func retry() {
        happens(.retry)
        if listener == nil { restartListening() }
    }

    func mute(_ on: Bool) {
        if !on, AVAudioApplication.shared.recordPermission == .denied { return explainMicrophone() }
        happens(.mute(on))
        sound.setMuted(on)
        if on { forgetWords() }
    }

    private func explainMicrophone() {
        app.banners.show(.init(title: "Il microfono è spento per YNA Lab", detail: "Accendilo, oppure scrivi a Claude.", glyph: .mic, key: "Impostazioni", isProblem: true) {
            PhoneSettings.open()
        })
    }

    func look(at sight: CallScene.Sight) {
        happens(.look(sight))
        eye.look(at: sight)
    }

    /// The PC answers again, perhaps from another address.
    func connectionIsBack() { link.tryNow() }

    var camera: AVCaptureSession? { eye.camera?.session }
    var claudeLevel: Double { sound.output.mouthLevel() }
    var userLevel: Double { ear.level }

    private func finish(_ text: String?) {
        clock?.cancel()
        starting?.cancel()
        hearing?.cancel()
        listener?.stop()
        listener = nil
        voice.silence()
        link.close()
        sound.stop()
        eye.stop()
        notices.stop()
        watchers.forEach { NotificationCenter.default.removeObserver($0) }
        watchers = []
        onEnd(text)
        onEnd = { _ in }
        onScene = { _ in }
    }

    // MARK: The machine

    private func happens(_ event: CallMachine.Event) {
        let effects = machine.handle(event, at: Self.now)
        perform(effects)
    }

    private func perform(_ effects: [CallMachine.Effect]) {
        for effect in effects { perform(effect) }
        onScene(machine.scene)
        listen(machine.ear)
    }

    private func perform(_ effect: CallMachine.Effect) {
        switch effect {
        case .say(let id, let text, let chat): link.send(.say(id: id, text: text, context: whatChanged(about: chat)))
        case .send(let message): link.send(message)
        case .connect:
            app.connection.kick()
            link.tryNow()
        case .reconnect: link.startOver()
        case .speak(let spoken): voice.speak(spoken)
        case .drop(let ids): voice.drop(ids)
        case .silence: voice.silence()
        case .hold(let on): voice.hold(on)
        case .falseAlarm: ear.wasWrong()
        case .tick: voice.tick()
        case .perform(let id, let op, let args): act(id, op, args)
        case .warn: Haptics.warning()
        case .notify(let approval): if !isInFront { notices.ask(approval) }
        case .withdraw(let id): notices.withdraw(id)
        case .readTheDay: readTheDay()
        case .resumeSound: sound.resume()
        case .end(let text): finish(text)
        case .log(let what, let data): PhoneLog.info(.call, what, data)
        }
    }

    /// Twenty times a second.
    private func beat() {
        voice.update()
        checkSentence()
        happens(.tick)
    }

    /// Something of the phone: at most ten seconds, whatever it is.
    private func act(_ id: String, _ op: String, _ args: JSONValue) {
        working.insert(id)
        let work = Task {
            do {
                acted(id, op, .done(try await app.perform(op, args)))
            } catch {
                acted(id, op, .failed(error as? PhoneActionError ?? .failed))
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(9))
            work.cancel()
            acted(id, op, .failed(.failed))
        }
    }

    /// The first answer counts.
    private func acted(_ id: String, _ op: String, _ result: ToPC.PhoneResult) {
        guard working.remove(id) != nil else { return }
        var data = ["op": op]
        if case .failed(let error) = result { data["error"] = error.rawValue }
        PhoneLog.info(.call, "phone action", data)
        happens(.result(id: id, result))
    }

    // MARK: What Claude knows

    private func hello(_ lastSeq: Int) -> ToPC.Hello {
        toldContext = nil
        return ToPC.Hello(callId: id, mode: readsTheDay ? .pc : kind, lastSeq: lastSeq, voice: app.voices.pcVoice, context: whatChanged(about: nil))
    }

    private func whatChanged(about chat: String?) -> JSONValue {
        context.sight = machine.scene.sight
        context.chat = chat ?? openChat
        context.agenda = app.agenda.forClaude(now: Now.date)
        let changes = context.changes(since: toldContext, now: Now.date)
        toldContext = context
        return changes
    }

    private var openChat: String? {
        guard app.router.tab == .claude, case .chat(let id)? = app.router.claude.last else { return nil }
        return id
    }

    private func readTheDay() {
        readsTheDay = true
        link.startOver()
        perform(machine.read(day: MorningReading.sentences(app.agenda.forClaude(now: Now.date), now: Now.date), at: Self.now))
    }

    // MARK: Hearing

    private func startListening() async {
        do {
            let listener = try await Listeners.start()
            guard !Task.isCancelled, !machine.isEnded else { return listener.stop() }
            listen(with: listener)
        } catch {
            guard !Task.isCancelled else { return }
            app.banners.problem("Non riesco ad ascoltarti", "Scrivi a Claude con la tastiera, ti risponde a voce.")
        }
    }

    private func listen(with new: any Listener) {
        listener = new
        new.onText = { [weak self] in self?.wordsBecame($0) }
        new.onFailure = { [weak self] error in
            PhoneLog.warning(.call, "recognizer stopped", ["error": String(describing: error).prefix(120).description])
            self?.restartListening()
        }
        ear.connect(new.sink)
        #if targetEnvironment(simulator)
        if let fake = new as? FakeListener {
            fake.isMyTurn = { [weak self] over in
                guard let self else { return false }
                let state = machine.scene.state
                if over { return state == .speaking }
                guard voice.isSilent else { return false }
                return state == .listening || state == .waiting
            }
            fake.onVoice = { [weak self] over in
                if over { self?.happens(.talksOver) }
                self?.voiceIsThere()
            }
        }
        #endif
    }

    private func restartListening() {
        guard hearing == nil else { return }
        listener?.stop()
        listener = nil
        ear.connect(nil)
        hearing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.startListening()
            self?.hearing = nil
        }
    }

    private func listen(_ new: CallMachine.Ear) {
        // Without echo cancelling the phone would hear Claude and answer itself.
        let possible = new == .overClaude && !sound.cancelsEcho ? .closed : new
        guard possible != attention else { return }
        attention = possible
        ear.listen(possible)
        hearsSince = nil
        if possible == .closed { forgetWords() }
    }

    private func forgetWords() {
        turn.reset()
        listener?.forget()
    }

    private func voiceIsThere() {
        turn.voice(at: Self.now)
        happens(.voice)
        // A voice but no words for a while: the recognizer is asleep.
        guard turn.text.isEmpty, attention == .open else { return hearsSince = nil }
        let since = hearsSince ?? Date()
        hearsSince = since
        if Date().timeIntervalSince(since) > 6 {
            hearsSince = nil
            PhoneLog.warning(.call, "voice without words")
            restartListening()
        }
    }

    private func wordsBecame(_ text: String) {
        guard attention != .closed else { return }
        hearsSince = nil
        turn.heard(text, at: Self.now)
        happens(.words(HeardText.corrected(text)))
    }

    private func checkSentence() {
        if hearsSince != nil, Self.now - turn.lastVoice > 1.5 { hearsSince = nil }
        guard !isSettling, turn.isOver(at: Self.now), let listener else { return }
        isSettling = true
        let asked = Self.now
        Task {
            defer { isSettling = false }
            let text = await listener.settle(within: .milliseconds(350))
            guard self.listener === listener, attention != .closed else { return }
            // Talking again in the meantime: the sentence was not over.
            guard turn.lastVoice <= asked || turn.isOver(at: Self.now) else { return }
            let said = Self.now - turn.lastVoice
            forgetWords()
            PhoneLog.info(.call, "sentence", ["after": String(format: "%.2f", said), "words": String(text.split(separator: " ").count)])
            happens(.sentence(text))
        }
    }

    // MARK: The phone around

    private func soundBecame(_ state: CallSound.State) {
        switch state {
        case .off: break
        case .on:
            notices.withdrawPause()
            voice.soundIsBack(speed: app.voices.speed)
            sound.setMuted(machine.scene.isMuted)
            happens(.sound(true))
            happens(.headphones(SoundWatch.isOnHeadphones))
        case .stopped:
            voice.soundIsGone()
            happens(.sound(false))
            if !isInFront { notices.pause() }
        }
    }

    private func watchTheApp() {
        func watch(_ name: Notification.Name, _ action: @escaping @MainActor @Sendable (LiveCall) -> Void) {
            watchers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated { action(self) }
            })
        }
        isInFront = UIApplication.shared.applicationState != .background
        watch(UIApplication.didEnterBackgroundNotification) { call in
            call.isInFront = false
            call.eye.appIsInFront(false)
            if let approval = call.machine.scene.approval, call.machine.isAsking { call.notices.ask(approval) }
            if call.sound.state == .stopped { call.notices.pause() }
        }
        watch(UIApplication.willEnterForegroundNotification) { call in
            call.isInFront = true
            call.eye.appIsInFront(true)
            call.notices.withdrawAll()
        }
    }
}
