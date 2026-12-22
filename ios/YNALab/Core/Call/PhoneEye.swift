import AVFoundation
import Foundation

/// Shows Claude what the user shows: the iPhone's screen, recorded by iOS, or its camera. About a picture a second goes to
/// the PC, only when something changed.
@MainActor
final class PhoneEye {
    /// Whether pictures really arrive to the PC; told at every change.
    var onSeen: (Bool) -> Void = { _ in }

    private let client: @MainActor () -> BridgeClient
    private var sight = CallScene.Sight.none
    private var receiver: FrameReceiver?
    private(set) var camera: CallCamera?
    private var isSeen = false
    private var isSending = false
    /// The newest picture that waits for the one before to be sent; older ones are useless.
    private var waiting: Data?
    /// The last sign of the source, and the last picture the PC took.
    private var lastSign = Date.distantPast
    private var lastDelivery = Date.distantPast
    private var watch: Task<Void, Never>?

    init(client: @escaping @MainActor () -> BridgeClient) { self.client = client }

    func look(at new: CallScene.Sight) {
        guard new != sight else { return }
        sight = new
        waiting = nil
        (lastSign, lastDelivery) = (.distantPast, .distantPast)
        if new == .phone { receive() } else { stopReceiving() }
        if new == .camera { openCamera() } else { closeCamera() }
        if new == .phone || new == .camera { startWatching() } else { stopWatching() }
    }

    /// iOS takes the camera away in the background.
    func appIsInFront(_ on: Bool) { camera?.run(on) }

    func stop() { look(at: .none) }

    // MARK: Sources

    private func receive() {
        guard receiver == nil else { return }
        let receiver = FrameReceiver { [weak self] picture in self?.arrived(picture) }
        receiver.start()
        self.receiver = receiver
    }

    private func stopReceiving() {
        receiver?.stop()
        receiver = nil
    }

    private func openCamera() {
        guard camera == nil else { return }
        let camera = CallCamera { [weak self] picture in self?.arrived(picture) }
        camera.run(true)
        self.camera = camera
    }

    private func closeCamera() {
        camera?.run(false)
        camera = nil
    }

    // MARK: To the PC

    /// nil: the source is alive and nothing changed.
    private func arrived(_ picture: Data?) {
        lastSign = Date()
        if let picture { waiting = picture }
        sendNext()
    }

    private func sendNext() {
        guard !isSending, let picture = waiting else { return }
        waiting = nil
        isSending = true
        let source = sight == .camera ? "camera" : "screen", sent = sight
        Task {
            do {
                try await client().sendPhoneFrame(picture, source: source)
                if sent == sight { lastDelivery = Date() }
            } catch {
                // Kept, unless a newer one is already here: an unchanged screen would not come again.
                if waiting == nil, sent == sight { waiting = picture }
                try? await Task.sleep(for: .seconds(1))
            }
            isSending = false
            update()
            sendNext()
        }
    }

    private func startWatching() {
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.update()
            }
        }
    }

    private func stopWatching() {
        watch?.cancel()
        watch = nil
        update()
    }

    /// True only if the source is alive now and the PC has its latest picture.
    private func update() {
        let isAlive = lastSign.timeIntervalSinceNow > -5 && lastDelivery != .distantPast
        let now = isAlive && (waiting == nil || lastDelivery.timeIntervalSinceNow > -5)
        guard now != isSeen else { return }
        isSeen = now
        PhoneLog.info(.call, "phone seen", ["on": "\(now)"])
        onSeen(now)
    }
}

/// The recording extension of this app, whatever name the installation gave it: AltStore puts the team in the identifier.
enum BroadcastExtension {
    /// nil: the app was installed without it.
    static let identifier: String? = {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for url in items where url.pathExtension == "appex" {
            guard let bundle = Bundle(url: url), let info = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  info["NSExtensionPointIdentifier"] as? String == "com.apple.broadcast-services-upload" else { continue }
            return bundle.bundleIdentifier
        }
        return nil
    }()
}
