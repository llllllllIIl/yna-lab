import ReplayKit
import SwiftUI

/// The system's key that starts and stops the recording of the screen, invisible over our own drawing:
/// iOS lets nobody else start it.
struct BroadcastPicker: UIViewRepresentable {
    /// For VoiceOver.
    let name: String
    /// The key was touched; the user still has to confirm to iOS.
    let onTap: () -> Void

    /// The part of the app that records. AltStore renames it when it installs the app, so its name is read, never written.
    /// nil: the app was installed without it.
    static let recorder: String? = {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for url in items where url.pathExtension == "appex" {
            guard let bundle = Bundle(url: url), let part = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  part["NSExtensionPointIdentifier"] as? String == "com.apple.broadcast-services-upload" else { continue }
            return bundle.bundleIdentifier
        }
        return nil
    }()

    func makeCoordinator() -> Coordinator { Coordinator(onTap) }

    func makeUIView(context: Context) -> Container {
        let view = Container()
        view.picker.preferredExtension = Self.recorder
        view.picker.showsMicrophoneButton = false
        view.coordinator = context.coordinator
        view.name = name
        return view
    }

    func updateUIView(_ view: Container, context: Context) { context.coordinator.onTap = onTap }

    @MainActor
    final class Coordinator: NSObject {
        var onTap: () -> Void
        init(_ onTap: @escaping () -> Void) { self.onTap = onTap }
        @objc func touched() { onTap() }
    }

    /// The system's button as large as our drawing, without its own icon.
    final class Container: UIView {
        let picker = RPSystemBroadcastPickerView()
        weak var coordinator: Coordinator?
        var name = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(picker)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not in a storyboard") }

        override func layoutSubviews() {
            super.layoutSubviews()
            picker.frame = bounds
            for case let button as UIButton in picker.subviews {
                button.frame = picker.bounds
                button.setImage(nil, for: .normal)
                button.setImage(nil, for: .highlighted)
                button.accessibilityLabel = name
                if let coordinator { button.addTarget(coordinator, action: #selector(Coordinator.touched), for: .touchUpInside) }
            }
        }
    }
}
