import SwiftUI

/// What the picture cannot say by itself, in words over it: why it is not there, and what to do.
struct ScreenState: View {
    let remote: RemoteScreen
    let screen: Int
    let useMain: () -> Void
    let retry: () -> Void
    @Environment(Connection.self) private var connection

    private struct Words {
        var glyph: Glyph?
        let title: String
        var text: String?
        var key: String?
        var action: () -> Void = {}
    }

    var body: some View {
        ZStack {
            if let words {
                Color.black.opacity(remote.hasPicture ? 0.72 : 0.3)
                ViewThatFits(in: .vertical) {
                    card(words)
                    card(Words(title: words.title, key: words.key, action: words.action))
                    Text(words.title).type(.key).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(maxWidth: 420)
            } else if remote.phase == .elevated {
                Text("Questa finestra è aperta come amministratore: Windows non accetta comandi dal telefono.")
                    .type(.note).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background { RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Color(hex: 0x050F2C, opacity: 0.92)) }
                    .overlay { RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(Theme.keyEdge, lineWidth: 1) }
                    .padding(8)
                    .frame(maxWidth: 440, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: remote.phase)
        .animation(.easeOut(duration: 0.2), value: remote.hasPicture)
    }

    private var words: Words? {
        switch remote.phase {
        case .live, .elevated: remote.hasPicture ? nil : Words(title: "Apro lo schermo…")
        case .opening: Words(title: "Apro lo schermo…")
        case .restarting: Words(title: "Riapro lo schermo…", text: "Windows lo sta cambiando. Torna da solo in un momento.")
        case .locked: Words(glyph: .lock, title: "Il PC è bloccato", text: "Sbloccalo dal computer. Quando è bloccato, o chiede un permesso, Windows non lo mostra a nessuno.")
        case .missing:
            screen == 0
                ? Words(glyph: .pc, title: "Non trovo lo schermo", text: "Forse è spento o scollegato.", key: "Riprova", action: retry)
                : Words(glyph: .pc, title: "Lo schermo \(screen + 1) non c'è", text: "Forse è spento o scollegato.", key: "Usa lo schermo 1", action: useMain)
        case .lost:
            connection.isOnline || connection.state == .reconnecting
                ? Words(title: "Riconnetto…", text: "Il PC non riceve niente finché non torna.")
                : Words(glyph: .wifi, title: "Il PC non risponde", text: "Continuo a cercarlo. Sul PC non resta premuto niente.", key: "Riprova", action: retry)
        case .refused(let sentence): Words(glyph: .warning, title: "Lo schermo non si apre", text: sentence, key: "Riprova", action: retry)
        }
    }

    private func card(_ words: Words) -> some View {
        VStack(spacing: 6) {
            if let glyph = words.glyph {
                Icon(glyph, size: 30).foregroundStyle(Theme.light).padding(.bottom, 4)
            } else if words.key == nil {
                SearchingRuler().frame(width: 90, height: 18).padding(.bottom, 8)
            }
            Text(words.title).type(.strong).foregroundStyle(Theme.text)
            if let text = words.text { Text(text).type(.secondary).foregroundStyle(Theme.textOnLight) }
            if let key = words.key {
                Button(action: words.action) { Text(key).type(.key).padding(.horizontal, 20) }
                    .buttonStyle(.key(.normal, height: 44))
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
    }
}
