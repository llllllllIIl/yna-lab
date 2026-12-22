import SwiftUI

/// Claude's face in its ring of light. The ring says how the call is going, the mouth follows the voice.
struct FaceRing: View {
    enum Mood {
        case connecting, listening, thinking, speaking
        /// Claude asked something and waits.
        case waiting
        case muted, problem
    }

    /// Of the face; the ring needs 1.52 times this around the centre.
    var radius: CGFloat
    var mood: Mood
    /// The voice now, 0…1, asked at every frame: Claude's while speaking, the user's while listening.
    var level: () -> Double = { 0 }

    var body: some View {
        Tube(shape: Circle(), width: 3.4, light: mood == .muted ? 0 : 1)
            .frame(width: radius * 2, height: radius * 2)
            .padding(radius * 0.52)
    }
}
