import SwiftUI

/// Claude's question with its options, or with one picture for each option, and the key that answers.
struct QuestionView: View {
    let chat: String
    @Binding var answer: ChatAnswer
    let images: [ChatImage]
    /// The large picture above follows the choice.
    @Binding var picture: String?
    let way: ReplyWay
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(answer.question.items.enumerated()), id: \.offset) { place, item in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 14) {
                        AttentionMark(tone: .violet)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.text).type(.question).foregroundStyle(Theme.text)
                            Text(hint(item)).type(.secondary).foregroundStyle(Theme.text2)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    if let pictures { thumbs(item, pictures) } else { options(item, place) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Button(action: send) { KeyLabel(title) }
                    .buttonStyle(.key(.lit))
                    .disabled(!answer.isComplete)
                    .accessibilityIdentifier("send-answer")
                if way == .screen {
                    Text("Questa domanda aspetta sul PC: te la apro lì e tocchi la risposta sullo schermo.").type(.note).foregroundStyle(Theme.text2)
                }
            }
        }
        .onAppear { if LaunchOptions.step == "chosen", let first = answer.question.items.first?.options.first { choose(first.label, 0) } }
    }

    private var pictures: [ChatImage]? { answer.question.pictures(from: images) }

    private var title: String {
        guard answer.isComplete else { return pictures == nil ? "Scegli una risposta" : "Scegli un'immagine" }
        if way == .screen { return "Rispondi sul PC" }
        return answer.question.items.count == 1 ? "Rispondi «\(answer.text)»" : "Rispondi"
    }

    private func hint(_ item: ChatQuestion.Item) -> String {
        if pictures != nil { return "Tocca un'immagine" }
        return item.multi ? "Puoi sceglierne più di una" : "Tocca una risposta"
    }

    private func choose(_ label: String, _ place: Int) {
        Haptics.selection()
        answer.choose(label, in: place)
    }

    private func thumbs(_ item: ChatQuestion.Item, _ pictures: [ChatImage]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(zip(item.options, pictures)), id: \.1.id) { option, image in
                let isOn = answer.isChosen(option.label, in: 0)
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                Button {
                    choose(option.label, 0)
                    picture = image.id
                } label: {
                    VStack(spacing: 6) {
                        Color.clear.aspectRatio(111 / 64, contentMode: .fit)
                            .overlay { ChatPicture(chat: chat, image: image.id, width: 480) }
                            .clipShape(shape)
                            .overlay { shape.strokeBorder(isOn ? Color(hex: 0x8FD8FF) : Theme.keyEdge, lineWidth: isOn ? 2.5 : 1) }
                            .glow(radius: 6, opacity: isOn ? 0.7 : 0)
                        Text(option.label).type(.key).foregroundStyle(isOn ? Theme.text : Theme.text2).lineLimit(2).minimumScaleFactor(0.85)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([option.label, option.detail].compactMap(\.self).joined(separator: ", "))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func options(_ item: ChatQuestion.Item, _ place: Int) -> some View {
        VStack(spacing: 8) {
            ForEach(item.options, id: \.label) { option in
                let isOn = answer.isChosen(option.label, in: place)
                Button { choose(option.label, place) } label: {
                    HStack(spacing: 12) {
                        AttentionMark().frame(height: 26).opacity(isOn ? 1 : 0)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.label).type(.strong)
                            if let detail = option.detail, !detail.isEmpty { Text(detail).type(.note).foregroundStyle(isOn ? Theme.textOnLight : Theme.text2) }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if item.multi, isOn { Icon(.check, size: 18).foregroundStyle(Theme.light) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.key(isOn ? .chosen : .normal))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Claude stopped before doing something: only the PC can say yes.
struct PermissionView: View {
    let text: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                AttentionMark(tone: .violet)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Aspetta il tuo permesso").type(.question).foregroundStyle(Theme.text)
                    Text(text).type(.secondary).foregroundStyle(Theme.text2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Button(action: open) { KeyLabel("Rispondi sul PC", .pc) }.buttonStyle(.key(.lit))
            Text("Il permesso si dà solo dove Claude lo chiede: ti apro la chat sullo schermo del PC.").type(.note).foregroundStyle(Theme.text2)
        }
    }
}
