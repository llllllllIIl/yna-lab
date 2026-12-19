import AVFoundation
import ReplayKit
import SwiftData
import SwiftUI

/// Voice call with Claude. pc = Claude sees and uses the PC (live picture behind the avatar);
/// otherwise Claude sees the iPhone through screen recording and guides you.
struct ClaudeCallView: View {
    @Environment(AppModel.self) private var model
    @Query private var agenda: [AgendaItem]
    let pc: Bool

    @State private var speaker = Speaker()
    @State private var listener = SpeechListener()
    @State private var controller: CallController?
    @State private var screenFeed = ScreenSocket()
    @State private var relay: PhoneFrameRelay?
    @State private var screens: [ScreenInfo] = []
    @State private var screen = 0
    @State private var started = Date.now
    @State private var denied = false

    var body: some View {
        ZStack {
            GlowBackground()
            if pc, let image = screenFeed.image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                    .opacity(0.35).blur(radius: 1).ignoresSafeArea()
            }
            VStack(spacing: 14) {
                header
                if pc { pcPreview } else { phoneHelp }
                Spacer(minLength: 0)
                AvatarView(mouth: speaker.mouth, speaking: speaker.speaking,
                           listening: controller?.phase == .listening || isAsking, size: pc ? 150 : 200)
                statusLine
                transcript
                Spacer(minLength: 0)
                controls
            }
            .padding(.top, 20)
            .padding(.horizontal, 16)
        }
        .task { await begin() }
        .onDisappear(perform: end)
        .alert("Microfono non consentito", isPresented: $denied) {
            Button("Chiudi") { model.overlay = nil }
        } message: {
            Text("Consenti microfono e riconoscimento vocale a YNA Lab in Impostazioni per parlare con Claude.")
        }
    }

    private var isAsking: Bool {
        if case .asking = controller?.phase { return true }
        return false
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text(pc ? "CHIAMATA · CLAUDE SUL PC" : "CHIAMATA · CLAUDE DAL TELEFONO")
                .font(.caption.weight(.bold)).kerning(1.5).foregroundStyle(pc ? Theme.primary : Theme.accent)
            Text("Claude").font(.title.weight(.bold)).foregroundStyle(Theme.text)
            TimelineView(.periodic(from: started, by: 1)) { ctx in
                let s = Int(ctx.date.timeIntervalSince(started))
                Text(String(format: "%02d:%02d", s / 60, s % 60)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var pcPreview: some View {
        VStack(spacing: 8) {
            if screens.count > 1 {
                Picker("Schermo", selection: $screen) {
                    ForEach(screens) { Text("Schermo \($0.index + 1)").tag($0.index) }
                }
                .pickerStyle(.segmented)
                .onChange(of: screen) { _, s in
                    controller?.screen = s
                    screenFeed.connect(client: model.client, screen: s, fps: 6, maxWidth: 960)
                }
            }
            Group {
                if let image = screenFeed.image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)).aspectRatio(16 / 9, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.primary.opacity(0.4)))
        }
    }

    private var phoneHelp: some View {
        HStack(spacing: 12) {
            BroadcastPicker().frame(width: 44, height: 44)
            Text("Tocca il pulsante e scegli «YNA Lab Schermo» per far vedere a Claude lo schermo del telefono.")
                .font(.footnote).foregroundStyle(Theme.secondaryText)
        }
        .glassCard(padding: 12, tint: Theme.accent)
    }

    private var statusLine: some View {
        Group {
            switch controller?.phase {
            case .asking(_, let summary)?: Text("Claude chiede: \(summary) — rispondi «sì» o «no»").foregroundStyle(Theme.accent)
            case .listening?: Text(listener.partial.isEmpty ? "Ti ascolto…" : listener.partial).foregroundStyle(Theme.text)
            default: Text(controller?.status ?? "Collego…").foregroundStyle(Theme.secondaryText)
            }
        }
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .animation(Theme.spring, value: controller?.phase)
        .frame(minHeight: 44)
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array((controller?.transcript ?? []).suffix(3).enumerated()), id: \.offset) { _, line in
                Text("\(Text("\(line.who): ").bold().foregroundStyle(line.who == "Tu" ? Theme.primary : Theme.accent))\(Text(line.text).foregroundStyle(Theme.text))")
            }
            .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 10)
    }

    private var controls: some View {
        HStack(spacing: 50) {
            Button {
                controller?.muted.toggle()
            } label: {
                Image(systemName: controller?.muted == true ? "mic.slash.fill" : "mic.fill")
                    .font(.title2).foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(controller?.muted == true ? Theme.accent : .white.opacity(0.12)))
            }
            .buttonStyle(.pressable)
            Button {
                end()
                model.overlay = nil
            } label: {
                Image(systemName: "phone.down.fill").font(.title).foregroundStyle(.white)
                    .frame(width: 76, height: 76).background(Circle().fill(Theme.danger)).shadow(color: Theme.danger, radius: 18)
            }
            .buttonStyle(.pressable)
        }
        .padding(.bottom, 30)
    }

    // MARK: Lifecycle

    private func begin() async {
        guard await listener.requestAuthorization() else { denied = true; return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? session.setActive(true)

        let client = model.client
        if pc {
            screens = (try? await client.screens()) ?? []
            screenFeed.connect(client: client, screen: screen, fps: 6, maxWidth: 960)
        } else {
            let relay = PhoneFrameRelay(client: client)
            relay.start()
            self.relay = relay
        }

        let controller = CallController(mode: pc ? "call-pc" : "call-phone", chat: ChatSocket(client: client),
                                        speaker: speaker, listener: listener)
        controller.screen = screen
        controller.agenda = AgendaQueries.bridgePayload(for: .now, from: agenda.map(\.entry))
        self.controller = controller
        controller.start(greeting: pc ? "Ciao! Vedo il tuo PC. Cosa facciamo?" : "Ciao! Avvia la registrazione schermo e dimmi come posso aiutarti.")
    }

    private func end() {
        controller?.hangUp()
        screenFeed.disconnect()
        relay?.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// System button that starts the "YNA Lab Schermo" screen recording.
struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = "com.ynalab.app.screen"
        picker.showsMicrophoneButton = false
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
