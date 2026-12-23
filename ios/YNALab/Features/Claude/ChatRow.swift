import SwiftUI

extension PCChat {
    var glyph: Glyph {
        if ChatWords.hasPictures(self) { return .image }
        return switch state {
        case .working: .claude
        case .asks: .question
        case .needsApproval: .tap
        case .done: unread ? .check : .pause
        case .closed: .check
        }
    }

    /// The colour of the icon and of the second line: light for something to see, violet when Claude waits for the user.
    var tint: Color {
        if ChatWords.hasPictures(self) { return Theme.light }
        if state.needsUser { return Theme.violetText }
        return unread ? Theme.light : Theme.text2
    }
}

extension ChatNotice.Kind {
    var glyph: Glyph {
        switch self {
        case .images: .image
        case .question: .question
        case .approval: .tap
        case .failed: .warning
        case .done: .check
        }
    }
}

/// One of Claude's chats on the PC, in the list of the Claude tab and in the one of a call.
struct ChatRow: View {
    let chat: PCChat

    /// Where the words begin.
    static let inset: CGFloat = 38

    var body: some View {
        // The times grow old while the page is open.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let now = Now.date
            HStack(alignment: .top, spacing: 15) {
                Icon(chat.glyph, size: 23).foregroundStyle(iconColor).padding(.top, 1)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        Text(chat.title).type(.strong).foregroundStyle(Theme.text).lineLimit(1)
                        if chat.unread { Lamp() }
                    }
                    Text(ChatWords.state(chat, now: now)).type(.secondary).foregroundStyle(chat.tint).lineLimit(1)
                        .contentTransition(.numericText())
                    if let question = ChatWords.question(chat) {
                        Text("«\(question)»").type(.secondary).foregroundStyle(Theme.text).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if ChatWords.hasPictures(chat) { ChatThumbs(chat: chat.id, images: chat.thumbnails) }
                Text(ChatWords.short(chat.updatedAt, now: now)).type(.note).foregroundStyle(Theme.text2).lineLimit(1).fixedSize()
                    .padding(.top, 3)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(ChatWords.spoken(chat, now: now))
        }
    }

    private var iconColor: Color {
        chat.tint == Theme.text2 ? (chat.state == .working ? Theme.light : Theme.text3) : chat.tint
    }
}

/// Under a row, to the edge of the screen; a light runs along it while Claude works.
struct ChatRowLine: View {
    let isWorking: Bool

    var body: some View {
        Hairline()
            .overlay { if isWorking { RunningLight() } }
            .padding(.leading, ChatRow.inset)
            .padding(.trailing, -Theme.margin)
    }
}

/// Up to three pictures one behind the other.
struct ChatThumbs: View {
    let chat: String
    let images: [String]

    var body: some View {
        let shown = Array(images.prefix(3).enumerated())
        ZStack(alignment: .leading) {
            ForEach(shown.reversed(), id: \.element) { place, image in
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                ChatPicture(chat: chat, image: image, width: 240)
                    .frame(width: 72, height: 46 - CGFloat(place) * 7)
                    .overlay { Theme.night.opacity(Double(place) * 0.3) }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(place == 0 ? Theme.liveEdge : Theme.keyEdge.opacity(0.7), lineWidth: 1) }
                    .background { shape.fill(Theme.night).padding(-1.5) }
                    .offset(x: CGFloat(place) * 9.5)
            }
        }
        .padding(.trailing, CGFloat(max(0, shown.count - 1)) * 9.5)
        .accessibilityHidden(true)
    }
}
