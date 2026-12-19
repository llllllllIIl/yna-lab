import AVFoundation
import SwiftUI

/// Full-screen incoming "alarm call", also used by "Prova sveglia".
struct IncomingCallView: View {
    @Environment(AppModel.self) private var model
    let caller: String
    @State private var ringer: AVAudioPlayer?
    @State private var pulse = false

    var body: some View {
        ZStack {
            GlowBackground()
            VStack(spacing: 10) {
                Text("SVEGLIA").font(.footnote.weight(.bold)).kerning(2).foregroundStyle(Theme.neon)
                Text(caller).font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.text).neonGlow(radius: 10)
                Text("Chiamata in arrivo…").font(.subheadline).foregroundStyle(Theme.secondaryText)
                Spacer()
                PhotoAvatarView(mouth: 0, speaking: false, listening: true, size: 200)
                    .scaleEffect(pulse ? 1.03 : 0.98)
                Spacer()
                HStack {
                    VStack(spacing: 8) {
                        Button { stop(); model.overlay = nil } label: { CircleIconButton(systemImage: "phone.down.fill", color: Theme.danger) }
                            .buttonStyle(.pressable)
                        Text("Rifiuta").font(.footnote).foregroundStyle(Theme.text)
                    }
                    Spacer()
                    VStack(spacing: 8) {
                        Button { stop(); model.overlay = .morningCall(caller: caller) } label: {
                            CircleIconButton(systemImage: "phone.fill", color: Theme.neon)
                        }
                        .buttonStyle(.pressable)
                        Text("Rispondi").font(.footnote).foregroundStyle(Theme.text)
                    }
                }
                .padding(.horizontal, 48)
                .padding(.bottom, 40)
            }
            .padding(.top, 50)
        }
        .onAppear(perform: ring)
        .onDisappear(perform: stop)
    }

    private func ring() {
        withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulse = true }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let url = Bundle.main.url(forResource: "suoneria-classica", withExtension: "caf") {
            ringer = try? AVAudioPlayer(contentsOf: url)
            ringer?.numberOfLoops = -1
            ringer?.play()
        }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    private func stop() {
        ringer?.stop()
    }
}

/// After "Rispondi": Claude gives the morning briefing when the PC answers, otherwise the agenda is read aloud.
struct MorningCallView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("morningWithClaude") private var morningWithClaude = true
    let caller: String
    @State private var useClaude: Bool?

    var body: some View {
        Group {
            switch useClaude {
            case true?: ClaudeCallView(kind: .briefing)
            case false?: ActiveAlarmCallView(caller: caller)
            case nil:
                ZStack { GlowBackground(); ProgressView().tint(Theme.neon) }
            }
        }
        .task {
            guard morningWithClaude else { useClaude = false; return }
            await model.checkHealth()
            useClaude = model.online && !model.needsPairing
        }
    }
}
