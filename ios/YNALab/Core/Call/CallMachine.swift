import Foundation

/// The rules of a call, without sound, network or clock: what happens comes in as an `Event`, what must be done goes out
/// as `Effect`s, what the user sees is `scene`. Everything that waits has a limit, checked at every `tick`.
///
/// Always true, and tested:
/// 1. after the end nothing has an effect any more;
/// 2. a muted call goes on, and hears again as soon as the microphone is back, whatever it was doing;
/// 3. a yes counts only when the question was heard to the end, and only as a whole sentence; nothing is allowed by silence;
/// 4. every sentence of the user arrives at the PC once, also through a drop of the connection;
/// 5. what belongs to an answer the user interrupted is never heard.
struct CallMachine {
    enum Event {
        case fromPC(FromPC)
        /// The connection fell, or could not be made.
        case linkLost

        /// Claude's voice begins a sentence, how much of it was said, and its end. Never for sentences that were silenced.
        case saying(String)
        case said(Double)
        case finished(String)

        /// The user talks over Claude.
        case talksOver
        /// The user's voice is heard now.
        case voice
        /// The words so far, and the whole sentence after a real silence.
        case words(String)
        case sentence(String)

        case typed(String)
        case interrupt
        case answer(Bool)
        case mute(Bool)
        case look(CallScene.Sight)
        case read(chat: String)
        case retry
        case hangUp

        /// The phone did what Claude asked.
        case result(id: String, ToPC.PhoneResult)
        /// Somebody else took the sound, or it came back.
        case sound(Bool)
        case headphones(Bool)
        case phoneSeen(Bool)
        case tick
    }

    enum Effect: Equatable {
        /// `chat`: the one the sentence is about, when it is not the one open on the phone.
        case say(id: String, text: String, chat: String?)
        case send(ToPC)
        /// Connect now, without waiting for the next try.
        case connect
        /// Close this connection and make another one: it takes sentences and never confirms them.
        case reconnect
        case speak(Spoken)
        /// Sentences that did not begin yet and are not needed any more.
        case drop([String])
        case silence
        case hold(Bool)
        /// Claude was stopped and nobody had said anything.
        case falseAlarm
        /// A soft sound: "I heard you".
        case tick
        case perform(id: String, op: String, args: JSONValue)
        case warn
        case notify(CallScene.Approval)
        case withdraw(String)
        /// The morning call without the PC: the phone reads the day.
        case readTheDay
        /// Start the sound again.
        case resumeSound
        case end(String?)
        case log(String, [String: String])
    }

    /// A sentence for the voice.
    struct Spoken: Equatable {
        enum Kind: Equatable {
            /// Claude's own words, questions included: their sound may come from the PC.
            case claude
            /// Words of the phone that the user must hear.
            case phone
            /// Words of the phone that only fill a silence.
            case filler
        }
        let id: String
        let text: String
        let kind: Kind
        /// The sentence said once more, whose sound may still be there.
        var again: String?
    }

    private enum Link: Equatable {
        case connecting
        case online
        case offline
        /// Too long: the user decides, and in the meantime the phone goes on trying.
        case lost
    }

    private struct Say {
        let id: String
        let text: String
        let chat: String?
        var sentAt: TimeInterval
        var tries = 1
    }

    private struct Request {
        var approval: CallScene.Approval
        let sentence: String
        var wasHeard = false
        /// Times the phone asked again because the answer was not clear.
        var repeats = 0
        var leavesAt: TimeInterval?
        var isOpen: Bool { approval.outcome == nil }
    }

    /// What must be ignored because it belongs to an interrupted answer.
    private enum Deaf: Equatable {
        case no
        case untilTurnEnd
        case untilHeard(String)
    }

    let kind: CallKind
    private(set) var scene = CallScene()
    private(set) var isEnded = false

    private let firstChat: String?
    private let newID: () -> String
    private var now: TimeInterval
    private var effects: [Effect] = []

    private var link = Link.connecting
    private var linkSince: TimeInterval
    private var saidItIsGone = false
    private var hasSound = true
    private var soundSince: TimeInterval
    private var isMuted = false

