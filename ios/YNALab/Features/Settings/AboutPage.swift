import SwiftUI

/// Version, what is new, the signature, and the app's log.
struct AboutPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(Connection.self) private var connection
    @Environment(Banners.self) private var banners
    @Environment(Updates.self) private var updates
    @State private var isSending = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Informazioni") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    sign
                    if let update = updates.available { UpdateCard(update: update) } else { check }
                    SignatureNote()
                    if !News.items.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle("Novità di questa versione")
                            VStack(alignment: .leading, spacing: 11) {
                                ForEach(News.items, id: \.self) { item in
                                    HStack(alignment: .firstTextBaseline, spacing: 11) {
                                        Lamp().alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                                        Text(item).type(.secondary).foregroundStyle(Theme.text)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .panel()
                        }
                    }
                    log
                    Button {
                        if let url = URL(string: "https://github.com/llllllllIIl/yna-lab") { openURL(url) }
                    } label: { KeyLabel("Codice e guide su GitHub", .link) }
                    .buttonStyle(.key(.normal))
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 12)
            }
        }
        .page()
    }

    private var sign: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 11) {
                TubeText(text: "YNA", height: 38)
                Text("Lab").font(.system(size: 38, weight: .ultraLight)).foregroundStyle(Theme.text).frame(height: 38).fixedSize()
            }
            Text("Versione \(AppInfo.version)").type(.secondary).foregroundStyle(Theme.text2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .accessibilityElement()
        .accessibilityLabel("YNA Lab, versione \(AppInfo.version)")
    }

    private var check: some View {
        RowGroup {
            Button { Task { await updates.look() } } label: {
                Row("Cerca aggiornamenti", glyph: .refresh, detail: found) { if updates.check == .running { SearchingRuler().frame(width: 60, height: 18) } }
            }
            .buttonStyle(.plain)
            .disabled(updates.check == .running)
        }
    }

    private var found: String? {
        switch updates.check {
        case .never, .running: nil
        case .done: "Hai la versione più recente."
        case .failed: "Non sono riuscito a controllare. Riprova con internet attivo."
        }
    }

    private var log: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Se qualcosa non va")
            Text("Il registro dice cosa ha fatto l'app e gli errori. Non contiene chat, frasi dette, impegni, foto né indirizzi.")
                .type(.secondary).foregroundStyle(Theme.text2)
            HStack(spacing: 10) {
                Button { copy() } label: { KeyLabel("Copia", .copy) }.buttonStyle(.key(.normal))
                Button { send() } label: { KeyLabel("Manda al PC", .pc) }
                    .buttonStyle(.key(.normal, busy: isSending))
                    .disabled(!connection.isOnline || isSending)
            }
        }
    }

    private func copy() {
        Task {
            UIPasteboard.general.string = String(decoding: await PhoneLog.shared.contents(), as: UTF8.self)
            banners.show("Registro copiato", glyph: .copy)
        }
    }

    private func send() {
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await connection.client.sendDiagnostics(await PhoneLog.shared.contents())
                banners.show("Registro mandato al PC", "È nella cartella dei registri di YNA Lab")
            } catch {
                connection.report(error)
                banners.problem(error)
            }
        }
    }
}

/// The lines of NOVITA.md, the same text that AltStore shows.
enum News {
    static let items: [String] = {
        guard let url = Bundle.main.url(forResource: "NOVITA", withExtension: "md"), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return lines(text)
    }()

    /// Only the ones of this version: the older ones come after a line of dashes.
    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).prefix { $0 != "---" }.filter { $0.hasPrefix("- ") }.map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }
    }
}
