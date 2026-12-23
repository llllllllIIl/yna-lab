import SwiftUI

/// Finding and joining the PC.
struct PairingView: View {
    @Environment(AppModel.self) private var app
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @State private var pairing: Pairing?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let pairing { PairingPage(pairing: pairing) }
            if !isJoined {
                IconKey(.close, connection.isPaired ? "Chiudi" : "Più tardi") { router.cover = nil }
                    .padding(.trailing, Theme.margin)
                    .padding(.top, 4)
            }
        }
        .page()
        .onChange(of: app.pairingLink, initial: true) { _, link in
            let pairing = self.pairing ?? Pairing(connection: connection)
            self.pairing = pairing
            guard let link else { return }
            pairing.read(link)
            app.pairingLink = nil
        }
    }

    private var isJoined: Bool { if case .joined = pairing?.step { true } else { false } }
}

private struct PairingPage: View {
    @Bindable var pairing: Pairing
    @Environment(Connection.self) private var connection
    @Environment(Router.self) private var router
    @FocusState private var isInAddress: Bool
    @FocusState private var isInCode: Bool

    var body: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 0) {
                    sign.padding(.top, page.size.height < 640 ? 14 : 34).padding(.bottom, 20)
                    Group {
                        switch pairing.step {
                        case .reading: reading(frame: min(240, page.size.height * 0.31))
                        case .found(let link): found(link)
                        case .joined(let name): joined(name)
                        }
                    }
                    .transition(.opacity)
                }
                .padding(.horizontal, Theme.margin)
                .padding(.bottom, 16)
                .frame(minHeight: page.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(Theme.Motion.panel, value: pairing.step)
        .animation(Theme.Motion.panel, value: pairing.problem)
    }

    private var sign: some View {
        HStack(alignment: .bottom, spacing: 14) {
            TubeText(text: "YNA", height: 50)
            Text("Lab").font(.system(size: 50, weight: .ultraLight)).foregroundStyle(Theme.text).frame(height: 50).fixedSize()
        }
        .accessibilityElement()
        .accessibilityLabel("YNA Lab")
    }

    private func heading(_ title: String, _ text: Text) -> some View {
        VStack(spacing: 6) {
            Text(title).type(.heading).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            text.type(.secondary).foregroundStyle(Theme.text2)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 18)
    }

    // MARK: Reading the code

    private func reading(frame height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Collega il tuo PC", Text("Sul PC apri \(Text(verbatim: "localhost:8765/pairing").fontWeight(.semibold).foregroundStyle(Theme.text)) e inquadra il codice."))
            CodeCamera(onRead: pairing.read, onOther: pairing.readAnotherCode).frame(height: height)
            if pairing.sawAnotherCode {
                Text("Questo codice non è di YNA Lab: apri la pagina sul PC e inquadra quello.").type(.note).foregroundStyle(Theme.redText).padding(.top, 8)
            }
            SectionTitle("Oppure scrivi i dati").padding(.top, 18).padding(.bottom, 10)
            HStack(spacing: 10) {
                Icon(.pc).foregroundStyle(Theme.light)
                TextField("Indirizzo del PC", text: $pairing.address, prompt: .prompt("192.168.1.20 o nome Tailscale"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($isInAddress)
                    .onSubmit { isInCode = true }
                    .accessibilityIdentifier("address")
            }
            .fieldFrame(focused: isInAddress, error: isWrongAddress, height: 52)
            CodeBoxes(code: $pairing.code, isWrong: isWrongCode, isFocused: $isInCode).padding(.top, 10)
            if let problem = pairing.problem { trouble(problem) } else {
                Text("Il codice di 6 cifre è sotto il QR. Al posto dell'indirizzo puoi usare il nome Tailscale.")
                    .type(.note).foregroundStyle(Theme.text2).padding(.top, 10)
            }
            Spacer(minLength: 16)
            Button { pairing.joinTyped() } label: { KeyLabel(pairing.isJoining ? "Mi collego…" : "Collega") }
                .buttonStyle(.key(.lit, busy: pairing.isJoining))
                .disabled(!pairing.canJoin || pairing.isJoining)
        }
        .onChange(of: pairing.isJoining) { _, isJoining in
            guard isJoining else { return }
            isInAddress = false
            isInCode = false
        }
    }

    private var isWrongCode: Bool { if case .code = pairing.problem { true } else { false } }
    private var isWrongAddress: Bool { if case .address = pairing.problem { true } else { false } }

    private func trouble(_ problem: Pairing.Problem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(problem.text).type(.secondary).foregroundStyle(Theme.redText).fixedSize(horizontal: false, vertical: true)
            if problem == .localNetwork { Button { PhoneSettings.open() } label: { KeyLabel("Apri Impostazioni") }.buttonStyle(.key(.normal, height: 44)) }
        }
        .padding(.top, 10)
        .onAppear { UIAccessibility.post(notification: .announcement, argument: problem.text) }
    }

    // MARK: Found

    private func found(_ link: PairingLink) -> some View {
        VStack(spacing: 0) {
            heading("Trovato \(link.name)", Text(question(link)))
            emblem(.pc)
            if let problem = pairing.problem { trouble(problem) }
            Spacer(minLength: 24)
            VStack(spacing: 10) {
                Button { pairing.joinFound() } label: { KeyLabel(pairing.isJoining ? "Mi collego…" : "Collega \(link.name)", .link) }
                    .buttonStyle(.key(.lit, busy: pairing.isJoining))
                    .disabled(pairing.isJoining)
                Button { pairing.readAgain() } label: { KeyLabel("Non è questo") }.buttonStyle(.key(.normal))
            }
        }
        .task {
            guard LaunchOptions.step == "join" else { return }
            pairing.joinFound()
        }
    }

    private func question(_ link: PairingLink) -> String {
        let place = link.hosts.first.map { "Risponde a \($0.host). " } ?? ""
        guard connection.isPaired, let name = connection.pcName, name != link.name else { return place + "Collega solo un PC tuo: dal telefono lo potrai usare e comandare." }
        return place + "Prenderà il posto di \(name)."
    }

    /// The thing in the middle, inside the corners of light.
    private func emblem(_ glyph: Glyph) -> some View {
        Icon(glyph, size: 78).foregroundStyle(Theme.light).glow(opacity: 0.8)
            .frame(width: 172, height: 172)
            .overlay { Corners(rect: CGRect(x: 6, y: 6, width: 160, height: 160)) }
            .overlay(alignment: .bottom) { if pairing.isJoining { SearchingRuler().frame(width: 96, height: 18).offset(y: 34) } }
            .padding(.vertical, 34)
            .accessibilityHidden(true)
    }

    // MARK: Joined

    private func joined(_ name: String) -> some View {
        VStack(spacing: 0) {
            heading("\(name) è collegato", Text("D'ora in poi si trovano da soli: nella rete di casa e, con Tailscale acceso, anche fuori."))
            emblem(.check)
            Spacer(minLength: 24)
            VStack(spacing: 10) {
                Button {
                    router.cover = nil
                    router.open(.call(.pc))
                } label: { KeyLabel("Chiama Claude", .phone) }
                .buttonStyle(.key(.lit))
                Button { router.cover = nil } label: { KeyLabel("Vai all'app") }.buttonStyle(.key(.normal))
            }
        }
    }
}
