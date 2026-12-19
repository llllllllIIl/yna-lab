import CoreImage
import ReplayKit
import UIKit

/// Screen-recording extension: once a second, a small JPEG of the iPhone screen goes to the YNA Lab app
/// (which forwards it to the PC, so Claude can see it during a phone call).
final class SampleHandler: RPBroadcastSampleHandler {
    private let context = CIContext()
    private var lastSent = Date.distantPast
    private let endpoint = URL(string: "http://127.0.0.1:48765/frame")!

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, Date().timeIntervalSince(lastSent) >= 1,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastSent = Date()

        let image = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 800 / image.extent.width)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(scaled, from: scaled.extent),
              let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.5) else { return }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpeg
        request.timeoutInterval = 2
        URLSession.shared.dataTask(with: request).resume()
    }
}
