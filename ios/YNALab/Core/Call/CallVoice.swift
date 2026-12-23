@preconcurrency import AVFAudio
import Foundation

/// Says Claude's sentences one after the other: with the PC's sound when it is there in time, otherwise with the iPhone's voice.
@MainActor
final class CallVoice {
    var onBegin: (String) -> Void = { _ in }
    /// How much of the sentence was said, 0…1.
    var onProgress: (Double) -> Void = { _ in }
    var onEnd: (String) -> Void = { _ in }

    @MainActor
    private final class Item {
        let spoken: CallMachine.Spoken
        /// Its sound may still come from the PC.
        var awaitsPC: Bool
        var isBeingMade = false
        var pieces: [AVAudioPCMBuffer] = []
        var isComplete = false
        var given = 0
        var heard = 0
        /// When its turn came, and where the voice was when it began.
        var turn: Date?
        var start: Double?

        init(_ spoken: CallMachine.Spoken, awaitsPC: Bool) {
            self.spoken = spoken
            self.awaitsPC = awaitsPC
        }

        var seconds: Double { isComplete && !pieces.isEmpty ? pieces.reduce(0) { $0 + $1.seconds } : Double(spoken.text.count) / 15 }
    }

    private let output: any VoiceOutput
    private let maker: any SpeechMaker
    private var isOn = false
    private var isHeld = false
    private var items: [Item] = []
    /// Changes at every silence: what was being heard before does not count any more.
    private var round = 0

    /// The PC speaks. Two late sentences in a row are enough to give up for the rest of the call: a voice that changes at
    /// every sentence is worse than a plain one.
    private var usesPC: Bool
    private var late = 0
    private var hasHeardPC = false
    /// The last sounds of the PC, for a question that must be repeated.
    private var kept: [(id: String, sound: AVAudioPCMBuffer)] = []

    init(output: any VoiceOutput, maker: any SpeechMaker, usesPC: Bool, speed: Double) {
        self.output = output
        self.maker = maker
        self.usesPC = usesPC
        output.setSpeed(speed)
    }

    var isSilent: Bool { items.isEmpty }

    /// How long to wait for the PC's sound once it is needed. The first one wakes the voice up.
    private var patience: TimeInterval { hasHeardPC ? 1.2 : 2.2 }

    // MARK: Sentences

    func speak(_ spoken: CallMachine.Spoken) {
        let item = Item(spoken, awaitsPC: usesPC && spoken.kind == .claude)
        if let again = spoken.again, let old = kept.last(where: { $0.id == again }) {
            item.pieces = [old.sound]
            item.isComplete = true
        } else if usesPC, spoken.kind == .filler {
            // One more voice only to fill a silence would be odd: a soft sound says the same.
            item.pieces = [Cue.wait].compactMap(\.self)
            item.isComplete = true
        }
        items.append(item)
        advance()
    }

    func receive(sound data: Data, rate: Double, for id: String) {
        guard usesPC, let item = items.first(where: { $0.spoken.id == id }), item.awaitsPC else { return }
        guard let raw = AVAudioPCMBuffer.voice(pcm16: data, rate: rate), let sound = PCMConverter(output: VoiceFormat.output).convert(raw) else { return noSound(for: id) }
        item.awaitsPC = false
        item.pieces = [sound]
        item.isComplete = true
        (late, hasHeardPC) = (0, true)
        kept = Array(kept.suffix(3)) + [(id: id, sound: sound)]
        advance()
    }

    /// The PC says that it cannot speak this one.
    func noSound(for id: String) {
        guard let item = items.first(where: { $0.spoken.id == id }), item.awaitsPC else { return }
        doWithoutPC(item)
        advance()
    }

    func drop(_ ids: [String]) { items.removeAll { ids.contains($0.spoken.id) && $0.start == nil } }

    /// Everything, at once.
    func silence() {
        round += 1
        items = []
        isHeld = false
        maker.cancel()
        output.flush()
    }

    func hold(_ on: Bool) {
        guard on != isHeld else { return }
        isHeld = on
        output.hold(on)
        if !on { advance() }
    }

    /// A very soft sound: "I heard you". Only when nobody is talking.
    func tick() {
        guard isOn, items.isEmpty, let sound = Cue.heard else { return }
        output.enqueue(sound, movesMouth: false, played: nil)
    }

