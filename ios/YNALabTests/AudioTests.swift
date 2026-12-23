import AVFAudio
import XCTest
@testable import YNALab

final class AudioTests: XCTestCase {
    private func packet(_ number: UInt32, flags: UInt8 = 0, frames: Int = 882, samples: Data? = nil) -> Data {
        var data = Data([1, flags])
        data.append(contentsOf: withUnsafeBytes(of: UInt16(frames).littleEndian, Array.init))
        data.append(contentsOf: withUnsafeBytes(of: number.littleEndian, Array.init))
        data.append(contentsOf: withUnsafeBytes(of: Int64(number) * 20, Array.init))
        if flags & 2 == 0 { data.append(samples ?? tone(frames, from: Int(number) * frames)) }
        return data
    }

    /// 440 Hz, a quarter of the full scale.
    private func tone(_ frames: Int, from start: Int = 0, frequency: Double = 440) -> Data {
        var data = Data(capacity: frames * 4)
        for i in start..<(start + frames) {
            let value = Int16(sin(2 * .pi * frequency * Double(i) / 44100) * 8192).littleEndian
            for _ in 0..<2 { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        }
        return data
    }

    private func read(_ buffer: SoundBuffer, _ frames: Int) -> [Float] {
        var left = [Float](repeating: 9, count: frames), right = left
        buffer.read(frames, left: &left, right: &right)
        return left
    }

    private let format = SoundFormat(codec: .pcm16, sampleRate: 44100, channels: 2, framesPerPacket: 882)

    // MARK: Packets

    func testPacket() throws {
        let sound = try XCTUnwrap(SoundPacket(packet(70_000, flags: 1)))
        XCTAssertEqual([sound.frames, Int(sound.number), sound.samples.count], [882, 70_000, 882 * 4])
        XCTAssertTrue(sound.hasGap)
        // Also when the data is a slice of something larger.
        XCTAssertEqual(SoundPacket((Data([7, 7]) + packet(3)).dropFirst(2))?.number, 3)
        let silence = try XCTUnwrap(SoundPacket(packet(4, flags: 2, frames: 8820)))
        XCTAssertTrue(silence.isSilence)
        XCTAssertEqual(silence.frames, 8820)
        XCTAssertNil(SoundPacket(Data([1, 0, 0])))
        XCTAssertNil(SoundPacket(Data([2] + packet(1).dropFirst())))
    }

    // MARK: Buffer

    func testItCollectsBeforePlaying() {
        let buffer = SoundBuffer()
        buffer.setTarget(2000)
        buffer.write(1500, isJoint: false) { _ in (0.5, 0.5) }
        XCTAssertEqual(read(buffer, 400), [Float](repeating: 0, count: 400))
        XCTAssertFalse(buffer.plays)
        buffer.write(1500, isJoint: false) { _ in (0.5, 0.5) }
        let sound = read(buffer, 800)
        XCTAssertTrue(buffer.plays)
        // It begins softly, then it is what was written.
        XCTAssertLessThan(abs(sound[0]), 0.01)
        XCTAssertEqual(sound[700], 0.5, accuracy: 0.001)
    }

    func testItRunsOutWithoutAClick() {
        let buffer = SoundBuffer()
        buffer.setTarget(1000)
        buffer.write(3000, isJoint: false) { _ in (0.5, 0.5) }
        var all: [Float] = []
        for _ in 0..<10 { all += read(buffer, 441) }
        XCTAssertEqual(buffer.timesEmpty, 1)
        XCTAssertFalse(buffer.plays)
        XCTAssertEqual(all.last, 0)
        let steps = zip(all, all.dropFirst()).map { abs($0 - $1) }
        XCTAssertLessThan(steps.max() ?? 1, 0.01)
    }

    func testTooMuchSoundIsSkippedSoftly() {
        let buffer = SoundBuffer()
        buffer.setTarget(4410)
        buffer.write(4410, isJoint: false) { _ in (0.5, 0.5) }
        _ = read(buffer, 441)
        buffer.write(40_000, isJoint: false) { _ in (0.5, 0.5) }
        var all: [Float] = []
        for _ in 0..<4 { all += read(buffer, 441) }
        XCTAssertLessThan(buffer.length, 6000)
        XCTAssertLessThan(zip(all, all.dropFirst()).map { abs($0 - $1) }.max() ?? 1, 0.01)
    }

    /// The clock of the PC is a thousandth faster: after five minutes there is as much sound waiting as at the start.
    func testClocksThatDiffer() {
        let buffer = SoundBuffer()
        buffer.setTarget(5292)
        buffer.write(5292, isJoint: false) { _ in (0.1, 0.1) }
        var left = [Float](repeating: 0, count: 1000), right = left, lengths: [Int] = []
        for _ in 0..<13_230 {
            buffer.read(1000, left: &left, right: &right)
            buffer.write(1001, isJoint: false) { _ in (0.1, 0.1) }
            lengths.append(buffer.length)
        }
        XCTAssertEqual(buffer.timesEmpty, 0)
        XCTAssertLessThan(lengths.max() ?? .max, 5292 + 3000)
        XCTAssertGreaterThan(lengths.min() ?? 0, 3000)
    }

    func testAnotherStreamForgetsTheOldOne() {
        let buffer = SoundBuffer()
        buffer.setTarget(500)
        buffer.write(4000, isJoint: false) { _ in (0.9, 0.9) }
        _ = read(buffer, 441)
        buffer.clear()
        buffer.write(400, isJoint: false) { _ in (0.2, 0.2) }
        XCTAssertEqual(read(buffer, 100), [Float](repeating: 0, count: 100))
        buffer.write(800, isJoint: false) { _ in (0.2, 0.2) }
        XCTAssertLessThan(read(buffer, 441).max() ?? 1, 0.21)
    }

    // MARK: Decoder

    func testSmallHolesKeepTheirLength() throws {
        let buffer = SoundBuffer()
        let decoder = try XCTUnwrap(SoundDecoder(format, into: buffer))
        for number: UInt32 in [0, 1, 2, 5, 6] { decoder.take(try XCTUnwrap(SoundPacket(packet(number)))) }
        XCTAssertEqual(buffer.length, 7 * 882)
        // After a long one it goes on from there.
        decoder.take(try XCTUnwrap(SoundPacket(packet(60, flags: 1))))
        XCTAssertEqual(buffer.length, 8 * 882)
        decoder.take(try XCTUnwrap(SoundPacket(packet(61, flags: 2, frames: 8820))))
        XCTAssertTrue(decoder.isQuiet)
        XCTAssertEqual(buffer.length, 18 * 882)
    }

    func testAAC() throws {
        let packets = try encoded(seconds: 1)
        XCTAssertGreaterThan(packets.count, 40)
        let buffer = SoundBuffer()
        buffer.setTarget(4096)
        let decoder = try XCTUnwrap(SoundDecoder(SoundFormat(codec: .aac, sampleRate: 44100, channels: 2, framesPerPacket: 1024), into: buffer))
        for (i, data) in packets.enumerated() { decoder.take(try XCTUnwrap(SoundPacket(packet(UInt32(i), frames: 1024, samples: data)))) }
        XCTAssertGreaterThan(buffer.length, 30_000)
        _ = read(buffer, 1000)
        XCTAssertGreaterThan(read(buffer, 1000).max() ?? 0, 0.2)
    }

    /// AAC frames as the PC sends them.
    private func encoded(seconds: Double) throws -> [Data] {
        let pcm = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let aac = try XCTUnwrap(AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2]))
        let converter = try XCTUnwrap(AVAudioConverter(from: pcm, to: aac))
        let frames = Int(seconds * 44100), sound = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(frames)))
        sound.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames { for c in 0..<2 { sound.floatChannelData![c][i] = Float(sin(2 * .pi * 440 * Double(i) / 44100) / 4) } }
        var given = false, all: [Data] = []
        while true {
            let out = AVAudioCompressedBuffer(format: aac, packetCapacity: 1, maximumPacketSize: converter.maximumOutputPacketSize)
            let status = converter.convert(to: out, error: nil) { _, state in
                state.pointee = given ? .endOfStream : .haveData
                defer { given = true }
                return given ? nil : sound
            }
            if out.byteLength > 0 { all.append(Data(bytes: out.data, count: Int(out.byteLength))) }
            if status != .haveData { return all }
        }
    }

    // MARK: Feed

    func testTheFeedAsksForMoreOnlyWhenMusicRunsOut() throws {
        let buffer = SoundBuffer(), feed = SoundFeed(buffer: buffer, isHome: true, now: 0)
        guard case .format(let heard) = feed.receive(.text(Data(#"{"type":"format","codec":"pcm16","sampleRate":44100,"channels":2,"framesPerPacket":882}"#.utf8)), now: 1)
        else { return XCTFail("format") }
        XCTAssertEqual(heard, format)
        // Quiet: it runs out between one packet and the other, and it does not matter.
        _ = feed.receive(.binary(packet(0, flags: 2, frames: 8820)), now: 1)
        for _ in 0..<30 { _ = read(buffer, 441) }
        XCTAssertEqual(feed.look(at: 1.5).dryOuts, 0)
        for number: UInt32 in 1...8 { _ = feed.receive(.binary(packet(number)), now: 2) }
        for _ in 0..<30 { _ = read(buffer, 441) }
        let news = feed.look(at: 2.5)
        XCTAssertEqual(news.dryOuts, 1)
        XCTAssertEqual(news.silentFor, 0.5, accuracy: 0.001)
        guard case .refused("Niente audio") = feed.receive(.text(Data(#"{"type":"error","message":"Niente audio"}"#.utf8)), now: 3) else { return XCTFail("error") }
    }

    func testPolicyAndBackoff() {
        var policy = JitterPolicy(isHome: true, now: 0)
        for i in 0..<30 { policy.ranOut(now: Double(i)) }
        XCTAssertEqual(policy.target, 0.6, accuracy: 0.001)
        policy.packet(now: 100)
        XCTAssertEqual(policy.target, 0.6, accuracy: 0.001)
        policy.packet(now: 160)
        XCTAssertEqual(policy.target, 0.58, accuracy: 0.001)
        var backoff = Backoff()
        XCTAssertEqual((0..<7).map { _ in backoff.next(chance: 0.5) }, [0.5, 1, 2, 4, 8, 15, 15])
        backoff.worked()
        XCTAssertEqual(backoff.next(chance: 0.5), 0.5)
    }

    // MARK: Engine

    /// Plays into memory: what comes out with and without the equalizer.
    @MainActor
    func testEqualizerChangesTheSound() async throws {
        let flat = try await loudness(gains: Array(repeating: 0, count: 10))
        var gains = Array(repeating: 0.0, count: 10)
        gains[3] = -12
        gains[4] = -12
        let cut = try await loudness(gains: gains)
        XCTAssertGreaterThan(flat, 0.1)
        XCTAssertLessThan(cut, flat * 0.4)
    }

    @MainActor
    private func loudness(gains: [Double]) async throws -> Double {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let memory = AVAudioEngine()
        try memory.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        let engine = SoundEngine { memory }
        engine.buffer.setTarget(40_000)
        try engine.start(sampleRate: 44100)
        engine.equalize(gains)
        try await Task.sleep(for: .milliseconds(400))
        let decoder = try XCTUnwrap(SoundDecoder(self.format, into: engine.buffer))
        for number: UInt32 in 0..<60 { decoder.take(try XCTUnwrap(SoundPacket(packet(number)))) }
        let out = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: memory.manualRenderingFormat, frameCapacity: 1024))
        var sum = 0.0, count = 0
        for block in 0..<30 {
            XCTAssertEqual(try memory.renderOffline(1024, to: out), .success)
            guard block >= 10 else { continue }
            for i in 0..<Int(out.frameLength) { sum += pow(Double(out.floatChannelData![0][i]), 2) }
            count += Int(out.frameLength)
        }
        engine.stop()
        return (sum / Double(count)).squareRoot()
    }
}