    private var outbox: [Say] = []
    private var deaf = Deaf.no
    /// The PC is working on an answer.
    private var isRunning = false
    private var activity: (kind: String, text: String)?
    private var askedAt: TimeInterval = 0
    /// The last moment the user heard something, or finished talking.
    private var lastSound: TimeInterval = 0
    private var saidSomething = false

    private var queue: [Spoken] = []
    private var saying: String?
    /// Claude's voice was stopped because the user seems to talk.
    private var heldSince: TimeInterval?
    private var lastVoice: TimeInterval = 0

    private var requests: [Request] = []
    private var plainNoSince: TimeInterval?
    /// A no was taken while the user was still talking: the sentence it belongs to is on its way.
    private var answeredEarly: TimeInterval?
    private var results: [String: (ToPC.PhoneResult?, at: TimeInterval)] = [:]
    private var phrases = WaitingPhrases()
    private var phraseCount = 0
    private var readsTheDay = false
    private var farewell: (text: String?, by: TimeInterval)?

    init(kind: CallKind, chat: String? = nil, at now: TimeInterval, newID: @escaping () -> String = { UUID().uuidString.lowercased() }) {
        self.kind = kind
        firstChat = chat
        self.newID = newID
        self.now = now
        linkSince = now
        soundSince = now
        scene.sight = kind == .phone ? .none : .pc(0)
    }

    /// Whether the microphone must be listened to.
    enum Ear: Equatable {
        case closed, open
        /// Only somebody who talks over Claude.
        case overClaude
    }

    var ear: Ear {
        guard !isEnded, !isMuted, hasSound, scene.startedAt != nil || readsTheDay, farewell == nil else { return .closed }
        return saying != nil && heldSince == nil ? .overClaude : .open
    }

    /// The question on screen waits for a yes or a no.
    var isAsking: Bool { open != nil }

    private var open: Request? { requests.first { $0.isOpen && $0.approval.answer == nil } }

    // MARK: Events

    mutating func handle(_ event: Event, at time: TimeInterval) -> [Effect] {
        guard !isEnded else { return [] }
        now = max(now, time)
        effects = []
        switch event {
        case .fromPC(let message): receive(message)
        case .linkLost: linkFell()
        case .saying(let id): begins(id)
        case .said(let part): said(part)
        case .finished(let id): finished(id)
        case .talksOver: talksOver()
        case .voice: lastVoice = now
        case .words(let text): hears(text)
        case .sentence(let text): understood(text)
        case .typed(let text): typed(text)
        case .interrupt: interrupt()
        case .answer(let allow): answer(allow, by: "button")
        case .mute(let on): mute(on)
        case .look(let sight): scene.sight = sight
        case .read(let chat): read(chat)
        case .retry: retry()
        case .hangUp: end(nil)
        case .result(let id, let result):
            results[id] = (result, now)
            if link == .online { effects.append(.send(.result(id: id, result))) }
        case .sound(let on): sound(on)
        case .headphones(let on): scene.isOnHeadphones = on
        case .phoneSeen(let on): scene.isPhoneSeen = on
        case .tick: tick()
        }
        if !isEnded { scene.state = state }
        return effects
    }

    private var state: CallScene.State {
        if !hasSound { return now - soundSince > 6 ? .lost("La chiamata è in pausa") : .problem("In pausa: il suono è occupato") }
        if !readsTheDay || saying == nil {
            switch link {
            case .lost: return .lost("Il PC non risponde")
            case .offline where now - linkSince > 1.2: return .problem("Ho perso il PC, riprovo")
            case .connecting: return .connecting
            default: break
            }
        }
        if heldSince != nil { return .listening }
        if let saying, let spoken = queue.first(where: { $0.id == saying }), spoken.kind != .filler { return .speaking }
        if open != nil { return .waiting }
        guard isRunning || !outbox.isEmpty else { return .listening }
        if let activity { return .working(activity.text) }
        return .thinking
    }

    // MARK: From the PC

