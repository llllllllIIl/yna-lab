import AVFAudio
import SwiftUI

/// How the alarms ring: with Claude, with which ringtone, and a real try.
struct AlarmChoices: View {
    var showsSnooze = false
    @Environment(AlarmService.self) private var alarms
    @Environment(Banners.self) private var banners
    @State private var isChoosing = LaunchOptions.step == "ringtones"

    var body: some View {
        RowGroup {
            Toggle(isOn: Binding(get: { alarms.isCall }, set: alarms.setCall)) {
                Row("Buongiorno con Claude", glyph: .sunrise, detail: "Ti chiama lui e ti legge l'agenda")
            }
            .toggleStyle(.neon)
            .padding(.trailing, 14)
            Button { isChoosing = true } label: { Row("Suoneria", glyph: .bell) { RowArrow(value: AlarmSounds.name(alarms.sound)) } }.buttonStyle(.plain)
            if showsSnooze {
                Menu {
                    ForEach([5, 9, 15], id: \.self) { minutes in Button("\(minutes) minuti") { alarms.setSnooze(minutes) } }
                } label: { Row("Richiama dopo", glyph: .clock) { RowArrow(value: "\(alarms.snoozeMinutes) minuti") } }
            }
            Button(action: test) { Row("Prova la sveglia", glyph: .play) }.buttonStyle(.plain)
        }
        .sheet(isPresented: $isChoosing) {
            SheetPage("Suoneria", text: "Tocca per ascoltarla. Vale per tutte le sveglie che non ne hanno una loro.") {
                RowGroup { Ringtones(chosen: alarms.sound, choose: alarms.setSound) }
            }
        }
    }

    private func test() {
        Task {
            do {
                try await alarms.test()
                guard !alarms.isRefused else { return banners.problem("Le sveglie non sono consentite", "Accendile nelle Impostazioni dell'iPhone.") }
                banners.show("Suona tra 10 secondi", "Blocca l'iPhone per provarla come al mattino.", glyph: .alarms)
            } catch { banners.problem("Non riesco a provarla", (error as? AlarmProblem)?.message) }
        }
    }
}

/// The ringtones, with a sample at every touch.
struct Ringtones: View {
    let chosen: String
    let choose: (String) -> Void
    @State private var player = RingtonePlayer()

    var body: some View {
        ForEach(AlarmSounds.all) { sound in
            Button {
                choose(sound.file)
                Haptics.selection()
                player.toggle(sound.file)
            } label: {
                Row(sound.name, glyph: player.playing == sound.file ? .pause : .play) {
                    if chosen == sound.file { Icon(.check, size: 20).foregroundStyle(Theme.light) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen == sound.file ? .isSelected : [])
        }
        .onDisappear { player.stop() }
    }
}

/// Plays a ringtone for a few seconds.
@MainActor
@Observable
final class RingtonePlayer {
    private(set) var playing: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var lease: AudioSessionOwner.Lease?
    @ObservationIgnored private var end: Task<Void, Never>?

    func toggle(_ file: String) {
        let wasPlaying = playing
        stop()
        guard wasPlaying != file, let url = Bundle.main.url(forResource: file, withExtension: nil) else { return }
        do {
            lease = try AppModel.shared.sound.take(.preview) { [weak self] paused in if paused { self?.stop() } }
            let player = try AVAudioPlayer(contentsOf: url)
            player.play()
            self.player = player
            playing = file
        } catch { return stop() }
        end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        end?.cancel()
        player?.stop()
        player = nil
        playing = nil
        let lease = lease
        self.lease = nil
        AppModel.shared.sound.release(lease)
    }
}

/// The iPhone does not let the app ring.
struct AlarmPermissionCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Icon(.warning).foregroundStyle(Theme.redText)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Le sveglie non possono suonare").type(.strong).foregroundStyle(Theme.text)
                    Text("Apri le impostazioni di YNA Lab e accendi «Sveglie». Quelle che hai qui tornano attive da sole.").type(.secondary).foregroundStyle(Theme.text2)
                }
            }
            .accessibilityElement(children: .combine)
            Button { PhoneSettings.open() } label: { KeyLabel("Apri Impostazioni", .settings) }.buttonStyle(.key(.lit, height: 48))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(live: true, tone: .red)
    }
}
