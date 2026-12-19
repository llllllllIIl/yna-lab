import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case pc = "PC", agenda = "Agenda", alarms = "Sveglie", music = "Spotify PC"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .pc: "desktopcomputer"
        case .agenda: "calendar"
        case .alarms: "alarm"
        case .music: "waveform"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: AppTab = .pc
    @Namespace private var tabIndicator

    var body: some View {
        ZStack {
            GlowBackground()
            if model.needsPairing {
                PairingView()
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                content
            }
        }
        .animation(Theme.spring, value: model.needsPairing)
        .fullScreenCover(item: overlayBinding) { overlay in
            switch overlay.value {
            case .incomingAlarmCall(let caller): IncomingCallView(caller: caller)
            case .activeAlarmCall(let caller): ActiveAlarmCallView(caller: caller)
            case .claudeCall(let pc): ClaudeCallView(pc: pc)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .pc: PCView()
                case .agenda: AgendaView()
                case .alarms: AlarmsView()
                case .music: MusicView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .id(tab)

            tabBar
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { item in
                Button {
                    Theme.tap()
                    withAnimation(Theme.spring) { tab = item }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 20, weight: .semibold))
                        Text(item.rawValue).font(.caption2.weight(.semibold))
                        Circle().fill(Theme.primary).frame(width: 4, height: 4).opacity(tab == item ? 1 : 0)
                    }
                    .foregroundStyle(tab == item ? Theme.primary : Theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if tab == item {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Theme.primary.opacity(0.12))
                                .shadow(color: Theme.primary.opacity(0.5), radius: 12)
                                .matchedGeometryEffect(id: "tab", in: tabIndicator)
                        }
                    }
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(6)
        .glassCard(padding: 0)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    private var overlayBinding: Binding<IdentifiedOverlay?> {
        Binding(
            get: { model.overlay.map(IdentifiedOverlay.init) },
            set: { model.overlay = $0?.value })
    }
}

struct IdentifiedOverlay: Identifiable {
    let value: AppModel.Overlay
    var id: String { String(describing: value) }
}

/// Title row shared by the tabs: name, PC status, and the yellow-turned-violet "Test Sveglia".
struct ScreenHeader: View {
    @Environment(AppModel.self) private var model
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondaryText) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                StatusPill(text: model.online ? "PC Online" : "PC Offline",
                           color: model.online ? Theme.primary : Theme.danger, pulsing: model.online)
                Button {
                    model.overlay = .incomingAlarmCall(caller: "YNA Assistant")
                } label: {
                    GlowButtonLabel(title: "Test Sveglia", systemImage: "phone.fill", color: Theme.accent)
                        .font(.caption)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}