    private mutating func receive(_ message: FromPC) {
        switch message {
        case .ready(let resumed, let running, let approvals): ready(resumed: resumed, running: running, approvals: approvals)
        case .heard(let id):
            outbox.removeAll { $0.id == id }
            if deaf == .untilHeard(id) { deaf = .no }
            if deaf == .no { isRunning = true }
        case .activity(let kind, let text):
            guard deaf == .no, isRunning else { return }
            let words = SpeechText.clean(text)
            activity = (kind, words.isEmpty ? "Ci sta lavorando" : words)
        case .sentence(let id, let text): sentence(id, text)
        case .question(let question): asks(question)
        case .resolved(let id, let outcome): resolved(id, outcome)
        case .request(let id, let op, let args): request(id, op, args)
        case .showChat(let chat, let image):
            guard deaf == .no else { return }
            if scene.card?.chat != chat { scene.card = CallScene.ChatCard(chat: chat, images: []) }
            if let image, scene.card?.images.contains(image) == false { scene.card?.images.append(image) }
        case .turnEnd(let outcome, let error, let text): turnEnded(outcome, error, text)
        case .ended(let text):
            // Claude's last words first.
            farewell = (text, now + 8)
            leaveIfSilent()
        case .audio, .noAudio: break // for the voice
        }
    }

    private mutating func ready(resumed: Bool, running: Bool, approvals: [FromPC.Question]) {
        let first = scene.startedAt == nil
        let unsent = outbox.map(\.id)
        let away = now - linkSince
        link = .online
        linkSince = now
        if !resumed { activity = nil }
        effects.append(.log("ready", ["resumed": "\(resumed)", "after": Self.seconds(away)]))
        if first {
            scene.startedAt = Now.date
            greet()
        } else {
            if saidItIsGone { speak("Eccomi.", .phone) }
            if !resumed, isRunning, outbox.isEmpty {
                // The PC forgot the call: whatever it was answering is gone.
                speak("Ho perso il filo: me lo ridici?", .phone)
                isRunning = false
            }
            if resumed, deaf == .untilTurnEnd {
                // The interruption was lost with the connection, or its end was.
                if running { effects.append(.send(.interrupt)) } else { deaf = .no }
            } else if resumed, outbox.isEmpty {
                isRunning = running
            }
        }
        saidItIsGone = false
        if !resumed { deaf = .no }
        // Questions: the PC knows which ones are still open.
        for i in requests.indices where requests[i].isOpen && !approvals.contains(where: { $0.id == requests[i].approval.id }) {
            close(i, .cancelled)
        }
        for question in approvals {
            if let known = requests.first(where: { $0.approval.id == question.id }) {
                if let allow = known.approval.answer { effects.append(.send(.permission(id: question.id, allow: allow))) }
            } else {
                asks(question)
            }
        }
        for (id, result) in results where now - result.at < 12 {
            if let value = result.0 { effects.append(.send(.result(id: id, value))) }
        }
        for i in outbox.indices where unsent.contains(outbox[i].id) { send(i) }
    }

    private mutating func greet() {
        if let firstChat, outbox.isEmpty {
            ask("Leggi questa chat e dimmi in breve a che punto è e se mi serve rispondere.", chat: firstChat, shown: false)
            activity = ("chats", "Leggo la chat")
        } else if kind == .briefing, !readsTheDay {
            isRunning = true
            askedAt = now
            lastSound = now
        } else if outbox.isEmpty {
            speak(kind == .phone ? "Dimmi pure, ti guido io." : "Dimmi pure.", .filler)
        }
    }

    private mutating func sentence(_ id: String, _ text: String) {
        guard deaf == .no else { return }
        let words = SpeechText.clean(text)
        guard !words.isEmpty else { return effects.append(.log("sentence not for the ear", [:])) }
        guard !queue.contains(where: { $0.id == id }), !scene.lines.contains(where: { $0.id == id }) else { return }
        dropFillers()
        activity = nil
        if !saidSomething {
            saidSomething = true
            effects.append(.log("first words", ["after": Self.seconds(now - askedAt)]))
        }
        scene.lines.append(.init(id: id, isUser: false, text: words))
        enqueue(Spoken(id: id, text: words, kind: .claude))
    }

