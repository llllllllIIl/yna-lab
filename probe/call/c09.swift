import AVFAudio

/// Turns text into PCM ready for CallAudioEngine. Keep one instance for the whole call.
final class VoiceRenderer {
    private let synth = AVSpeechSynthesizer()

    func render(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float = AVSpeechUtteranceDefaultSpeechRate)
        -> AsyncStream<AVAudioPCMBuffer> {
        AsyncStream { continuation in
            let u = AVSpeechUtterance(string: text)
            u.voice = voice
            u.rate = rate
            u.prefersAssistiveTechnologySettings = false
            let converter = PCMConverter(output: CallAudioEngine.voiceFormat)
            synth.write(u) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { continuation.finish(); return }
                if let out = converter.convert(pcm) { continuation.yield(out) }
            }
        }
    }
}
