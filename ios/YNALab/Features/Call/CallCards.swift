import SwiftData
import SwiftUI

/// What can stand between Claude's words and the keys, one thing at a time, the most urgent first.
enum CallCard: Equatable {
    case approval(CallScene.Approval)
    /// The call cannot go on alone; the text says why.
    case lost(String)
    case chat(CallScene.ChatCard)
    /// What Claude can see of the iPhone.
    case phone
    /// The day, in the morning call.
    case day

    init?(_ scene: CallScene, kind: CallKind) {
        if let approval = scene.approval {
            self = .approval(approval)
        } else if case .lost(let text) = scene.state {
            self = .lost(text)
        } else if let card = scene.card {
            self = .chat(card)
        } else if kind == .phone {
            self = .phone
        } else if kind == .briefing, scene.state != .connecting {
            self = .day
        } else {
            return nil
        }
    }

    /// Changes when another card takes the place, not when the same one changes.
    var id: String {
        switch self {
        case .approval(let approval): approval.id
        case .lost: "lost"
        case .chat(let card): card.chat
        case .phone: "phone"
        case .day: "day"
        }
    }

    /// The face leaves room for what must be decided.
    func radius(for kind: CallKind) -> CGFloat {
        switch self {
        case .approval: 49
        case .chat, .lost: 64
        case .phone, .day: kind == .pc ? 64 : 92
        }
    }

    var speech: CGFloat {
        switch self {
        case .approval: 19
        case .chat, .lost: 20
        case .phone, .day: 21
        }
    }

    /// From the card to the keys.
    var gap: CGFloat {
        switch self {
        case .approval, .lost: 12
        case .chat: 14
        case .phone, .day: 18
        }
    }

    /// A first guess, until the card has been measured.
    var usualHeight: CGFloat {
        switch self {
        case .approval(let approval): approval.outcome == nil ? 170 : 50
        case .lost: 128
        case .chat: 118
        case .phone: 162
        case .day: 150
        }
    }
}

/// A chat Claude has just read, with its pictures to look at.
struct ChatCardView: View {
    let card: CallScene.ChatCard
    @Environment(CallCenter.self) private var call
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Router.self) private var router
    @Environment(Connection.self) private var connection
    @State private var pictures: [ChatImage] = []
    @State private var selection: String?

    var body: some View {
        let chat = inbox.chats.first { $0.id == card.chat }
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                HStack(spacing: 9) {
                    Icon(card.images.isEmpty ? .chats : .image, size: 20).foregroundStyle(Theme.light)
                    Text(CallWords.chatTitle(chat?.title)).type(.key).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 8)
                    HStack(spacing: 3) {
                        Text("Apri").type(.key)
                        Icon(.next, size: 14)
                    }
                    .foregroundStyle(Theme.light)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(CallWords.chatTitle(chat?.title))
            .accessibilityHint("Apre la chat, la chiamata continua")
            if !card.images.isEmpty {
                HStack(spacing: 8) { ForEach(card.images.prefix(3), id: \.self, content: picture) }
                    .padding(.bottom, 12)
            } else if let words = chat?.lastClaude, !words.isEmpty {
                Text(words).type(.note).foregroundStyle(Theme.text2).lineLimit(2).padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 14)
        .panel()
        .task(id: card) { await loadSizes() }
        .fullScreenCover(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            PictureViewer(chat: card.chat, images: images, selection: $selection)
        }
    }

    private func picture(_ id: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        let others = card.images.count - 3
        return Button { selection = id } label: {
            Color.clear
                .frame(height: 66)
                .overlay { ChatPicture(chat: card.chat, image: id, width: 480) }
                .overlay {
                    if others > 0, id == card.images[2] {
                        ZStack {
                            Theme.night.opacity(0.62)
                            Text("+\(others)").type(.heading).foregroundStyle(.white)
                        }
                    }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Theme.keyEdge, lineWidth: 1) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Immagine \((card.images.firstIndex(of: id) ?? 0) + 1) di \(card.images.count)")
    }

    private func open() {
        router.open(.chat(card.chat))
        call.isExpanded = false
    }

    /// The call says only which pictures; the chat knows how large they are.
    private var images: [ChatImage] {
        card.images.map { id in pictures.first { $0.id == id } ?? ChatImage(id: id, width: 1600, height: 1000, caption: nil) }
    }

    private func loadSizes() async {
        guard !card.images.isEmpty, let page = try? await connection.client.messages(chat: card.chat, limit: 20) else { return }
        pictures = page.messages.flatMap(\.images)
    }
}

/// The call stopped and needs the user: why, what is safe, one key.
struct LostCard: View {
    let text: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                Icon(.warning, size: 23).foregroundStyle(Theme.redText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text).type(.strong).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Quello che vi siete detti è ancora qui.").type(.note).foregroundStyle(Theme.text2)
                }
            }
            .accessibilityElement(children: .combine)
            Button(action: retry) { KeyLabel("Riprova", .refresh) }.buttonStyle(.key(.lit, height: 48))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(live: true, tone: .red)
    }
}

/// The first things of the day, beside what Claude is saying in the morning call.
struct DayCard: View {
    @Query private var items: [AgendaItem]

    init() {
        let start = Calendar.current.startOfDay(for: Now.date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
        _items = Query(filter: #Predicate<AgendaItem> { $0.start >= start && $0.start < end && !$0.done }, sort: \.start)
    }

    var body: some View {
        let next = items.filter { $0.end > Now.date }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Icon(.agenda, size: 20).foregroundStyle(Theme.light)
                Text("La tua giornata").type(.key).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if next.count > 3 { Text(next.count == 4 ? "e un altro" : "e altri \(next.count - 3)").type(.note).foregroundStyle(Theme.text2) }
            }
            .frame(minHeight: 40)
            if next.isEmpty {
                Text("Niente in agenda per oggi.").type(.secondary).foregroundStyle(Theme.text2)
            }
            ForEach(next.prefix(3)) { item in
                HStack(spacing: 12) {
                    Text(item.start.formatted(Date.VerbatimFormatStyle.clock)).type(.key).foregroundStyle(Theme.light)
                    Text(item.title).type(.secondary).foregroundStyle(Theme.text).lineLimit(1)
                    if item.priority { Icon(.flag, size: 14).foregroundStyle(Theme.light).accessibilityLabel("importante") }
                }
                .frame(minHeight: 28)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}

private extension Date.VerbatimFormatStyle {
    /// 09:41, always with two digits.
    static let clock = Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                timeZone: .current, calendar: .current)
}
