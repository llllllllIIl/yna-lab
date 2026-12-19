import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case calls = "Chiamate", pc = "PC", agenda = "Agenda", alarms = "Sveglie", music = "Musica", photos = "Foto"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .calls: "phone"
        case .pc: "desktopcomputer"
        case .agenda: "calendar"
        case .alarms: "alarm"
        case .music: "music.note"
        case .photos: "photo.on.rectangle"
        }
    }
}

enum CallKind: Equatable {
    case pc, phone, briefing
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: AppTab = .calls

    var body: some View {
        ZStack {
            GlowBackground()
            if model.needsPairing {
                PairingView().transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    Group {
                        switch tab {
                        case .calls: CallsView()
                        case .pc: PCView()
                        case .agenda: AgendaView()
                        case .alarms: AlarmsView()
                        case .music: MusicView()
                        case .photos: PhotosView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                    .id(tab)
                    tabBar
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.needsPairing)
        .animation(.easeInOut(duration: 0.15), value: tab)
        .fullScreenCover(item: overlayBinding) { overlay in
            switch overlay.value {
            case .incomingAlarmCall(let caller): IncomingCallView(caller: caller)
            case .morningCall(let caller): MorningCallView(caller: caller)
            case .claudeCall(let kind): ClaudeCallView(kind: kind)
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { item in
                Button {
                    Theme.tap()
                    tab = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon).font(.system(size: 21, weight: .regular))
                        Text(item.rawValue).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(tab == item ? Theme.neon : Theme.secondaryText)
                    .shadow(color: tab == item ? Theme.neon.opacity(0.9) : .clear, radius: 6)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.background.opacity(0.94).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Theme.neon.opacity(0.35)).frame(height: 1) }
    }

    private var overlayBinding: Binding<IdentifiedOverlay?> {
        Binding(get: { model.overlay.map(IdentifiedOverlay.init) }, set: { model.overlay = $0?.value })
    }
}

struct IdentifiedOverlay: Identifiable {
    let value: AppModel.Overlay
    var id: String { String(describing: value) }
}
