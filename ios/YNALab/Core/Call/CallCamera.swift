@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import UIKit

/// The iPhone's camera as Claude's eye. The session can also be shown on screen.
final class CallCamera: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "call.camera", qos: .userInitiated)
    private let handler: @MainActor @Sendable (Data?) -> Void
    private let shrinker = PictureShrinker()
    private var isReady = false
    private var lastPicture = Date.distantPast

    init(_ handler: @escaping @MainActor @Sendable (Data?) -> Void) {
        self.handler = handler
        super.init()
    }

    func run(_ on: Bool) {
        Task {
            // The first time iOS asks the user.
            guard !on || AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                if await AVCaptureDevice.requestAccess(for: .video) { run(true) }
                return
            }
            queue.async { [self] in
                if on, !isReady { prepare() }
                guard isReady, on != session.isRunning else { return }
                if on { session.startRunning() } else { session.stopRunning() }
            }
        }
    }

    private func prepare() {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // The sound belongs to the call.
        session.automaticallyConfiguresApplicationAudioSession = false
        session.sessionPreset = .hd1280x720
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        isReady = true
    }
}

extension CallCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lastPicture) >= 1, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastPicture = Date()
        let picture = shrinker.jpeg(pixels, width: 800)
        let handler = handler
        DispatchQueue.main.async { MainActor.assumeIsolated { handler(picture) } }
    }
}

/// Small JPEGs, one at a time, with one context: Core Image is expensive to start.
final class PictureShrinker {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colours = CGColorSpace(name: CGColorSpace.sRGB)!

    func jpeg(_ pixels: CVPixelBuffer, width: CGFloat) -> Data? {
        let image = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, width / image.extent.width)
        return context.jpegRepresentation(of: image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)), colorSpace: colours,
                                          options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.55])
    }
}
