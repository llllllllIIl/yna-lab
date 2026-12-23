import CoreMedia
import Foundation

/// One picture of the PC in the form that AVSampleBufferDisplayLayer decodes and shows at once.
enum VideoSample {
    static func format(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        try? CMVideoFormatDescription(h264ParameterSets: [sps, pps], nalUnitHeaderLength: 4)
    }

    static func make(_ units: Data, format: CMVideoFormatDescription, isKey: Bool) -> CMSampleBuffer? {
        let length = units.count
        guard length > 0 else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = units.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var size = length
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
                                        sampleBufferOut: &sample) == noErr, let sample else { return nil }
        mark(sample, isKey: isKey)
        return sample
    }

    /// Shown as soon as it is decoded: there is no clock to follow.
    private static func mark(_ sample: CMSampleBuffer, isKey: Bool) {
        guard let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 else { return }
        let marks = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
        func set(_ key: CFString, _ isTrue: Bool) {
            let value: CFBoolean = isTrue ? kCFBooleanTrue : kCFBooleanFalse
            CFDictionarySetValue(marks, Unmanaged.passUnretained(key).toOpaque(), Unmanaged.passUnretained(value).toOpaque())
        }
        set(kCMSampleAttachmentKey_DisplayImmediately, true)
        set(kCMSampleAttachmentKey_NotSync, !isKey)
        set(kCMSampleAttachmentKey_DependsOnOthers, !isKey)
    }
}
