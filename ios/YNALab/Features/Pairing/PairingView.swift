import SwiftUI

/// First screen: PC address + the 6-digit code shown at http://localhost:8765/pairing on the PC.
struct PairingView: View {
    @Environment(AppModel.self) private var model
    @State private var host = ""
    @State private var code = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            AvatarView(mouth: 0, speaking: false, listening: true, size: 120)
            Text("YNA Lab").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.gradient)
            Text("Collega il telefono al tuo PC").foregroundStyle(Theme.secondaryText)

            VStack(alignment: .leading, spacing: 14) {
                Text("Indirizzo del PC").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                TextField("es. 192.168.1.20 o nome Tailscale", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))

                Text("Codice di abbinamento").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                TextField("6 cifre", text: $code)
                    .keyboardType(.numberPad)
                    .font(.title2.monospacedDigit().weight(.bold))
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))
                Text("Sul PC apri http://localhost:8765/pairing per vedere il codice.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            .glassCard()

            if let message {
                Text(message).font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .transition(.opacity)
            }

            Button {
                Task { await pair() }
            } label: {
                GlowButtonLabel(title: busy ? "Collego…" : "Collega", systemImage: "link")
            }
            .buttonStyle(.pressable)
            .disabled(busy || host.isEmpty || code.count != 6)
            .opacity(host.isEmpty || code.count != 6 ? 0.5 : 1)
            Spacer()
        }
        .padding(24)
        .onAppear { host = model.host }
        .animation(Theme.spring, value: message)
    }

    private func pair() async {
        busy = true
        defer { busy = false }
        let cleanHost = host.trimmingCharacters(in: .whitespaces)
        do {
            let token = try await BridgeClient(host: cleanHost, token: nil).pair(code: code, deviceName: AppModel.deviceName)
            model.host = cleanHost
            model.paired(token: token)
            message = nil
        } catch BridgeError.badCode(let text) {
            message = text.prefix(1).uppercased() + text.dropFirst()
        } catch {
            message = "PC non raggiungibile: controlla l'indirizzo e che il programma sia acceso."
        }
    }
}
