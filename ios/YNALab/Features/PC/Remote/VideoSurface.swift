import AVFoundation
import UIKit

/// Shows the pictures of a monitor: the video, decoded by the phone's own chip, or single JPEGs.
final class VideoSurface: UIView {
    private let display = AVSampleBufferDisplayLayer()
    private let still = CALayer()
    private var format: CMVideoFormatDescription?
    private var parameters: [Data] = []
    private var epoch: UInt16?
    private var needsKey = true
    private var hasFailed = false
    /// The last JPEG shown: they are decoded at the same time and can finish in another order.
    private var lastStill: UInt32 = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isUserInteractionEnabled = false
        display.videoGravity = .resize // its frame already has the right proportions
        still.contentsGravity = .resize
        still.isHidden = true
        layer.addSublayer(display)
        layer.addSublayer(still)
        NotificationCenter.default.addObserver(self, selector: #selector(decodingFailed),
                                               name: AVSampleBufferVideoRenderer.didFailToDecodeNotification, object: display.sampleBufferRenderer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Where the whole monitor lies, also outside this view when it is enlarged.
    func place(_ frame: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.frame = frame
        still.frame = frame
        CATransaction.commit()
    }

    /// The next picture will be a complete one. The last one stays on the screen meanwhile.
    func restart() {
        needsKey = true
        hasFailed = false
        epoch = nil
        lastStill = 0
        display.sampleBufferRenderer.flush()
    }

    func show(_ packet: VideoPacket, _ done: @escaping @MainActor (RemoteScreen.Outcome) -> Void) {
        switch packet.kind {
        case .h264: done(decode(packet))
        case .jpeg:
            Task {
                guard let image = await ScreenPictures.decode(packet.picture)?.cgImage else { return done(.failed) }
                if packet.number >= lastStill {
                    lastStill = packet.number
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    still.contents = image
                    still.isHidden = false
                    CATransaction.commit()
                }
                done(.shown)
            }
        }
    }

    private func decode(_ packet: VideoPacket) -> RemoteScreen.Outcome {
        if packet.epoch != epoch {
            epoch = packet.epoch
            needsKey = true
        }
        let renderer = display.sampleBufferRenderer
        if hasFailed || renderer.status == .failed {
            hasFailed = false
            needsKey = true
            renderer.flush()
            return .failed
        }
        if renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            needsKey = true
        }
        guard packet.isKey || !needsKey else { return .skipped }

        let picture = AnnexB.parse(packet.picture)
        if let sps = picture.sps, let pps = picture.pps, format == nil || parameters != [sps, pps] {
            format = VideoSample.format(sps: sps, pps: pps)
            parameters = [sps, pps]
        }
        guard let format, let sample = VideoSample.make(picture.units, format: format, isKey: packet.isKey) else {
            needsKey = true
            return .failed
        }
        needsKey = false
        renderer.enqueue(sample)
        if !still.isHidden { still.isHidden = true }
        return .shown
    }

    @objc private nonisolated func decodingFailed() {
        Task { @MainActor [weak self] in self?.hasFailed = true }
    }
}
