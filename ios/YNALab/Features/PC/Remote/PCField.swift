import SwiftUI
import UIKit

/// The words go to the PC while they are typed or dictated, with the corrections that the iPhone makes.
struct PCField: View {
    let hand: RemoteHand
    @Binding var isTyping: Bool
    @Environment(Dictation.self) private var dictation
    @Environment(CallCenter.self) private var call
    /// What was in the field before speaking; nil when the microphone is not ours.
    @State private var before: String?

    var body: some View {
        HStack(spacing: 4) {
            KeyField(hand: hand, text: hand.text, isTyping: $isTyping)
            // During a call the microphone is already in use.
            if !call.isActive {
                Button(action: speak) {
                    Icon(.mic, size: 22)
                        .foregroundStyle(before == nil ? Theme.light : Theme.core)
                        .glow(radius: 6, opacity: before == nil ? 0 : 0.4 + 0.6 * dictation.level)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(before == nil ? "Detta" : "Ferma la dettatura")
            }
        }
        .padding(.trailing, -10)
        .fieldFrame(focused: isTyping || before != nil, height: ScreenLayout.rowHeight)
        .onChange(of: dictation.isOn) { _, isOn in if !isOn { before = nil } }
        // A click or a key has moved the cursor of the PC: what is said next begins from there.
        .onChange(of: hand.text) { old, new in if new.isEmpty, !old.isEmpty { stopSpeaking() } }
        .onDisappear(perform: stopSpeaking)
    }

    private func speak() {
        guard before == nil else { return stopSpeaking() }
        guard hand.isReady else { return Haptics.warning() }
        let start = hand.text.isEmpty || hand.text.hasSuffix(" ") ? hand.text : hand.text + " "
        before = start
        dictation.start { hand.write(start + $0) }
    }

    private func stopSpeaking() {
        guard before != nil else { return }
        before = nil
        dictation.stop()
    }
}

/// A text field that also tells what a text field usually keeps for itself: Backspace when it is empty, Enter, and
/// letters typed while Ctrl is lit.
private struct KeyField: UIViewRepresentable {
    let hand: RemoteHand
    let text: String
    @Binding var isTyping: Bool

    func makeCoordinator() -> Coordinator { Coordinator(hand: hand) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.hand = hand
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17), maximumPointSize: 22)
        field.textColor = UIColor(Theme.text)
        field.tintColor = UIColor(Theme.light)
        field.attributedPlaceholder = NSAttributedString(string: "Scrivi o detta sul PC", attributes: [.foregroundColor: UIColor(Theme.text2)])
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 13
        // The iPhone corrects the words, and the PC gets the correction; but a command or a password must not find
        // capitals and typographic quotes that nobody typed.
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.inlinePredictionType = .no
        field.keyboardAppearance = .dark
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.accessibilityLabel = "Scrivi o detta sul PC"
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.typing = { typing in if isTyping != typing { isTyping = typing } }
        if field.text != text { field.text = text }
        if isTyping != field.isFirstResponder {
            // Not while SwiftUI is updating its views.
            Task { @MainActor in
                if isTyping { field.becomeFirstResponder() } else { field.resignFirstResponder() }
            }
        }
    }

    final class Field: UITextField {
        weak var hand: RemoteHand?

        override func deleteBackward() {
            if (text ?? "").isEmpty { hand?.backspace() } else { super.deleteBackward() }
        }

        /// This field has one line and would turn a new line into a space; the PC can take it as it is.
        override func paste(_ sender: Any?) {
            guard let lines = UIPasteboard.general.string, lines.contains(where: \.isNewline) else { return super.paste(sender) }
            hand?.paste(lines)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        let hand: RemoteHand
        var typing: (Bool) -> Void = { _ in }

        init(hand: RemoteHand) { self.hand = hand }

        @objc func changed(_ field: UITextField) { hand.write(field.text ?? "") }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            !(string.count == 1 && hand.combine(string))
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            hand.press("enter")
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) { typing(true) }
        func textFieldDidEndEditing(_ field: UITextField) { typing(false) }
    }
}
