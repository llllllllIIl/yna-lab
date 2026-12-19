import AVFoundation
import SwiftUI

/// Choose Claude's voice among the Italian voices installed on the iPhone.
struct VoicePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("claudeVoice") private var chosen = ""
    @State private var speaker = Speaker()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    NeonGroup {
                        ForEach(Array(Speaker.italianVoices.enumerated()), id: \.element.identifier) { index, voice in
                            Button {
                                chosen = voice.identifier
                                speaker.stopSpeaking()
                                speaker.speak("Ciao, sono Claude. Ti sento bene?") {}
                            } label: {
                                NeonRow(title: "\(voice.name) · \(Speaker.qualityName(voice))", first: index == 0) {
                                    if isChosen(voice) { Image(systemName: "checkmark").foregroundStyle(Theme.neon) }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    Text("Le voci migliori sono «Premium» e «Migliorata». Se non le vedi, scaricale gratis in Impostazioni → Accessibilità → Contenuti letti → Voci → Italiano (per esempio Federica o Luca), poi torna qui.")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 32).padding(.top, 10)
                }
            }
            .background(Theme.background)
            .navigationTitle("Voce di Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } } }
        }
    }

    private func isChosen(_ voice: AVSpeechSynthesisVoice) -> Bool {
        chosen.isEmpty ? voice.identifier == Speaker.italianVoices.first?.identifier : voice.identifier == chosen
    }
}
