import AlarmKit
import AVFoundation
import EventKit
import Photos
import Speech
import UserNotifications

/// What iOS lets the app do, one thing at a time.
enum Permission: String, CaseIterable, Identifiable {
    case microphone, speech, notifications, alarms, photos, camera, calendar

    enum State: Equatable { case given, partial, refused, neverAsked }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .microphone: "Microfono"
        case .speech: "Riconoscimento vocale"
        case .notifications: "Notifiche"
        case .alarms: "Sveglie"
        case .photos: "Foto"
        case .camera: "Fotocamera"
        case .calendar: "Calendario"
        }
    }

    var purpose: String {
        switch self {
        case .microphone: "Per parlare con Claude in chiamata e per dettare."
        case .speech: "Trasforma in testo quello che dici, sull'iPhone."
        case .notifications: "Per dirti quando una chat ha qualcosa da mostrarti, e per i promemoria dell'agenda."
        case .alarms: "Per suonare anche con l'app chiusa, in silenzioso e con un Focus attivo."
        case .photos: "Per riordinare foto e video. Restano sul telefono."
        case .camera: "Per inquadrare il codice sul PC e per mostrare qualcosa a Claude in chiamata."
        case .calendar: "Per vedere in agenda anche gli impegni del calendario dell'iPhone."
        }
    }

    var glyph: Glyph {
        switch self {
        case .microphone: .mic
        case .speech: .voice
        case .notifications: .bell
        case .alarms: .alarms
        case .photos: .photos
        case .camera: .camera
        case .calendar: .agenda
        }
    }

    @MainActor
    func state() async -> State {
        if LaunchOptions.demo { return self == .camera ? .neverAsked : self == .calendar ? .refused : .given }
        switch self {
        case .microphone:
            return switch AVAudioApplication.shared.recordPermission {
            case .granted: .given
            case .denied: .refused
            default: .neverAsked
            }
        case .speech:
            return switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: .given
            case .notDetermined: .neverAsked
            default: .refused
            }
        case .notifications:
            return switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .notDetermined: .neverAsked
            case .denied: .refused
            default: .given
            }
        case .alarms:
            return switch AlarmManager.shared.authorizationState {
            case .authorized: .given
            case .notDetermined: .neverAsked
            default: .refused
            }
        case .photos:
            return switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
            case .authorized: .given
            case .limited: .partial
            case .notDetermined: .neverAsked
            default: .refused
            }
        case .camera:
            return switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .given
            case .notDetermined: .neverAsked
            default: .refused
            }
        case .calendar:
            return switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: .given
            case .notDetermined: .neverAsked
            default: .refused
            }
        }
    }

    /// Only the first time iOS asks the user; later the answer changes in the iPhone's settings.
    @MainActor
    func ask() async {
        switch self {
        case .microphone: _ = await AVAudioApplication.requestRecordPermission()
        case .speech: _ = await SystemListener.askPermission()
        case .notifications: _ = await AppModel.shared.notifications.askPermission()
        case .alarms: _ = try? await AlarmManager.shared.requestAuthorization()
        case .photos: _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .calendar: await AppModel.shared.agenda.phoneCalendar.turn(true)
        }
    }
}
