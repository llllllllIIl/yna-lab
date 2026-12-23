@preconcurrency import AVFAudio

/// Changes the format of sound that arrives in pieces. Not thread safe: use one from one queue.
final class PCMConverter {
    let output: AVAudioFormat
    private var converter: AVAudioConverter?

    init(output: AVAudioFormat) { self.output = output }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }
        if buffer.format == output { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: output)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        // "No data now", never "end of stream": the next piece continues this one without a click.
        var given = false
        var problem: NSError?
        let status = converter.convert(to: out, error: &problem) { _, state in
            if given {
                state.pointee = .noDataNow
                return nil
            }
            given = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, problem == nil, out.frameLength > 0 else { return nil }
        return out
    }
}

extension AVAudioPCMBuffer {
    /// Samples as the PC sends them: 16 bits, little endian, one channel.
    static func voice(pcm16 data: Data, rate: Double) -> AVAudioPCMBuffer? {
        let count = data.count / 2
        guard count > 0, rate >= 8000, rate <= 96_000,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                samples[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32_768
            }
        }
        return buffer
    }

    /// The whole content of a sound file.
    static func sound(file: URL) throws -> AVAudioPCMBuffer? {
        let source = try AVAudioFile(forReading: file)
        guard source.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length)) else { return nil }
        try source.read(into: buffer)
        return buffer
    }

    var seconds: Double { format.sampleRate > 0 ? Double(frameLength) / format.sampleRate : 0 }

    /// A copy of the first channel: the microphone's buffers are reused by the system as soon as the callback returns.
    func firstChannel() -> AVAudioPCMBuffer? {
        guard frameLength > 0, let source = floatChannelData,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frameLength),
              let target = copy.floatChannelData else { return nil }
        copy.frameLength = frameLength
        let count = Int(frameLength), step = stride
        if step == 1 {
            target[0].update(from: source[0], count: count)
        } else {
            for i in 0..<count { target[0][i] = source[0][i * step] }
        }
        return copy
    }
}
