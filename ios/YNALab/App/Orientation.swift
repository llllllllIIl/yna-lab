import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The app stays upright; only the PC screen may turn.
    @MainActor static var allowed: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppModel.shared.notifications.start()
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowed
    }
}

@MainActor
enum Orientation {
    /// - allowed: what the phone may turn to from now on.
    /// - now: turn to this at once (nil: only change what is allowed).
    static func set(allowed: UIInterfaceOrientationMask, now: UIInterfaceOrientationMask? = nil) {
        AppDelegate.allowed = allowed
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        var controller = scene.keyWindow?.rootViewController
        while let c = controller {
            c.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = c.presentedViewController
        }
        if let now { scene.requestGeometryUpdate(.iOS(interfaceOrientations: now)) { _ in } }
    }
}
