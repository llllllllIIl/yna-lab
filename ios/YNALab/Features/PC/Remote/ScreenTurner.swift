import Observation
import UIKit

/// The remote screen is the only page that turns with the phone. Its key turns it too, for who keeps the rotation of
/// the iPhone locked.
@MainActor
@Observable
final class ScreenTurner {
    /// Landscape with the island at the right.
    private(set) var isMirrored = false

    /// Turned with the key: it stays so until the phone itself is held that way.
    @ObservationIgnored private var asked: UIInterfaceOrientationMask?
    @ObservationIgnored private var watch: Task<Void, Never>?

    func begin() {
        guard watch == nil else { return }
        Orientation.set(allowed: .allButUpsideDown)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        watch = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIDevice.orientationDidChangeNotification) {
                self?.phoneTurned()
            }
        }
        look()
    }

    /// Back upright, like the rest of the app.
    func end() {
        guard let watch else { return }
        watch.cancel()
        self.watch = nil
        asked = nil
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        Orientation.set(allowed: .portrait, now: .portrait)
    }

    func turn(toLandscape: Bool) {
        let allowed: UIInterfaceOrientationMask = toLandscape ? .landscape : .portrait
        asked = allowed
        Orientation.set(allowed: allowed, now: toLandscape ? .landscapeRight : .portrait)
        look()
    }

    /// Only for the automatic pictures: the island at the right.
    func turnMirrored() {
        asked = .landscapeLeft
        Orientation.set(allowed: .landscapeLeft, now: .landscapeLeft)
        look()
    }

    private func phoneTurned() {
        let phone = UIDevice.current.orientation
        if let asked, asked == .portrait ? phone.isPortrait : phone.isLandscape {
            self.asked = nil
            Orientation.set(allowed: .allButUpsideDown)
        }
        look()
    }

    /// The page turns a moment after the phone.
    private func look() {
        Task {
            for wait in [50, 350, 700] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard let page = Self.page else { continue }
                if (page == .landscapeLeft) != isMirrored { isMirrored = page == .landscapeLeft }
                // iOS drops a request that comes while it is busy with another change of the page: ask again.
                if wait > 50, let asked, asked != .landscapeLeft, asked == .portrait ? page.isLandscape : page.isPortrait {
                    Orientation.set(allowed: asked, now: asked == .portrait ? .portrait : .landscapeRight)
                }
            }
        }
    }

    private static var page: UIInterfaceOrientation? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.effectiveGeometry.interfaceOrientation
    }
}