    private mutating func turnEnded(_ outcome: FromPC.Outcome, _ error: String?, _ text: String?) {
        switch deaf {
        case .untilHeard: return // the end of the answer that a newer sentence interrupted
        case .untilTurnEnd:
            deaf = .no
            isRunning = false
            activity = nil
            return
        case .no: break
        }
        isRunning = false
        activity = nil
        dropFillers()
        guard outcome == .error else { return }
        effects.append(.log("turn failed", ["error": error ?? "?"]))
        let words = Self.trouble(error, text)
        let id = "trouble-\(newID())"
        scene.lines.append(.init(id: id, isUser: false, text: words))
        enqueue(Spoken(id: id, text: words, kind: .phone))
    }

    /// The PC writes these sentences for the user; if one is missing or is the English of a program, the phone has its own.
    static func trouble(_ error: String?, _ text: String?) -> String {
        if let text, !SpeechText.isMachineTalk(text) {
            let words = SpeechText.clean(text)
            if !words.isEmpty { return words }
        }
        return switch error {
        case "login": "Sul PC Claude non è collegato al tuo account: apri Claude e accedi."
        case "limit": "Per ora hai finito l'uso di Claude: riprova più tardi."
        case "network": "Il PC non riesce a collegarsi a Claude: controlla la sua connessione."
        case "missing": "Sul PC non trovo Claude: va installato."
        default: "Qualcosa è andato storto: riprova a dirmelo."
        }
    }

    /// The PC takes back by itself what it no longer waits for: comparing clocks here would drop good requests.
    private mutating func request(_ id: String, _ op: String, _ args: JSONValue) {
        if let known = results[id] {
            // Asked again after a drop: the same answer, never the same action twice.
            if let value = known.0 { effects.append(.send(.result(id: id, value))) }
            return
        }
        results[id] = (nil, now)
        effects.append(.perform(id: id, op: op, args: args))
    }

    // MARK: The connection

    private mutating func linkFell() {
        guard link == .online else { return }
        link = .offline
        linkSince = now
        effects.append(.log("link lost", [:]))
    }

    private mutating func watchLink() {
        let away = now - linkSince
        switch link {
        case .online:
            guard let i = outbox.indices.first, now - outbox[i].sentAt > 4 else { return }
            if outbox[i].tries < 3 { send(i) } else {
                outbox[i].tries = 1
                outbox[i].sentAt = now
                effects.append(.reconnect)
            }
        case .connecting:
            if kind == .briefing, !readsTheDay, away > 6 { readTheDay() }
            if away > 14 { giveUp() }
        case .offline:
            if away > 4, !saidItIsGone, saying == nil {
                saidItIsGone = true
                speak("Ho perso il PC, riprovo.", .phone)
            }
            if away > 30 { giveUp() }
        case .lost:
            if away > 600 { end("Il PC non rispondeva più.") }
        }
    }

    private mutating func giveUp() {
        link = .lost
        effects.append(.log("gave up", [:]))
        if !readsTheDay { speak("Il PC non risponde. Puoi riprovare o riattaccare.", .phone) }
        saidItIsGone = true
    }

    private mutating func retry() {
        if !hasSound { effects.append(.resumeSound) }
        guard link == .lost || link == .offline else { return }
        link = scene.startedAt == nil ? .connecting : .offline
        linkSince = now
        effects.append(.connect)
    }

    private mutating func readTheDay() {
        readsTheDay = true
        effects.append(.readTheDay)
    }

    /// The phone's own words for the morning, when the PC is not there.
    mutating func read(day sentences: [String], at time: TimeInterval) -> [Effect] {
        guard !isEnded else { return [] }
        now = max(now, time)
        effects = []
        for text in sentences {
            let id = "day-\(newID())"
            scene.lines.append(.init(id: id, isUser: false, text: text))
            enqueue(Spoken(id: id, text: text, kind: .phone))
        }
        return effects
    }

    // MARK: Claude's voice

    private mutating func speak(_ text: String, _ kind: Spoken.Kind) {
        phraseCount += 1
        enqueue(Spoken(id: "phone-\(phraseCount)", text: text, kind: kind))
    }

