import Foundation

/// Tells the user's voice from the noise of the room and from what remains of Claude's own voice in the microphone.
/// It hears one loudness every 10 ms.
struct VoiceGate {
    /// The user has been talking for long enough to be sure: a cough or a door does not last so long.
    private(set) var isTalking = false
    /// Something louder than the background at this instant.
    private(set) var isLoud = false

    private var room: Float = -55
    private var echo: Float = -60
    private var echoSlices = 0
    private var run = 0
    private var wasOverClaude = false
    /// Slices of voice needed to stop Claude. It grows when it was stopped for nothing.
    private(set) var needed = 16

    private static let quietest: Float = -45

    mutating func hear(_ decibels: Float, overClaude: Bool) {
        if overClaude != wasOverClaude {
            wasOverClaude = overClaude
            run = 0
            isTalking = false
            if overClaude { (echo, echoSlices) = (-60, 0) }
        }
        let floor: Float
        if overClaude {
            // The first 300 ms teach how loud Claude comes back; later it follows slowly, up slower than down.
            echoSlices += 1
            if echoSlices <= 30 {
                echo = max(echo, decibels)
                isLoud = false
                return
            }
            floor = max(echo + 10, room + 12)
            echo += min(0.12, max(-0.35, decibels - echo))
        } else {
            floor = room + 12
            room += decibels < room ? max(-1, decibels - room) : min(0.02, decibels - room)
            room = max(-75, min(-30, room))
        }
        isLoud = decibels >= max(floor, Self.quietest)
        run = isLoud ? min(run + 1, 60) : max(0, run - 2)
        if run >= (overClaude ? needed : 10) { isTalking = true } else if run == 0 { isTalking = false }
    }

    /// Claude stopped and nobody had said anything.
    mutating func wasWrong() { needed = min(60, needed + 14) }
}