    // MARK: The sound comes and goes

    func soundIsBack(speed: Double) {
        isOn = true
        output.setSpeed(speed)
        // After a reset of the system the old voice is mute, and the sentence it was making is lost.
        maker.renew()
        for item in items where item.isBeingMade && !item.isComplete { (item.isBeingMade, item.pieces) = (false, []) }
        begin(again: items.first)
        advance()
    }

    func soundIsGone() {
        isOn = false
        isHeld = false
        round += 1
        begin(again: items.first)
    }

    private func begin(again item: Item?) {
        guard let item else { return }
        (item.given, item.heard, item.start) = (0, 0, nil)
    }

    // MARK: Work

    /// Often: limits and progress.
    func update() {
        guard isOn, !isHeld, let item = items.first else { return }
        if item.awaitsPC, let turn = item.turn, Date().timeIntervalSince(turn) > patience { advance() }
        if let start = item.start, item.seconds > 0 { onProgress(min(1, max(0, (output.position - start) / item.seconds))) }
    }

    private func advance() {
        guard isOn, !isHeld else { return }
        // The next sentence is made while this one is heard.
        for item in items.prefix(2) where !item.awaitsPC { make(item) }
        guard let item = items.first else { return }
        if item.awaitsPC {
            let turn = item.turn ?? Date()
            item.turn = turn
            guard Date().timeIntervalSince(turn) > patience else { return }
            doWithoutPC(item)
            make(item)
        }
        give(item)
    }

    private func doWithoutPC(_ item: Item) {
        item.awaitsPC = false
        late += 1
        PhoneLog.info(.call, "PC voice late", ["times": String(late)])
        guard late >= 2 else { return }
        usesPC = false
        items.forEach { $0.awaitsPC = false }
    }

    private func make(_ item: Item) {
        guard !item.isBeingMade, !item.isComplete else { return }
        item.isBeingMade = true
        maker.make(SpeechText.aloud(item.spoken.text)) { [weak self] piece in
            guard let self else { return }
            if let piece { item.pieces.append(piece) } else { item.isComplete = true }
            if items.first === item { give(item) }
        }
    }

    private func give(_ item: Item) {
        guard isOn, !isHeld else { return }
        if item.start == nil, !item.pieces.isEmpty || item.isComplete {
            item.start = output.position
            onBegin(item.spoken.id)
            guard items.first === item else { return }
        }
        let mine = round
        while item.given < item.pieces.count {
            let piece = item.pieces[item.given]
            item.given += 1
            output.enqueue(piece, movesMouth: item.spoken.kind != .filler || !usesPC) { [weak self] in
                Task { @MainActor in
                    guard let self, mine == self.round else { return }
                    item.heard += 1
                    self.finishIfHeard(item)
                }
            }
        }
        finishIfHeard(item)
    }

    private func finishIfHeard(_ item: Item) {
        guard items.first === item, item.isComplete, item.heard == item.pieces.count, item.start != nil else { return }
        items.removeFirst()
        onEnd(item.spoken.id)
        advance()
    }
}

/// Small sounds made here, soft enough to stay under a voice.
@MainActor
enum Cue {
    /// "I heard you."
    static let heard = tone([(660, 0.05)], loudness: 0.05)
    /// "I am working on it."
    static let wait = tone([(392, 0.11), (0, 0.05), (494, 0.15)], loudness: 0.06)

    private static func tone(_ notes: [(frequency: Double, seconds: Double)], loudness: Double) -> AVAudioPCMBuffer? {
        let rate = VoiceFormat.output.sampleRate
        let total = notes.reduce(0) { $0 + Int($1.seconds * rate) }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: VoiceFormat.output, frameCapacity: AVAudioFrameCount(total)), let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(total)
        var i = 0
        for note in notes {
            let count = Int(note.seconds * rate)
            for n in 0..<count {
                // It rises and falls like a bell, without clicks at the ends.
                let shape = pow(sin(Double.pi * Double(n) / Double(count)), 2)
                let angle = 2 * Double.pi * note.frequency * Double(n) / rate
                samples[i] = Float(loudness * shape * sin(angle)) // no frequency, no sound
                i += 1
            }
        }
        return buffer
    }
}