    private mutating func enqueue(_ spoken: Spoken) {
        queue.append(spoken)
        effects.append(.speak(spoken))
    }

    private mutating func dropFillers() {
        let useless = queue.filter { $0.kind == .filler && $0.id != saying }.map(\.id)
        guard !useless.isEmpty else { return }
        queue.removeAll { useless.contains($0.id) }
        effects.append(.drop(useless))
    }

    private mutating func begins(_ id: String) {
        guard let spoken = queue.first(where: { $0.id == id }) else { return }
        saying = id
        lastSound = now
        if spoken.kind != .filler {
            scene.caption = spoken.text
            scene.spoken = 0
        }
    }

    /// Word by word: the screen is drawn again only when there is something new to see.
    private mutating func said(_ part: Double) {
        guard let saying, let spoken = queue.first(where: { $0.id == saying }), spoken.kind != .filler else { return }
        let words = Double(max(1, spoken.text.split(separator: " ").count))
        let step = min(1, (part * words).rounded(.down) / words)
        if step > scene.spoken { scene.spoken = step }
    }

    private mutating func finished(_ id: String) {
        guard let spoken = queue.first(where: { $0.id == id }) else { return }
        queue.removeAll { $0.id == id }
        if saying == id { saying = nil }
        lastSound = now
        if spoken.kind != .filler { scene.spoken = 1 }
        if let i = requests.firstIndex(where: { $0.sentence == id }) { requests[i].wasHeard = true }
        leaveIfSilent()
    }

    private mutating func silence() {
        heldSince = nil
        guard !queue.isEmpty else { return }
        queue = []
        saying = nil
        effects.append(.silence)
    }

    private mutating func leaveIfSilent() {
        guard let farewell, queue.isEmpty || now >= farewell.by else { return }
        end(farewell.text)
    }

    // MARK: The user

    /// At once, before knowing whether it is a voice: a pause can be taken back, words said over somebody cannot.
    private mutating func talksOver() {
        lastVoice = now
        guard saying != nil, heldSince == nil else { return }
        heldSince = now
        effects.append(.hold(true))
    }

    private mutating func goOn() {
        guard heldSince != nil else { return }
        heldSince = nil
        scene.heard = ""
        effects.append(.hold(false))
    }

    private mutating func hears(_ text: String) {
        guard ear != .closed, !text.isEmpty else { return }
        scene.heard = text
        lastVoice = now
        if open != nil {
            // A clear no counts already now; a yes waits for the end of the sentence.
            if VoiceConsent.isPlainNo(text) { plainNoSince = plainNoSince ?? now } else { plainNoSince = nil }
        } else if heldSince != nil || saying != nil || !queue.isEmpty && VoiceConsent.words(of: text).count > 1 {
            stopClaude() // also between two of its sentences
        }
    }

    private mutating func understood(_ text: String) {
        plainNoSince = nil
        guard ear != .closed else { return }
        let text = HeardText.corrected(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return goOn() }
        scene.heard = text
        let isTheSameNo = answeredEarly.map { now - $0 < 5 } ?? false
        answeredEarly = nil
        if isTheSameNo, VoiceConsent.parse(text) == false, !VoiceConsent.saysMore(text) { return }
        if open != nil { consent(text) } else { ask(text) }
    }

    private mutating func typed(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        scene.heard = text
        guard let request = open, let allow = VoiceConsent.parse(text) else { return ask(text) }
        guard !allow || !request.approval.needsButton else { return speak("Per questo mi serve il tasto: tocca Consenti.", .phone) }
        scene.lines.append(.init(id: newID(), isUser: true, text: text))
        answer(allow, by: "text") // who writes has the card in front
    }

    /// The face was touched, or "Interrompi".
    private mutating func interrupt() {
        guard open == nil else { return silence() } // the question stays on screen
        stopClaude()
    }

    /// Claude stops talking and the PC stops working on this answer.
    private mutating func stopClaude() {
        silence()
        if isRunning, deaf == .no {
            deaf = .untilTurnEnd
            effects.append(.send(.interrupt))
            effects.append(.log("interrupted", [:]))
        }
        isRunning = false
        activity = nil
    }

