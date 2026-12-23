import SwiftUI

/// One message, as it is written: the user's on the right, Claude's on the whole width with its pictures.
struct MessageView: View {
    let chat: String
    let message: ChatMessage
    /// The picture in front, shared with the question below.
    @Binding var picture: String?
    var pick: ((ChatImage) -> Void)?

    var body: some View {
        switch message.role {
        case .user: UserBubble(text: message.text).contextMenu { copy }
        case .note:
            VStack(alignment: .leading, spacing: 4) {
                Text("Da un'altra chat").type(.note).foregroundStyle(Theme.text3)
                Text(message.text).type(.secondary).foregroundStyle(Theme.text2).lineLimit(6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contextMenu { copy }
        case .claude:
            VStack(alignment: .leading, spacing: 12) {
                if let work = message.work {
                    HStack(spacing: 9) {
                        Icon(.check, size: 16)
                        Text(ChatWords.work(work, images: message.images.count)).type(.note)
                    }
                    .foregroundStyle(Theme.text2)
                    .accessibilityElement(children: .combine)
                }
                if !message.text.isEmpty { ChatBody(text: ChatTexts.text(of: message)).contextMenu { copy } }
                if !message.images.isEmpty { ChatGallery(chat: chat, images: message.images, front: $picture, pick: pick) }
            }
        }
    }

    private var copy: some View { Button("Copia") { UIPasteboard.general.string = message.text } }
}

struct UserBubble: View {
    let text: String
    @State private var isWhole = false

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 13, bottomTrailingRadius: 4, topTrailingRadius: 13, style: .continuous)
        let isLong = text.count > 700 && !isWhole
        VStack(alignment: .leading, spacing: 4) {
            Text(isLong ? String(text.prefix(500)) + "…" : text).type(.body).foregroundStyle(Theme.text)
            if isLong {
                Button { isWhole = true } label: { Text("Mostra tutto").type(.key).foregroundStyle(Theme.light).frame(minHeight: 36) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .background { shape.fill(Color(hex: 0x0F2F74)) }
        .overlay { shape.strokeBorder(Color(hex: 0x2A5CB8), lineWidth: 1) }
        .contentShape(shape)
        .frame(maxWidth: 300, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// An answer on its way, with its true fate.
struct OutgoingBubble: View {
    let reply: OutgoingReply
    let again: () -> Void
    let discard: () -> Void
    let openCopy: (String) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            UserBubble(text: reply.text).opacity(reply.problem == nil && reply.state != .sending ? 1 : 0.7)
            HStack(spacing: 7) {
                if reply.problem != nil { Icon(.warning, size: 15) }
                Text(words).type(.note).multilineTextAlignment(.trailing)
            }
            .foregroundStyle(reply.problem == nil ? Theme.text2 : Theme.redText)
            if reply.problem != nil {
                HStack(spacing: 8) {
                    Button(action: discard) { Text("Togli").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
                    Button(action: again) { Text("Riprova").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
                }
            } else if let copy = reply.copy {
                Button { openCopy(copy) } label: { Text("Apri la copia").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var words: String {
        if let problem = reply.problem { return problem }
        return switch reply.state {
        case .sending: "Invio…"
        case .sent: "Inviata"
        case .answered: "Claude ha risposto in una copia della chat"
        case .delivered, .working: reply.copy == nil ? "Arrivata, Claude la legge" : "Claude continua in una copia della chat"
        case .unsent, .failed, .uncertain: ""
        }
    }
}

/// The pictures of a message: one large, the others one swipe away.
struct ChatGallery: View {
    let chat: String
    let images: [ChatImage]
    @Binding var front: String?
    /// Chooses the picture in front as the answer.
    var pick: ((ChatImage) -> Void)?
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Banners.self) private var banners
    @State private var place: String?
    @State private var viewed: String?
    @State private var isSaving = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(images) { image in
                        Button { viewed = image.id } label: {
                            ChatPicture(chat: chat, image: image.id, width: 1200, contentMode: abs(image.aspect - aspect) < 0.08 ? .fill : .fit)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name(image))
                        .accessibilityHint("Apre l'immagine")
                        .accessibilityIdentifier("chat-picture")
                        .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $place)
            .aspectRatio(aspect, contentMode: .fit)
            .background(Theme.deep)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Theme.liveEdge, lineWidth: 1.4) }
            .overlay(alignment: .topTrailing) { keys }
            .overlay(alignment: .bottomLeading) { if images.count > 1 { Tag(caption).padding(9) } }
            .shadow(color: Color(hex: 0x1278FF, opacity: 0.25), radius: 12)
            if images.count > 1, let pick, let image = images.first(where: { $0.id == current }) {
                Button { pick(image) } label: { KeyLabel("Scelgo questa", .check) }.buttonStyle(.key(.normal, height: 44)).accessibilityIdentifier("pick-picture")
            }
        }
        .onAppear { place = front.flatMap { id in images.contains { $0.id == id } ? id : nil } ?? images.first?.id }
        .onChange(of: place) { _, new in if let new, new != front { front = new; Haptics.selection() } }
        .onChange(of: front) { _, new in
            if let new, new != place, images.contains(where: { $0.id == new }) { withAnimation(Theme.Motion.segment) { place = new } }
        }
        .fullScreenCover(isPresented: Binding(get: { viewed != nil }, set: { if !$0 { viewed = nil } })) {
            PictureViewer(chat: chat, images: images, selection: $viewed)
        }
        .task { if LaunchOptions.step == "viewer" { try? await Task.sleep(for: .seconds(1.5)); viewed = images.first?.id } }
    }

    private var current: String { place ?? images.first?.id ?? "" }

    /// The shape of the first one, without extremes: the others are compared inside the same frame.
    private var aspect: Double { min(2.2, max(0.8, images.first?.aspect ?? 1.6)) }

    private var caption: String {
        let number = (images.firstIndex { $0.id == current } ?? 0) + 1
        let name = images.first { $0.id == current }?.caption ?? ""
        return name.isEmpty ? "\(number) di \(images.count)" : "\(name), \(number) di \(images.count)"
    }

    private func name(_ image: ChatImage) -> String {
        image.caption ?? "Immagine \((images.firstIndex(of: image) ?? 0) + 1) di \(images.count)"
    }

    private var keys: some View {
        HStack(spacing: 7) {
            pictureKey(.download, "Salva nelle Foto") {
                guard !isSaving else { return }
                isSaving = true
                Task {
                    await PictureSaver.save(chat: chat, image: current, from: inbox.pictures, tell: banners)
                    isSaving = false
                }
            }
            pictureKey(.expand, "Ingrandisci") { viewed = current }
        }
        .padding(9)
    }

    private func pictureKey(_ glyph: Glyph, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(glyph, size: 21).foregroundStyle(Theme.light)
                .frame(width: 44, height: 44)
                .background { RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous).fill(Color(hex: 0x040C24, opacity: 0.82)) }
                .overlay { RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous).strokeBorder(Theme.keyEdge.opacity(0.6), lineWidth: 1) }
        }
        .buttonStyle(HeroPress())
        .accessibilityLabel(name)
    }
}
