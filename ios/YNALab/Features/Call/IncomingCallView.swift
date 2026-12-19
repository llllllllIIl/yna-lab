import AVFoundation
import SwiftUI

/// "SVEGLIA CHIAMATA": full-screen incoming call with pulsing rings, used by "Test Sveglia".
struct IncomingCallView: View {
    @Environment(AppModel.self) private var model
    let caller: String
    @State private var ringer: AVAudioPlayer?
    @State private var shake = false

    var body: some View {
        ZStack {
            GlowBackground()
            VStack(spacing: 14) {
                Text("SVEGLIA CHIAMATA").font(.caption.weight(.bold)).kerning(2).foregroundStyle(Theme.primary)
                Text(caller).font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text)
                Text("Chiamata in arrivo dal PC…").font(.subheadline).foregroundStyle(Theme.secondaryText)
                Spacer()
                AvatarView(mouth: 0, speaking: false, listening: true, size: 200)
                    .rotationEffect(.degrees(shake ? 2 : -2))
                Waveform(active: true, bars: 34, height: 40).padding(.top, 30)
                Spacer()
                Text("Rispondi per il briefing della giornata").font(.footnote).foregroundStyle(Theme.accent)
                HStack {
                    callButton("Posticipa", icon: "bell.slash.fill", color: Theme.danger) {
                        stop()
                        model.overlay = nil
                    }
                    Spacer()
                    callButton("Rispondi", icon: "phone.fill", color: Theme.primary) {
                        stop()
                        model.overlay = .activeAlarmCall(caller: caller)
                    }
                }
                .padding(.horizontal, 40)
                .padding(.bottom, 30)
            }
            .padding(.top, 40)
        }
        .onAppear(perform: ring)
        .onDisappear(perform: stop)
    }

    private func callButton(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title).foregroundStyle(.white)
                    .frame(width: 76, height: 76).background(Circle().fill(color)).shadow(color: color, radius: 18)
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text)
            }
        }
        .buttonStyle(.pressable)
    }

    private func ring() {
        withAnimation(.easeInOut(duration: 0.08).repeatForever(autoreverses: true)) { shake = true }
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
        shake = false
    }
}
