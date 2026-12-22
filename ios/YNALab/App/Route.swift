import Foundation

enum AppTab: String, CaseIterable, Identifiable {
    case claude, pc, agenda, alarms, music, photos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .pc: "PC"
        case .agenda: "Agenda"
        case .alarms: "Sveglie"
        case .music: "Musica"
        case .photos: "Foto"
        }
    }
}

enum CallKind: String {
    /// Claude sees and uses the PC.
    case pc
    /// Claude sees the iPhone and guides.
    case phone
    /// The morning call: Claude speaks first.
    case briefing
}

enum SettingsPage: String, CaseIterable {
    case home, connection, voice, face, notices, alarms, permissions, about
}

/// A place in the app, also written as a path: "claude/chat/ID", "pc/screen/1", "alarms/new".
/// Used by ynalab:// links, by notifications, by Claude during a call and by the automatic pictures.
enum Route: Hashable {
    case tab(AppTab)
    case chat(String)
    case notices
    case call(CallKind)
    case screen(Int)
    case newAppointment
    case newAlarm
    /// The alarm's call ringing inside the app.
    case ringing
    case equalizer
    case tidy
    case bin
    case settings(SettingsPage)
    case pairing

    init?(path: String) {
        let parts = path.split(separator: "/").map(String.init)
        switch (parts.first, parts.dropFirst().first, parts.dropFirst(2).first) {
        case ("claude", "chat", let id?): self = .chat(id)
        case ("claude", "notices", nil): self = .notices
        case ("call", let kind?, nil):
            guard let kind = CallKind(rawValue: kind) else { return nil }
            self = .call(kind)
        case ("pc", "screen", let index): self = .screen(index.flatMap(Int.init) ?? 0)
        case ("agenda", "new", nil): self = .newAppointment
        case ("alarms", "new", nil): self = .newAlarm
        case ("alarms", "ringing", nil): self = .ringing
        case ("music", "equalizer", nil): self = .equalizer
        case ("photos", "tidy", nil): self = .tidy
        case ("photos", "bin", nil): self = .bin
        case ("settings", let page, nil):
            guard let page = SettingsPage(rawValue: page ?? "home") else { return nil }
            self = .settings(page)
        case ("pairing", nil, nil): self = .pairing
        case (let tab?, nil, nil):
            guard let tab = AppTab(rawValue: tab) else { return nil }
            self = .tab(tab)
        default: return nil
        }
    }
}