    private mutating func ask(_ text: String, chat: String? = nil, shown: Bool = true) {
        silence()
        let id = newID()
        if isRunning || deaf != .no { deaf = .untilHeard(id) }
        if shown {
            scene.lines.append(.init(id: id, isUser: true, text: text))
            effects.append(.tick)
        }
        scene.caption = ""
        scene.card = nil
        activity = nil
        saidSomething = false
        isRunning = true
        askedAt = now
        lastSound = now
        phrases.reset()
        outbox.append(Say(id: id, text: text, chat: chat, sentAt: now))
        if link == .online { effects.append(.say(id: id, text: text, chat: chat)) }
    }

    private mutating func send(_ i: Int) {
        outbox[i].sentAt = now
        outbox[i].tries += 1
        effects.append(.say(id: outbox[i].id, text: outbox[i].text, chat: outbox[i].chat))
    }

    private mutating func read(_ chat: String) {
        ask("Leggi questa chat e dimmi in breve a che punto è e se mi serve rispondere.", chat: chat, shown: false)
        scene.heard = ""
        activity = ("chats", "Leggo la chat")
    }

    private mutating func mute(_ on: Bool) {
        isMuted = on
        scene.isMuted = on
        plainNoSince = nil
        if on { goOn() }
    }

    private mutating func sound(_ on: Bool) {
        guard on != hasSound else { return }
        hasSound = on
        soundSince = now
        heldSince = nil
        saying = nil // it begins again from the start of the sentence
        effects.append(.log(on ? "sound is back" : "sound is gone", [:]))
    }

    // MARK: Permission

    private mutating func asks(_ question: FromPC.Question) {
        guard deaf == .no, !requests.contains(where: { $0.approval.id == question.id }) else { return }
        dropFillers()
        activity = nil
        saidSomething = true
        // The clocks of the PC and of the phone may differ: a time that makes no sense becomes the two minutes the PC gives.
        let remaining = question.expiresAt.timeIntervalSinceNow
        let left = (20...130).contains(remaining) ? remaining : 120
        let approval = CallScene.Approval(id: question.id, question: question.question, details: question.details, needsButton: question.isHighRisk,
                                          askedAt: Now.date, expiresAt: Now.date.addingTimeInterval(left))
        requests.append(Request(approval: approval, sentence: question.sentence))
        scene.lines.append(.init(id: question.sentence, isUser: false, text: question.question))
        enqueue(Spoken(id: question.sentence, text: question.question, kind: .claude))
        if question.isHighRisk { speak("Per sicurezza, conferma con il tasto.", .phone) }
        effects.append(.warn)
        effects.append(.notify(approval))
        showRequest()
    }

    private mutating func consent(_ text: String) {
        guard let i = requests.firstIndex(where: { $0.isOpen && $0.approval.answer == nil }) else { return }
        let request = requests[i]
        switch VoiceConsent.parse(text) {
        case false?:
            answer(false, by: "voice")
            if VoiceConsent.saysMore(text) { ask(text) } else { scene.lines.append(.init(id: newID(), isUser: true, text: text)) }
        case true? where !request.wasHeard:
            // Said before knowing to what: the question goes on, or is asked again.
            effects.append(.log("yes too early", [:]))
            if queue.contains(where: { $0.id == request.sentence }) { goOn() } else { askAgain(i) }
        case true? where request.approval.needsButton:
            silence()
            speak("Per questo mi serve il tasto: tocca Consenti.", .phone)
        case true?:
            scene.lines.append(.init(id: newID(), isUser: true, text: text))
            answer(true, by: "voice")
        case nil:
            if heldSince != nil, !request.wasHeard { return goOn() }
            requests[i].repeats += 1
            if requests[i].repeats == 1 {
                askAgain(i)
            } else if VoiceConsent.words(of: text).count >= 3 {
                // The user wants to talk about it: the PC withdraws the question, nothing is done, and Claude answers.
                effects.append(.log("question left for a sentence", [:]))
                ask(text)
            } else {
                goOn()
            }
        }
    }

