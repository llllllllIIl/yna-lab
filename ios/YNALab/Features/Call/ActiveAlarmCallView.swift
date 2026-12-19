import AVFoundation
import SwiftData
import SwiftUI

/// Answered alarm call: a running timer while the assistant reads today's agenda.
struct ActiveAlarmCallView: View {
    @Environment(AppModel.self) private var model
    @Query private var agenda: [AgendaItem]
    let caller: String
    @State private var speaker = Speaker()
    @State private var started = Date.now

    var body: some View {
        ZStack {
            GlowBackground()
            VStack(spacing: 16) {
                Text(caller).font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.text).neonGlow(radius: 10)
                TimelineView(.periodic(from: started, by: 1)) { ctx in
                    let s = Int(ctx.date.timeIntervalSince(started))
                    Text(String(format: "%02d:%02d", s / 60, s % 60)).font(.headline.monospacedDigit()).foregroundStyle(Theme.primary)
                }
                Spacer()
                PhotoAvatarView(mouth: speaker.mouth, speaking: speaker.speaking, listening: false, size: 220)
                Spacer()
                Button {
                    speaker.stopSpeaking()
                    model.overlay = nil
                } label: {
                    CircleIconButton(systemImage: "phone.down.fill", color: Theme.danger)
                }
                .buttonStyle(.pressable)
                .padding(.bottom, 40)
            }
            .padding(.top, 50)
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            speaker.speak(AgendaQueries.briefingText(for: .now, from: agenda.map(\.entry))) {}
        }
    }
}
