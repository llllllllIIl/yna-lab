import SwiftUI

/// The PC does not answer: what to look at, with the things that the phone has already checked by itself.
struct PCMissing: View {
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @Environment(\.isInFront) private var isInFront
    @State private var checks = PCChecks()
    @State private var isTrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: tryAgain) { KeyLabel("Riprova", .refresh) }
                .buttonStyle(.key(.lit, busy: isTrying))
                .padding(.top, 20)
            Text("Controlla tre cose").type(.strong).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 26)
            RowGroup {
                step(1, "Il PC è acceso", "Se dorme, tocca un tasto", isDone: checks.isOn)
                step(2, "YNA Lab è aperto sul PC", checks.isStuck ? "È aperto ma non risponde: chiudilo e riaprilo" : "L'icona sta vicino all'orologio", isDone: false)
                step(3, "Siete sulla stessa rete", "Stesso Wi-Fi oppure Tailscale", isDone: checks.isSameNetwork)
            }
            .padding(.top, 10)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) { address }
                VStack(alignment: .leading, spacing: 0) { address }
            }
            .padding(.top, 4)
        }
        .task(id: isInFront) {
            while isInFront, !Task.isCancelled {
                checks = await PCChecks.look(at: connection.addresses)
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    @ViewBuilder
    private var address: some View {
        Text("Il PC ha cambiato indirizzo?").type(.secondary).foregroundStyle(Theme.text2)
        Button { router.open(.settings(.connection)) } label: {
            Text("Modificalo qui").type(.key).foregroundStyle(Theme.light)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func step(_ number: Int, _ title: String, _ detail: String, isDone: Bool) -> some View {
        HStack(spacing: 12) {
            Group {
                if isDone {
                    Icon(.check, size: 22)
                } else {
                    Text("\(number)").type(.numeral(24))
                }
            }
            .foregroundStyle(Theme.light)
            .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).type(.key).foregroundStyle(Theme.text)
                Text(detail).type(.note).foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(isDone ? "Verificato" : detail)")
    }

    private func tryAgain() {
        isTrying = true
        connection.kick()
        Task {
            try? await Task.sleep(for: .seconds(4))
            isTrying = false
        }
    }
}
