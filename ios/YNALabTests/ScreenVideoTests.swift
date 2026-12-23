import CoreMedia
import VideoToolbox
import XCTest
@testable import YNALab

/// The path of the video with the clip of the pretend PC, up to the decoder.
final class ScreenVideoTests: XCTestCase {
    /// The pictures of the clip; each one begins with the same mark.
    private func clip() throws -> [Data] {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: folder.appending(path: "Demo/media/content/schermo-0.h264"))
        var starts: [Int] = [], from = data.startIndex
        while let mark = data.range(of: Data([0, 0, 0, 1, 9]), in: from..<data.endIndex) {
            starts.append(mark.lowerBound)
            from = mark.upperBound
        }
        return zip(starts, starts.dropFirst() + [data.endIndex]).map { data[$0..<$1] }
    }

    func testUnitsAndMarks() {
        let picture = AnnexB.parse(Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 0, 0, 3, 9]))
        XCTAssertEqual(picture.sps, Data([0x67, 1, 2]))
        XCTAssertEqual(picture.pps, Data([0x68, 3]))
        XCTAssertEqual(picture.units, Data([0, 0, 0, 5, 0x65, 0, 0, 3, 9]))
        XCTAssertEqual(AnnexB.parse(Data()), AnnexB.Picture())
    }

    func testPacketHeader() throws {
        let packet = try XCTUnwrap(VideoPacket(Data([1, 1, 3, 1, 5, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7, 8])))
        XCTAssertEqual(packet.kind, .h264)
        XCTAssertTrue(packet.isKey)
        XCTAssertEqual(packet.epoch, 259)
        XCTAssertEqual(packet.number, 65541)
        XCTAssertEqual(Array(packet.picture), [7, 8])
        XCTAssertNil(VideoPacket(Data(count: 16)))
        XCTAssertNil(VideoPacket(Data([9] + [UInt8](repeating: 0, count: 20))))
    }

    func testTheClipBecomesSamples() throws {
        let pictures = try clip()
        XCTAssertGreaterThan(pictures.count, 5)
        let first = AnnexB.parse(pictures[0])
        let format = try XCTUnwrap(VideoSample.format(sps: XCTUnwrap(first.sps), pps: XCTUnwrap(first.pps)))
        let size = CMVideoFormatDescriptionGetDimensions(format)
        XCTAssertEqual(Double(size.width) / Double(size.height), 16 / 9, accuracy: 0.02)
        for (i, picture) in pictures.enumerated() {
            let units = AnnexB.parse(picture).units
            let sample = try XCTUnwrap(VideoSample.make(units, format: format, isKey: i == 0))
            XCTAssertEqual(CMSampleBufferGetTotalSampleSize(sample), units.count)
            XCTAssertTrue(CMSampleBufferDataIsReady(sample))
        }
    }

    func testTheClipIsDecoded() throws {
        let pictures = try clip()
        let first = AnnexB.parse(pictures[0])
        let format = try XCTUnwrap(VideoSample.format(sps: XCTUnwrap(first.sps), pps: XCTUnwrap(first.pps)))
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: nil,
                                                  outputCallback: nil, decompressionSessionOut: &session)
        guard status == noErr, let session else { throw XCTSkip("no H.264 decoder here (\(status))") }
        defer { VTDecompressionSessionInvalidate(session) }
        var decoded = 0
        for (i, picture) in pictures.enumerated() {
            let sample = try XCTUnwrap(VideoSample.make(AnnexB.parse(picture).units, format: format, isKey: i == 0))
            VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                if status == noErr, image != nil { decoded += 1 }
            }
            VTDecompressionSessionWaitForAsynchronousFrames(session)
        }
        XCTAssertEqual(decoded, pictures.count)
    }
}
