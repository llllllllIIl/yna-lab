import Foundation
import Observation
import SwiftData

/// Everything that lives as long as the app, in one place.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let store: ModelContainer
    let router: Router
    let banners: Banners
    let notifications: PhoneNotifications
    let connection: Connection
    let events: EventStream
    let sound: AudioSessionOwner
    let avatar: AvatarStore
    let dictation: Dictation
    let inbox: ClaudeInbox
    let pc: PCModel
    let music: MusicModel
    let photos: PhotosModel
    let agenda: AgendaStore
    let alarms: AlarmService
    let call: CallCenter

    /// A pairing link opened from the camera, waiting for the user's confirmation.
    var pairingLink: PairingLink?

    private init() {
        store = Storage.open()
        router = Router()
        banners = Banners()
        notifications = PhoneNotifications()
        connection = Connection()
        events = EventStream(connection: connection)
        sound = AudioSessionOwner()
        avatar = AvatarStore()
        dictation = Dictation(sound: sound)
        inbox = ClaudeInbox(connection: connection, events: events, router: router, banners: banners, notifications: notifications)
        pc = PCModel(connection: connection, events: events, banners: banners)
        music = MusicModel(connection: connection, events: events, sound: sound, banners: banners)
        photos = PhotosModel(banners: banners, sound: sound)
        agenda = AgendaStore(store: store, router: router, banners: banners, notifications: notifications)
        alarms = AlarmService(store: store, router: router, banners: banners, ringer: Self.ringer())
        call = CallCenter()
        call.app = self
        router.startCall = { [weak self] in self?.call.start($0) }
    }

    private static func ringer() -> AlarmRinger {
        #if targetEnvironment(simulator)
        if LaunchOptions.demo { return PretendRinger() }
        #endif
        return SystemRinger()
    }

    /// Something goes on with the app in the background: the PC's sound or a call.
    var isBusyInBackground: Bool { music.isListening || call.isActive }

    func start() {
        #if targetEnvironment(simulator)
        if LaunchOptions.demo { DemoData.fill(store) }
        #endif
        connection.start()
        agenda.start()
        alarms.start()
        if let route = LaunchOptions.open.flatMap(Route.init(path:)) { router.open(route) }
    }

    func becameActive() {
        connection.becameActive()
        events.run(true)
        agenda.becameActive()
        alarms.becameActive()
        photos.becameActive()
    }

    func wentToBackground() {
        connection.wentToBackground(keepAlive: isBusyInBackground)
        events.run(isBusyInBackground)
        alarms.wentToBackground()
        inbox.scheduleRefresh()
    }

    func open(_ url: URL) {
        if let link = PairingLink(url) {
            pairingLink = link
            router.cover = .pairing
        } else if url.scheme == "ynalab", let route = Route(path: "\(url.host() ?? "")\(url.path())") {
            router.open(route)
        }
    }
}
