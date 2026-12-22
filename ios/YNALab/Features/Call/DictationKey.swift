import SwiftUI

/// The microphone beside a text field: what the user says is added to it.
struct DictationKey: View {
    @Binding var text: String
    @Environment(Dictation.self) private var dictation
    @State private var before = ""

    init(_ text: Binding<String>) { _text = text }

    var body: some View {
        IconKey(.mic, dictation.isOn ? "Ferma la dettatura" : "Detta", kind: dictation.isOn ? .lit : .normal) {
            if dictation.isOn { return dictation.stop() }
            before = text.isEmpty ? "" : text + " "
            dictation.start { text = before + $0 }
        }
    }
}
