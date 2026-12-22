import AVFoundation
import SwiftUI

/// What the iPhone's camera shows to Claude, in the same place as the monitor of the PC.
struct CameraPicture: View {
    /// nil while the camera is starting.
    let session: AVCaptureSession?
    /// 0…1: the two lines open from the middle.
    var opening: CGFloat = 1

    var body: some View {
        ZStack {
            Theme.deep
            Icon(.camera, size: 30).foregroundStyle(Theme.text3)
            if let session { Preview(session: session) }
        }
        .clipped()
        .overlay(alignment: .top) { Rectangle().fill(Theme.liveEdge.opacity(0.8)).frame(height: 1).scaleEffect(x: opening) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.neon).frame(height: 1.5).scaleEffect(x: opening) }
        .accessibilityElement()
        .accessibilityLabel("La fotocamera, come la vede Claude")
        .accessibilityAddTraits(.isImage)
    }

    private struct Preview: UIViewRepresentable {
        let session: AVCaptureSession

        final class Layer: UIView {
            override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        }

        func makeUIView(context: Context) -> Layer {
            let view = Layer()
            (view.layer as? AVCaptureVideoPreviewLayer)?.videoGravity = .resizeAspectFill
            return view
        }

        func updateUIView(_ view: Layer, context: Context) {
            guard let layer = view.layer as? AVCaptureVideoPreviewLayer, layer.session !== session else { return }
            layer.session = session
        }
    }
}
