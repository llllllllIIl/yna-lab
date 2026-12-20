import SwiftUI

/// "Riordina": photos and videos one at a time, swipe left to delete, right to keep.
struct PhotosView: View {
    @State private var model = PhotoSwipeModel()
    @State private var drag: CGSize = .zero
    @State private var confirmEmpty = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            NeonTitle(title: "Riordina", subtitle: model.state == .ready ? "\(model.deck.remaining) da vedere" : nil) {
                HStack(spacing: 18) {
                    Button("Annulla ultima") { Task { await model.undo() } }
                        .disabled(!model.deck.canUndo)
                        .opacity(model.deck.canUndo ? 1 : 0.4)
                    Button("Cestino (\(model.deck.trash.count))") { confirmEmpty = true }
                        .disabled(model.deck.trash.isEmpty)
                        .opacity(model.deck.trash.isEmpty ? 0.4 : 1)
                }
                .font(.body)
            }
            content
                .padding(.horizontal, 16)
                .padding(.top, 10)
        }
        .task { if model.state == .idle { await model.load() } }
        .confirmationDialog("Eliminare \(model.deck.trash.count) elementi?", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                Task { message = await model.emptyTrash() ? "Eliminati: restano 30 giorni in «Eliminati di recente»." : nil }
            }
        } message: {
            Text("iPhone ti chiederà di confermare. Potrai recuperarli per 30 giorni da «Eliminati di recente».")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .idle:
            ProgressView().tint(Theme.neon).frame(maxHeight: .infinity)
        case .denied:
            hint("Consenti l'accesso a Foto in Impostazioni → YNA Lab → Foto.", icon: "photo.on.rectangle.angled")
        case .empty:
            hint(message ?? "Hai visto tutto. Ottimo lavoro!", icon: "checkmark.seal")
        case .ready:
            VStack(spacing: 18) {
                deck
                HStack(spacing: 46) {
                    roundButton("xmark", color: Theme.danger) { Task { await fling(.delete) } }
                    roundButton("checkmark", color: Theme.neon) { Task { await fling(.keep) } }
                }
                Text("← elimina · tieni →").font(.footnote).foregroundStyle(Theme.secondaryText)
                if let message { Text(message).font(.footnote).foregroundStyle(Theme.neon) }
            }
            .padding(.bottom, 12)
        }
    }

    private var deck: some View {
        ZStack {
            if let next = model.nextImage {
                card(next, isVideo: false, date: nil)
                    .scaleEffect(0.94).offset(y: 16).opacity(0.5)
            }
            if let image = model.currentImage {
                card(image, isVideo: model.currentIsVideo, date: model.currentDate)
                    .overlay(alignment: .topTrailing) { stamp("ELIMINA", Theme.danger, angle: 12).opacity(Double(max(0, -drag.width) / 120)) }
                    .overlay(alignment: .topLeading) { stamp("TIENI", Theme.neon, angle: -12).opacity(Double(max(0, drag.width) / 120)) }
                    .offset(drag)
                    .rotationEffect(.degrees(Double(drag.width / 18)))
                    .gesture(DragGesture()
                        .onChanged { drag = $0.translation }
                        .onEnded { v in
                            if v.translation.width < -110 { Task { await fling(.delete) } }
                            else if v.translation.width > 110 { Task { await fling(.keep) } }
                            else { withAnimation(Theme.spring) { drag = .zero } }
                        })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// The card takes the space it is given; the photo sits inside it whole (aspect-fit), never larger.
    /// A fill-scaled image here used to push the layout out and look wildly zoomed.
    private func card(_ image: UIImage, isVideo: Bool, date: Date?) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Theme.cell)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.neon.opacity(0.5), lineWidth: 1))
            .shadow(color: Theme.primary.opacity(0.35), radius: 20)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 6) {
                    if isVideo {
                        Image(systemName: "video.fill")
                        Text(Duration.seconds(model.currentDuration).formatted(.time(pattern: .minuteSecond)))
                    }
                    if let date { Text(date.formatted(date: .long, time: .omitted)) }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.55)))
                .padding(12)
            }
    }

    private func stamp(_ text: String, _ color: Color, angle: Double) -> some View {
        Text(text)
            .font(.title2.weight(.heavy))
            .foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color, lineWidth: 3))
            .neonGlow(color)
            .rotationEffect(.degrees(angle))
            .padding(24)
    }

    private func roundButton(_ icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title.weight(.bold))
                .foregroundStyle(color)
                .frame(width: 66, height: 66)
                .overlay(Circle().strokeBorder(color, lineWidth: 2))
                .shadow(color: color.opacity(0.7), radius: 12)
        }
        .buttonStyle(.pressable)
    }

    private func hint(_ text: String, icon: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.neon).neonGlow()
            Text(text).multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxHeight: .infinity)
        .padding(30)
    }

    private func fling(_ choice: SwipeDeck.Choice) async {
        Theme.tap()
        withAnimation(.easeIn(duration: 0.2)) { drag = CGSize(width: choice == .delete ? -600 : 600, height: 40) }
        try? await Task.sleep(for: .milliseconds(200))
        await model.swipe(choice)
        drag = .zero
    }
}
