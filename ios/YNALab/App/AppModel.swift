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
    let voices: VoiceCatalog
    let inbox: ClaudeInbox
    let pc: PCModel
    let music: MusicModel
    let photos: PhotosModel
    let agenda: AgendaStore
    let alarms: AlarmService
    let call: CallCenter
    let updates: Updates

    /// The PC did not answer for a while.
    @ObservationIgnored private var wasAway = false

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
        voices = VoiceCatalog(connection: connection, events: events, sound: sound, banners: banners)
        inbox = ClaudeInbox(connection: connection, events: events, router: router, banners: banners, notifications: notifications)
        pc = PCModel(connection: connection, events: events, banners: banners)
        music = MusicModel(connection: connection, events: events, sound: sound, banners: banners)
        photos = PhotosModel(banners: banners, sound: sound)
        agenda = AgendaStore(store: store, router: router, banners: banners, notifications: notifications)
        alarms = AlarmService(store: store, router: router, banners: banners, ringer: Self.ringer())
        call = CallCenter()
        updates = Updates()
        call.app = self
        dictation.problem = { [weak self] in self?.banners.problem($0, $1) }
        router.startCall = { [weak self] in self?.call.start($0) }
        connection.onChange { [weak self] in self?.tell($0) }
        inbox.isCovered = { [weak self] in self.map { $0.call.isActive && $0.call.isExpanded } ?? false }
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
        music.becameActive()
        Task { await updates.lookNowAndThen() }
    }

    func wentToBackground() {
        connection.wentToBackground(keepAlive: isBusyInBackground)
        events.run(isBusyInBackground)
        alarms.wentToBackground()
        inbox.scheduleRefresh()
    }

    /// The pages say by themselves that the PC is away. A banner only when the user is waiting for it.
    private func tell(_ state: Connection.State) {
        let name = connection.pcName ?? "PC"
        switch state {
        case .online:
            guard wasAway, !call.isActive else { break }
            banners.show("\(name) è tornato", connection.latencyMs.map { "Risponde in \($0) ms" }, glyph: .pc)
        case .offline where music.isListening:
            banners.show(Banners.Banner(title: "Riconnetto…", detail: "\(name) non risponde", glyph: .refresh))
        default: break
        }
        wasAway = switch state {
        case .offline: true
        case .online, .unpaired: false
        default: wasAway
        }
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
