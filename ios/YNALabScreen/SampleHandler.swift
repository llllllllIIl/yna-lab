import CoreImage
import ImageIO
import ReplayKit

/// The recording extension: about once a second a small picture of the iPhone's screen goes to the YNA Lab app, that shows it
/// to Claude during a call. When the call is over the recording stops by itself.
final class SampleHandler: RPBroadcastSampleHandler {
    private let sender = FrameSender()
    /// An extension has very little memory: one context and one picture at a time.
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colours = CGColorSpace(name: CGColorSpace.sRGB)!
    private var lastLook = Date.distantPast
    private var lastPrint: [UInt8] = []

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        sender.onOver = { [weak self] in
            self?.finishBroadcastWithError(NSError(domain: "YNALabScreen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Claude non guarda più lo schermo: ho fermato la registrazione."]))
        }
        sender.start()
    }

    override func broadcastFinished() { sender.stop() }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, sender.isReady, Date().timeIntervalSince(lastLook) >= 1, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastLook = Date()
        autoreleasepool {
            let image = upright(CIImage(cvPixelBuffer: pixels), sampleBuffer)
            let print = fingerprint(image)
            guard sender.wantsAll || differs(print, lastPrint), let jpeg = jpeg(image) else { return }
            lastPrint = print
            sender.send(jpeg)
        }
    }

    private func upright(_ image: CIImage, _ sampleBuffer: CMSampleBuffer) -> CIImage {
        guard let value = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
              let orientation = CGImagePropertyOrientation(rawValue: value.uint32Value) else { return image }
        return image.oriented(orientation)
    }

    private func jpeg(_ image: CIImage) -> Data? {
        let scale = min(1, 800 / min(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.jpegRepresentation(of: small, colorSpace: colours, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.5])
    }

    /// 24 x 48 greys: enough to know whether something moved.
    private func fingerprint(_ image: CIImage) -> [UInt8] {
        let size = (width: 24, height: 48)
        let tiny = image.transformed(by: CGAffineTransform(scaleX: CGFloat(size.width) / image.extent.width, y: CGFloat(size.height) / image.extent.height))
        var bytes = [UInt8](repeating: 0, count: size.width * size.height)
        context.render(tiny, toBitmap: &bytes, rowBytes: size.width, bounds: CGRect(origin: tiny.extent.origin, size: CGSize(width: size.width, height: size.height)), format: .L8, colorSpace: CGColorSpace(name: CGColorSpace.linearGray))
        return bytes
    }

    private func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return true }
        // The clock and the blinking cursor are too small to count.
        return zip(a, b).filter { abs(Int($0) - Int($1)) > 6 }.count >= 3
    }
}
