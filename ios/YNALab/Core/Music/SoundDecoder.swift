import AVFAudio

/// From the packets of the PC to samples in the buffer. One for every connection, used by one task.
final class SoundDecoder {
    private let format: SoundFormat
    private let buffer: SoundBuffer
    private let aac: AACDecoder?
    private var next: UInt32?
    /// The PC is not playing anything.
    private(set) var isQuiet = true

    /// nil when this phone cannot play that format.
    init?(_ format: SoundFormat, into buffer: SoundBuffer) {
        guard format.channels == 2, (8000...192_000).contains(format.sampleRate), format.framesPerPacket > 0 else { return nil }
        self.format = format
        self.buffer = buffer
        aac = format.codec == .aac ? AACDecoder(sampleRate: format.sampleRate) : nil
        if format.codec == .aac, aac == nil { return nil }
    }

    func take(_ packet: SoundPacket) {
        let missing = next.map { Int(Int32(truncatingIfNeeded: packet.number &- $0)) } ?? 0
        next = packet.number &+ 1
        if packet.isSilence {
            buffer.write(packet.frames, isJoint: !isQuiet) { _ in (0, 0) }
            isQuiet = true
            return
        }
        // A small hole keeps its length, so that what follows is not late or early.
        if !isQuiet, (1...3).contains(missing) {
            buffer.write(missing * format.framesPerPacket, isJoint: true) { _ in (0, 0) }
        }
        let isJoint = isQuiet || packet.hasGap || missing != 0
        isQuiet = false
        if let aac {
            guard let sound = aac.decode(packet.samples), let channels = sound.floatChannelData else { return }
            buffer.write(Int(sound.frameLength), isJoint: isJoint) { (channels[0][$0], channels[1][$0]) }
        } else {
            packet.samples.withUnsafeBytes { bytes in
                func sample(_ i: Int) -> Float {
                    Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: 2 * i, as: Int16.self))) / 32768
                }
                buffer.write(min(packet.frames, bytes.count / 4), isJoint: isJoint) { (sample(2 * $0), sample(2 * $0 + 1)) }
            }
        }
    }
}

/// One AAC frame at a time, without its header.
private final class AACDecoder {
    private let converter: AVAudioConverter
    private let packet: AVAudioCompressedBuffer
    private let sound: AVAudioPCMBuffer

    init?(sampleRate: Double) {
        var kind = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard let from = AVAudioFormat(streamDescription: &kind), let to = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let converter = AVAudioConverter(from: from, to: to), let sound = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 4096) else { return nil }
        self.converter = converter
        self.sound = sound
        packet = AVAudioCompressedBuffer(format: from, packetCapacity: 1, maximumPacketSize: 8192)
    }

    func decode(_ data: Data) -> AVAudioPCMBuffer? {
        guard data.count <= Int(packet.byteCapacity) else { return nil }
        data.withUnsafeBytes { if let from = $0.baseAddress { packet.data.copyMemory(from: from, byteCount: data.count) } }
        packet.byteLength = UInt32(data.count)
        packet.packetCount = 1
        packet.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(data.count))
        let meal = Meal(packet)
        var error: NSError?
        let status = converter.convert(to: sound, error: &error) { _, state in
            let packet = meal.take()
            state.pointee = packet == nil ? .noDataNow : .haveData
            return packet
        }
        return status == .error || sound.frameLength == 0 ? nil : sound
    }

    /// The converter asks until it hears that there is nothing more now.
    private final class Meal: @unchecked Sendable {
        private var packet: AVAudioCompressedBuffer?
        init(_ packet: AVAudioCompressedBuffer) { self.packet = packet }

        func take() -> AVAudioCompressedBuffer? {
            defer { packet = nil }
            return packet
        }
    }
}
