import SwiftUI

extension ReplyWay {
    var title: String {
        switch self {
        case .resume: "Nella chat"
        case .note: "Con una nota"
        case .copy: "In una copia"
        case .screen: "Dallo schermo del PC"
        case .unknown: ""
        }
    }

    var meaning: String {
        switch self {
        case .resume: "La chat è chiusa sul PC: Claude la riprende da qui."
        case .note: "La chat resta aperta sul PC e Claude legge la tua nota appena può."
        case .copy: "Claude continua in una copia: la chat aperta sul PC non cambia."
        case .screen: "Ti apro la chat sul PC e scrivi da lì."
        case .unknown: ""
        }
    }

    var glyph: Glyph {
        switch self {
        case .resume, .unknown: .chats
        case .note: .pencil
        case .copy: .copy
        case .screen: .pc
        }
    }
}

/// Where the user writes to Claude, by hand or by voice.
struct ReplyBar: View {
    @Bindable var talk: ChatTalk
    let open: () -> Void
    @State private var choosesWay = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if talk.way == .screen {
                // A question or a permission has its own key above.
                if let ways = talk.chat?.reply, ways.contains(.copy) {
                    Button { talk.chosenWay = .copy; isFocused = true } label: { KeyLabel("Scrivi in una copia della chat", .copy) }.buttonStyle(.key)
                }
            } else {
                if let explanation { explanation }
                field
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background { LinearGradient(colors: [Theme.night.opacity(0), Theme.night.opacity(0.94), Theme.night], startPoint: .top, endPoint: .bottom).padding(.top, -14).ignoresSafeArea() }
        .animation(.easeOut(duration: 0.18), value: isExplained)
        .sheet(isPresented: $choosesWay) { WaySheet(talk: talk, open: open) }
        .onAppear {
            switch LaunchOptions.step {
            case "typing": talk.draft = "Vai con la seconda, ma togli la piscina e aggiungi due alberi sul lato della strada."
            case "ways": choosesWay = true
            default: break
            }
        }
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(text: $talk.draft, prompt: .prompt(talk.chat?.state == .asks ? "Scrivi un'altra risposta" : "Scrivi a Claude"), axis: .vertical) { Text("Risposta") }
                .lineLimit(1...5)
                .focused($isFocused)
                .padding(.vertical, 13)
                .accessibilityIdentifier("reply-field")
            DictationKey($talk.draft).padding(.bottom, 3)
            IconKey(.send, "Invia", kind: canSend ? .lit : .normal) { talk.send(talk.draft) }
                .disabled(!canSend)
                .padding(.bottom, 3)
                .accessibilityIdentifier("send-reply")
        }
        .padding(.trailing, -11)
        .fieldFrame(focused: isFocused, error: isTooLong)
    }

    private var isEmpty: Bool { talk.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var limit: Int { OutgoingReply.limit(talk.way) }
    private var isTooLong: Bool { talk.draft.count > limit }
    private var canSend: Bool { !isEmpty && !isTooLong }
    private var isExplained: Bool { isTooLong || (talk.way != .resume && (isFocused || !isEmpty)) }

    /// How the answer travels, only when it is not the usual way.
    private var explanation: AnyView? {
        guard isExplained else { return nil }
        if isTooLong {
            return AnyView(Text("È troppo lunga: \(talk.draft.count.formatted()) lettere, al massimo \(limit.formatted()).").type(.note).foregroundStyle(Theme.redText))
        }
        return AnyView(HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(talk.way.meaning).type(.note).foregroundStyle(Theme.text2)
            Spacer(minLength: 0)
            if (talk.chat?.reply.count ?? 0) > 1 {
                Button { choosesWay = true } label: { Text("Cambia").type(.key).foregroundStyle(Theme.light).frame(minHeight: 32).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            }
        })
    }
}

/// The ways an answer can take, in plain words.
private struct WaySheet: View {
    let talk: ChatTalk
    let open: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage("Come rispondi") {
            RowGroup {
                ForEach((talk.chat?.reply ?? []).filter { $0 != .unknown }, id: \.self) { way in
                    Button {
                        dismiss()
                        if way == .screen { open() } else { talk.chosenWay = way }
                    } label: {
                        Row(way.title, glyph: way.glyph, detail: way.meaning) {
                            if way == talk.way { Icon(.check, size: 20).foregroundStyle(Theme.light) }
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(way == talk.way ? .isSelected : [])
                }
            }
        }
    }
}
