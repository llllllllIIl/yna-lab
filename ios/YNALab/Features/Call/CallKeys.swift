import SwiftUI

/// The four keys at the bottom of a call. They never move.
struct CallKeys: View {
    static let height: CGFloat = 58

    let isMuted: Bool
    let mute: () -> Void
    let write: () -> Void
    let chats: () -> Void
    let hangUp: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button(action: mute) { label(isMuted ? "Riattiva" : "Muto", isMuted ? .micOff : .mic) }
                .buttonStyle(.key(isMuted ? .lit : .normal, height: Self.height))
                .accessibilityLabel(isMuted ? "Riattiva il microfono" : "Spegni il microfono")
            Button(action: write) { label("Tastiera", .keyboard) }
                .buttonStyle(.key(.normal, height: Self.height))
                .accessibilityLabel("Scrivi a Claude")
            Button(action: chats) { label("Chat", .chats) }
                .buttonStyle(.key(.normal, height: Self.height))
                .accessibilityLabel("Chat sul PC")
            Button(action: hangUp) {
                VStack(spacing: 1) {
                    Icon(.hangup, size: 27)
                    Text("Riattacca").type(.callKey).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(width: 100)
            }
            .buttonStyle(.key(.red, height: Self.height))
        }
        .accessibilityShowsLargeContentViewer()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func label(_ title: String, _ glyph: Glyph) -> some View {
        StackedKeyLabel(title, glyph, role: .callKey, tint: nil)
    }
}

/// Writing instead of speaking: the field takes the place of the keys.
struct CallField: View {
    static let height: CGFloat = 50

    @Binding var text: String
    let send: () -> Void
    let close: () -> Void
    @FocusState private var isFocused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button(action: close) { Icon(.keyboard, size: 23).frame(width: 50, height: Self.height) }
                .buttonStyle(.key(.chosen))
                .accessibilityLabel("Torna ai tasti")
            HStack(alignment: .bottom, spacing: 4) {
                TextField(text: $text, prompt: .prompt("Scrivi a Claude"), axis: .vertical) { Text("Messaggio per Claude") }
                    .lineLimit(1...3)
                    .submitLabel(.send)
                    .focused($isFocused)
                    .accessibilityLabel("Messaggio per Claude")
                    .padding(.vertical, 13)
                sendKey
            }
            .padding(.trailing, -10)
            .fieldFrame(focused: isFocused, height: Self.height)
        }
        .onAppear { isFocused = true }
        .onChange(of: text) { _, new in
            // In a field that grows, Return writes a new line: here it sends, as in a chat.
            guard new.hasSuffix("\n") else { return }
            text = String(new.dropLast())
            if !isEmpty { send() }
        }
        .onChange(of: isFocused) { _, focused in if !focused { close() } }
    }

    private var sendKey: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button(action: send) {
            Icon(.send, size: 19)
                .foregroundStyle(isEmpty ? Theme.text3 : Theme.ink)
                .frame(width: 36, height: 36)
                .background {
                    shape.fill(LinearGradient(colors: isEmpty ? [Color(hex: 0x071230), Color(hex: 0x071230)] : [Color(hex: 0x43BEFF), Color(hex: 0x1488FF)],
                                              startPoint: .top, endPoint: .bottom))
                }
                .overlay { shape.strokeBorder(isEmpty ? Color(hex: 0x1A3365) : Color(hex: 0xA6E1FF), lineWidth: 1) }
                .frame(width: 44, height: Self.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isEmpty)
        .accessibilityLabel("Invia")
    }
}

/// What the call is, how it is going and since when.
struct CallHeader: View {
    static let height: CGFloat = 44

    let kind: CallKind
    let scene: CallScene
    let reduce: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            IconKey(.down, "Riduci la chiamata", action: reduce)
            VStack(alignment: .leading, spacing: 0) {
                Text(CallWords.title(kind)).type(.subheading).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(CallWords.state(scene)).type(.note).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.15), value: scene.state)
            }
            Spacer(minLength: 6)
            CallClock(start: scene.startedAt).type(.numeral(24)).foregroundStyle(Theme.light)
        }
        .frame(height: Self.height)
    }
}

/// The length of the call, second by second.
struct CallClock: View {
    let start: Date?
    /// Written before the time when there is one.
    var prefix = ""

    var body: some View {
        if let start {
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: start.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)), by: 1)) { _ in
                Text(prefix + CallWords.clock(from: start, to: Now.date))
                    .lineLimit(1)
                    .accessibilityLabel(CallWords.spokenClock(from: start, to: Now.date))
            }
        }
    }
}