    private mutating func askAgain(_ i: Int) {
        silence()
        let old = requests[i], id = "again-\(newID())"
        requests[i] = Request(approval: old.approval, sentence: id, repeats: old.repeats)
        enqueue(Spoken(id: id, text: old.approval.question, kind: .phone, again: old.sentence))
    }

    private mutating func answer(_ allow: Bool, by way: String) {
        guard let i = requests.firstIndex(where: { $0.isOpen && $0.approval.answer == nil }) else { return }
        requests[i].approval.answer = allow
        plainNoSince = nil
        silence()
        lastSound = now
        askedAt = now
        saidSomething = false
        phrases.reset()
        let id = requests[i].approval.id
        if link == .online { effects.append(.send(.permission(id: id, allow: allow))) }
        effects.append(.withdraw(id))
        effects.append(.log("answered", ["allow": "\(allow)", "by": way]))
        askNext()
        showRequest()
    }

    /// Another question was waiting, and was silenced with this one.
    private mutating func askNext() {
        guard let i = requests.firstIndex(where: { $0.isOpen && $0.approval.answer == nil }), !requests[i].wasHeard else { return }
        if !queue.contains(where: { $0.id == requests[i].sentence }) { askAgain(i) }
    }

    private mutating func resolved(_ id: String, _ outcome: CallScene.Approval.Outcome) {
        guard let i = requests.firstIndex(where: { $0.approval.id == id && $0.isOpen }) else { return }
        close(i, outcome)
    }

    private mutating func close(_ i: Int, _ outcome: CallScene.Approval.Outcome) {
        requests[i].approval.outcome = outcome
        requests[i].leavesAt = now + (outcome == .expired ? 6 : outcome == .cancelled ? 0 : 2.5)
        plainNoSince = nil
        effects.append(.withdraw(requests[i].approval.id))
        effects.append(.log("question closed", ["outcome": "\(outcome)"]))
        if outcome == .expired || outcome == .cancelled, queue.contains(where: { $0.id == requests[i].sentence }) {
            silence()
            askNext()
        }
        showRequest()
    }

    /// The first open question, otherwise the last one closed for as long as its outcome is worth reading.
    private mutating func showRequest() {
        let shown = open ?? requests.first { $0.isOpen } ?? requests.last { ($0.leavesAt ?? 0) > now }
        scene.approval = shown?.approval
    }

    // MARK: Time

    private mutating func tick() {
        watchLink()
        if let heldSince, now - max(heldSince, lastVoice) > 1.6 {
            effects.append(.falseAlarm)
            effects.append(.log("held for nothing", [:]))
            goOn()
        }
        if let since = plainNoSince, now - since >= 0.3 {
            scene.lines.append(.init(id: newID(), isUser: true, text: scene.heard))
            answer(false, by: "voice")
            answeredEarly = now
        }
        for i in requests.indices where requests[i].isOpen && Now.date > requests[i].approval.expiresAt.addingTimeInterval(2) {
            close(i, .expired) // the contract: no answer in time means no
        }
        if requests.contains(where: { !$0.isOpen }) {
            let time = now
            requests.removeAll { !$0.isOpen && time >= ($0.leavesAt ?? 0) }
            showRequest()
        }
        if kind == .briefing, link == .online, isRunning, !saidSomething, !readsTheDay, now - askedAt > 25 {
            stopClaude()
            readTheDay()
        }
        fillSilence()
        if farewell != nil { leaveIfSilent() }
    }

    private mutating func fillSilence() {
        guard isRunning, link == .online, hasSound, queue.isEmpty, open == nil, heldSince == nil, now - lastVoice > 1 else { return }
        guard let phrase = phrases.next(waiting: now - lastSound, kind: activity?.kind, at: now) else { return }
        speak(phrase, .filler)
    }

    private mutating func end(_ text: String?) {
        isEnded = true
        effects.append(.log("ended", ["seconds": String(Int(scene.startedAt.map { Now.date.timeIntervalSince($0) } ?? 0))]))
        effects.append(.end(text))
    }

    private static func seconds(_ time: TimeInterval) -> String { String(format: "%.2f", time) }
}
