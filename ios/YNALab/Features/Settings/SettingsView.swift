import SwiftUI

/// The settings: how each thing is, and a page for each one.
struct SettingsView: View {
    let start: SettingsPage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Connection.self) private var connection
    @Environment(AvatarStore.self) private var avatar
    @Environment(AlarmService.self) private var alarms
    @Environment(Updates.self) private var updates
    @State private var path: [SettingsPage] = []
    @State private var sendsNotices = true
    @State private var missing = 0

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                PageHeader("Impostazioni") { dismiss() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if let update = updates.available { UpdateCard(update: update) }
                        SignatureNote(onlyIfSoon: true)
                        RowGroup { row(.connection, "PC", .pc, pc, isProblem: isPCProblem) }
                        group("Claude") {
                            row(.voice, "Voce", .voice, voice)
                            row(.face, "Volto", .face, avatar.image == nil ? "Disegno" : "La tua foto")
                        }
                        group("Telefono") {
                            row(.notices, "Notifiche", .bell, sendsNotices ? "Attive" : "Spente")
                            row(.alarms, "Sveglie", .alarms, alarms.isRefused ? "Manca il permesso" : alarms.isCall ? "Ti chiama Claude" : "Solo suono", isProblem: alarms.isRefused)
                            row(.permissions, "Permessi", .lock, missing == 0 ? "A posto" : missing == 1 ? "Uno spento" : "\(missing) spenti")
                        }
                        RowGroup { row(.about, "Informazioni", .info, AppInfo.version) }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Theme.margin)
                    .padding(.vertical, 12)
                }
            }
            .page()
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .home: EmptyView()
                case .connection: ConnectionPage()
                case .voice: VoicePage()
                case .face: FacePage()
                case .notices: NoticesPage()
                case .alarms: AlarmsPage()
                case .permissions: PermissionsPage()
                case .about: AboutPage()
                }
            }
        }
        .onAppear { if start != .home { path = [start] } }
        .task(id: scenePhase) {
            var refused = 0
            for permission in Permission.allCases {
                let state = await permission.state()
                if state == .refused { refused += 1 }
                if permission == .notifications { sendsNotices = state == .given }
            }
            missing = refused
        }
    }

    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            RowGroup { rows() }
        }
    }

    private func row(_ page: SettingsPage, _ name: String, _ glyph: Glyph, _ value: String, isProblem: Bool = false) -> some View {
        Button { path.append(page) } label: {
            Row(name, glyph: glyph) {
                HStack(spacing: 8) {
                    if isProblem { Lamp(tone: .red) }
                    RowArrow(value: value)
                }
            }
        }
        .accessibilityIdentifier("settings-\(page.rawValue)")
    }

    private var voice: String {
        let voices = AppModel.shared.voices
        return voices.voices.first { $0.id == voices.chosen }?.name ?? "Scegli"
    }

    private var pc: String {
        switch connection.state {
        case .online: connection.pcName ?? "Collegato"
        case .searching, .reconnecting: "Lo cerco…"
        case .unpaired: "Da collegare"
        case .needsRepair: "Da collegare di nuovo"
        case .outdatedPC: "Da aggiornare"
        case .offline: "Non risponde"
        }
    }

    private var isPCProblem: Bool {
        switch connection.state {
        case .needsRepair, .outdatedPC, .offline: true
        default: false
        }
    }
}

/// A newer version is waiting in AltStore.
struct UpdateCard: View {
    let update: Updates.Update
    @Environment(\.openURL) private var openURL
    @State private var lacksAltStore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Icon(.download).foregroundStyle(Theme.light)
                Text("Nuova versione \(update.version)").type(.strong).foregroundStyle(Theme.text)
            }
            if !update.notes.isEmpty { Text(update.notes).type(.secondary).foregroundStyle(Theme.text2).lineLimit(8) }
            Button { open(.app) } label: { KeyLabel("Aggiorna con AltStore") }.buttonStyle(.key(.lit)).padding(.top, 4)
            Button { open(.source) } label: {
                Text(lacksAltStore ? "AltStore non è installato su questo iPhone." : "Prima volta? Aggiungi YNA Lab alle fonti di AltStore")
                    .type(.note).foregroundStyle(lacksAltStore ? Theme.redText : Theme.light)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .panel(live: true)
    }

    private func open(_ page: Updates.AltStorePage) {
        Task { lacksAltStore = !(await Updates.open(page)) }
    }
}

/// How long the signature lasts: a free Apple ID signs for seven days.
struct SignatureNote: View {
    var onlyIfSoon = false
    @Environment(Updates.self) private var updates

    var body: some View {
        if let days = updates.daysLeft(now: Now.date), !onlyIfSoon || days < 2 {
            HStack(alignment: .top, spacing: 12) {
                Icon(days < 2 ? .warning : .clock).foregroundStyle(days < 2 ? Theme.redText : Theme.light)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(days)).type(.strong).foregroundStyle(Theme.text)
                    Text("Si rinnova da solo quando il PC è acceso con AltServer e l'iPhone è nella stessa rete. Oppure apri AltStore e tocca «Aggiorna tutto».")
                        .type(.note).foregroundStyle(Theme.text2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .panel(tone: days < 2 ? .red : .blue)
            .accessibilityElement(children: .combine)
        }
    }

    private func title(_ days: Int) -> String {
        switch days {
        case 0: "L'app scade oggi"
        case 1: "L'app scade domani"
        default: "Firma valida ancora \(days) giorni"
        }
    }
}
