@preconcurrency import AVFoundation
import SwiftUI

/// The camera looking for the code on the PC, inside four corners of light.
struct CodeCamera: View {
    let onRead: (PairingLink) -> Void
    let onOther: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .video)
    /// Where the code was read, inside the frame.
    @State private var place: CGRect?

    var body: some View {
        GeometryReader { frame in
            let bounds = CGRect(origin: .zero, size: frame.size)
            ZStack {
                Color.black.opacity(0.45)
                picture(bounds)
            }
            .clipShape(.rect(cornerRadius: Theme.Radius.panel))
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.panel).strokeBorder(Theme.liveEdge, lineWidth: 1) }
        }
        // The permission may have been changed in the iPhone's settings.
        .onChange(of: scenePhase) { permission = AVCaptureDevice.authorizationStatus(for: .video) }
    }

    @ViewBuilder
    private func picture(_ bounds: CGRect) -> some View {
        #if targetEnvironment(simulator)
        PretendCode(onRead: { read($0, at: bounds.center(172)) })
        corners(bounds)
        #else
        switch permission {
        case .authorized:
            CodePreview(isOn: scenePhase == .active && place == nil, onRead: read, onOther: onOther)
                .accessibilityLabel("Fotocamera")
            corners(bounds)
        case .notDetermined:
            VStack(spacing: 14) {
                Icon(.qr, size: 46).foregroundStyle(Theme.light)
                Button { Task { await ask() } } label: { KeyLabel("Attiva la fotocamera", .camera) }.buttonStyle(.key(.lit)).frame(maxWidth: 260)
            }
            .padding(16)
        default:
            VStack(spacing: 14) {
                Text("Per inquadrare serve la fotocamera").type(.strong).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                Button { PhoneSettings.open() } label: { KeyLabel("Apri Impostazioni") }.buttonStyle(.key(.normal)).frame(maxWidth: 260)
            }
            .padding(16)
        }
        #endif
    }

    private func corners(_ bounds: CGRect) -> some View {
        let side = min(172, bounds.height - 48)
        return ZStack {
            if place == nil { ScanLine().frame(width: side + 14, height: side) }
            Corners(rect: place ?? bounds.center(side)).animation(.easeOut(duration: 0.18), value: place)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ask() async {
        _ = await AVCaptureDevice.requestAccess(for: .video)
        permission = AVCaptureDevice.authorizationStatus(for: .video)
    }

    /// The corners close on the code, then the page goes on.
    private func read(_ link: PairingLink, at rect: CGRect) {
        guard place == nil else { return }
        place = rect.insetBy(dx: -10, dy: -10)
        Haptics.success()
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            onRead(link)
        }
    }
}

private extension CGRect {
    func center(_ side: CGFloat) -> CGRect { CGRect(x: midX - side / 2, y: midY - side / 2, width: side, height: side) }
}

/// Four corners of lit tube around something.
struct Corners: View, Animatable {
    var rect: CGRect

    var animatableData: CGRect.AnimatableData {
        get { rect.animatableData }
        set { rect.animatableData = newValue }
    }

    var body: some View {
        LightCanvas(bleed: 0) { context, _ in
            let arm = min(26, rect.width / 3), radius: CGFloat = 9
            var path = Path()
            let corners: [(x: CGFloat, y: CGFloat, h: CGFloat, v: CGFloat)] = [
                (rect.minX, rect.minY, 1, 1), (rect.maxX, rect.minY, -1, 1), (rect.maxX, rect.maxY, -1, -1), (rect.minX, rect.maxY, 1, -1),
            ]
            for (x, y, h, v) in corners {
                path.move(to: CGPoint(x: x, y: y + v * arm))
                path.addLine(to: CGPoint(x: x, y: y + v * radius))
                path.addQuadCurve(to: CGPoint(x: x + h * radius, y: y), control: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + h * arm, y: y))
            }
            context.tube(path, width: 3)
        }
    }
}

/// Goes up and down inside the corners.
private struct ScanLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { time in
            let phase = time.date.timeIntervalSinceReferenceDate / 1.7
            let height: CGFloat = reduceMotion ? 0.5 : 0.5 - 0.44 * cos(phase * .pi)
            LightCanvas(bleed: 12) { context, size in
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height * height))
                line.addLine(to: CGPoint(x: size.width, y: size.height * height))
                context.index(line, width: 2)
            }
        }
    }
}

// MARK: Camera

private struct CodePreview: UIViewRepresentable {
    let isOn: Bool
    let onRead: (PairingLink, CGRect) -> Void
    let onOther: () -> Void

    func makeUIView(context: Context) -> CodePreviewView { CodePreviewView() }

    func updateUIView(_ view: CodePreviewView, context: Context) {
        view.onRead = onRead
        view.onOther = onOther
        view.run(isOn)
    }

    static func dismantleUIView(_ view: CodePreviewView, coordinator: ()) { view.run(false) }
}

private final class CodePreviewView: UIView, AVCaptureMetadataOutputObjectsDelegate {
    var onRead: (PairingLink, CGRect) -> Void = { _, _ in }
    var onOther: () -> Void = {}

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "pairing.camera")
    private var isOn = false

    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    private var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        preview?.session = session
        preview?.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func run(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        let session = session
        queue.async { [weak self] in
            if on {
                if session.inputs.isEmpty { self?.prepare(session) }
                session.startRunning()
            } else {
                session.stopRunning()
            }
        }
    }

    private nonisolated func prepare(_ session: AVCaptureSession) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let output = AVCaptureMetadataOutput()
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        MainActor.assumeIsolated {
            for case let code as AVMetadataMachineReadableCodeObject in objects {
                guard let text = code.stringValue else { continue }
                if let link = PairingLink(text: text) {
                    onRead(link, preview?.transformedMetadataObject(for: code)?.bounds ?? bounds.insetBy(dx: 90, dy: 40))
                    return
                }
                onOther()
            }
        }
    }
}

#if targetEnvironment(simulator)
import CoreImage.CIFilterBuiltins

/// There is no camera in the simulator: the code of the pretend PC, "read" by the step "scan".
private struct PretendCode: View {
    let onRead: (PairingLink) -> Void
    private let text = "ynalab://pair?v=1&id=5b1d6a3e-7c42-4f0b-9d18-2a6e0c94f7b1&name=PC-Casa&code=123456&p=8765&h=127.0.0.1"

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).interpolation(.none).resizable().padding(12).background(.white, in: .rect(cornerRadius: 6)).padding(22)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .task {
            guard ["scan", "join"].contains(LaunchOptions.step) else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if let link = PairingLink(text: text) { onRead(link) }
        }
    }

    private var image: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
#endif
