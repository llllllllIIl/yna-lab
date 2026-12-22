import SwiftUI

/// Why a page has nothing from the PC, and the way out. Shows nothing while the PC answers.
struct PCStateCard: View {
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch connection.state {
        case .online: EmptyView()
        case .searching, .reconnecting: searching
        case .unpaired:
            card(.link, "Nessun PC collegato", "Collega il tuo PC: basta inquadrare un codice.", key: "Collega il PC") { router.open(.pairing) }
        case .needsRepair:
            card(.link, "Il PC non riconosce questo telefono", "Succede se il telefono è stato tolto dal programma sul PC.", key: "Collega di nuovo") { router.open(.pairing) }
        case .outdatedPC:
            card(.download, "Il programma sul PC è vecchio", "Aggiornalo per usare questa versione dell'app.", key: "Riprova") { connection.kick() }
        case .offline where connection.localNetworkDenied:
            card(.wifi, "L'app non può usare la rete di casa", "Attiva «Rete locale» per YNA Lab nelle impostazioni dell'iPhone.", key: "Apri Impostazioni") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .offline:
            card(.pc, "\(connection.pcName ?? "Il PC") non risponde", offlineText, key: "Riprova") { connection.kick() }
        }
    }

    private var offlineText: String {
        let checks = "Controlla che sia acceso e che il telefono sia nella stessa rete, o che Tailscale sia attivo su tutti e due."
        guard let seen = connection.lastSeen else { return checks }
        let when = Calendar.current.isDateInToday(seen)
            ? "alle \(seen.formatted(date: .omitted, time: .shortened))"
            : "il \(seen.formatted(.dateTime.day().month(.wide))) alle \(seen.formatted(date: .omitted, time: .shortened))"
        return "Visto l'ultima volta \(when). \(checks)"
    }

    private var searching: some View {
        HStack(spacing: 14) {
            SearchingRuler().frame(width: 74, height: 18)
            Text(connection.state == .reconnecting ? "Ricollego il PC…" : "Cerco il PC…").type(.body).foregroundStyle(Theme.text2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .panel()
        .accessibilityElement(children: .combine)
    }

    private func card(_ glyph: Glyph, _ title: String, _ text: String, key: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                Icon(glyph).foregroundStyle(Theme.text3)
                Text(title).type(.strong).foregroundStyle(Theme.text)
            }
            Text(text).type(.secondary).foregroundStyle(Theme.text2)
            Button(action: action) { KeyLabel(key) }.buttonStyle(.key).padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}

/// The index going back and forth: something is being looked for.
struct SearchingRuler: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { time in
            let phase = time.date.timeIntervalSinceReferenceDate / 1.6
            let swing: Double = cos(phase * .pi)
            Ruler(value: reduceMotion ? 0.5 : 0.5 - 0.5 * swing, ticks: 14, major: 100, minorLength: 5, majorLength: 5, growth: 5,
                  spread: 9, fills: false, indexLength: 16, indexWidth: 2.2)
        }
    }
}
