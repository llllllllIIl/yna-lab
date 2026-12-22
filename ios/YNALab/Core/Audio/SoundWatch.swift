@preconcurrency import AVFAudio
import UIKit

/// What can happen to the sound while the app uses it, in one place.
@MainActor
final class SoundWatch {
    enum Event: Sendable {
        /// A phone call, an alarm, another app: the system stopped our sound.
        case taken
        case givenBack
        /// Headphones or a car arrived or left.
        case routeChanged
        /// The system's sound service started again: everything must be made new.
        case wasReset
        /// The app is in front again; an end of the interruption is not always announced.
        case appIsBack
    }

    private var observers: [NSObjectProtocol] = []

    init(_ handler: @escaping @MainActor @Sendable (Event) -> Void) {
        func watch(_ name: Notification.Name, _ meaning: @escaping @Sendable (Notification) -> Event?) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                guard let event = meaning(notification) else { return }
                MainActor.assumeIsolated { handler(event) }
            })
        }
        watch(AVAudioSession.interruptionNotification) { notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
            return type == .began ? .taken : .givenBack
        }
        watch(AVAudioSession.routeChangeNotification) { notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return nil }
            // The other reasons are our own changes of category and loudspeaker.
            return reason == .newDeviceAvailable || reason == .oldDeviceUnavailable ? .routeChanged : nil
        }
        watch(AVAudioSession.mediaServicesWereResetNotification) { _ in .wasReset }
        watch(UIApplication.didBecomeActiveNotification) { _ in .appIsBack }
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    static var isOnHeadphones: Bool {
        let own: Set<AVAudioSession.Port> = [.builtInReceiver, .builtInSpeaker]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { !own.contains($0.portType) }
    }
}
