import Photos
import SwiftUI

/// Pictures of a chat on the whole screen: enlarged with two fingers, side by side with a swipe, put away by pulling down.
struct PictureViewer: View {
    let chat: String
    let images: [ChatImage]
    @Binding var selection: String?
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Banners.self) private var banners
    @State private var current: String
    @State private var showsKeys = true
    @State private var pull = CGSize.zero
    @State private var isSaving = false
    @State private var isPreparing = false
    @State private var shared: SharedPicture?

    init(chat: String, images: [ChatImage], selection: Binding<String?>) {
        self.chat = chat
        self.images = images
        _selection = selection
        _current = State(initialValue: selection.wrappedValue ?? images.first?.id ?? "")
    }

    var body: some View {
        ZStack {
            Theme.night.opacity(max(0.2, 1 - Double(pull.height) / 420)).ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(images) { image in
                    ViewerPage(chat: chat, image: image, onPull: pulled) { showsKeys.toggle() }.tag(image.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .scaleEffect(max(0.6, 1 - pull.height / 1400))
            .offset(pull)
            .ignoresSafeArea()
            VStack {
                keys
                Spacer()
                words
            }
            .opacity(showsKeys && pull == .zero ? 1 : 0)
            .animation(.easeOut(duration: 0.18), value: showsKeys)
            BannerView()
        }
        .presentationBackground(.clear)
        .statusBarHidden(!showsKeys)
        .accessibilityAction(.escape) { selection = nil }
        .sheet(item: $shared) { SharePage(file: $0.url).presentationDetents([.medium, .large]) }
    }

    private var keys: some View {
        HStack(spacing: 10) {
            IconKey(.close, "Chiudi") { selection = nil }.accessibilityIdentifier("close-picture")
            Spacer()
            Button(action: save) { Icon(.download, size: 22).foregroundStyle(Theme.light).frame(width: 44, height: 44) }
                .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon, isBusy: isSaving))
                .accessibilityLabel("Salva nelle Foto")
            Button(action: share) { Icon(.share, size: 22).foregroundStyle(Theme.light).frame(width: 44, height: 44) }
                .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon, isBusy: isPreparing))
                .accessibilityLabel("Condividi")
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 4)
    }

    private var words: some View {
        VStack(spacing: 2) {
            if let caption = image?.caption, !caption.isEmpty { Text(caption).type(.strong).foregroundStyle(Theme.text).lineLimit(3) }
            if images.count > 1 {
                Text("\((images.firstIndex { $0.id == current } ?? 0) + 1) di \(images.count)").type(.note).foregroundStyle(Theme.text2)
                    .contentTransition(.numericText())
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background { if image?.caption != nil || images.count > 1 { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous).fill(Color(hex: 0x020614, opacity: 0.72)) } }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 8)
    }

    private var image: ChatImage? { images.first { $0.id == current } }

    private func pulled(_ phase: ZoomSurface.Pull) {
        switch phase {
        case .moved(let by): pull = by
        case .ended(let speed):
            if pull.height > 110 || (pull.height > 20 && speed > 700) { selection = nil } else { withAnimation(Theme.Motion.card) { pull = .zero } }
        }
    }

    private func save() {
        isSaving = true
        Task {
            await PictureSaver.save(chat: chat, image: current, from: inbox.pictures, tell: banners)
            isSaving = false
        }
    }

    private func share() {
        isPreparing = true
        Task {
            do {
                let data = try await inbox.pictures.original(chat, current)
                let file = URL.temporaryDirectory.appending(path: "Immagine di Claude.jpg")
                try data.write(to: file, options: .atomic)
                shared = SharedPicture(url: file)
            } catch {
                banners.problem("Non riesco a condividerla", "Il PC non mi ha dato l'immagine. Riprova tra poco.")
            }
            isPreparing = false
        }
    }
}

private struct SharedPicture: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ViewerPage: View {
    let chat: String
    let image: ChatImage
    let onPull: (ZoomSurface.Pull) -> Void
    let onTap: () -> Void
    @Environment(ClaudeInbox.self) private var inbox
    @State private var picture: UIImage?
    @State private var isMissing = false

    var body: some View {
        ZStack {
            if let picture {
                ZoomSurface(image: picture, name: image.caption ?? "Immagine", onPull: onPull, onTap: onTap)
            } else if isMissing {
                EmptyNote(glyph: .image, title: "Non riesco a mostrarla", text: "Il PC non mi ha dato l'immagine.", key: "Riprova", isMain: false) {
                    Task { await load() }
                }
            } else {
                LoadingBlock().modifier(CrossingLight()).aspectRatio(image.aspect, contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
    }

    private func load() async {
        isMissing = false
        if picture == nil { picture = inbox.pictures.known(chat, image.id, width: 1200) ?? inbox.pictures.known(chat, image.id, width: 480) }
        do {
            // Enough to look at a detail, not enough to fill the memory.
            picture = try await inbox.pictures.picture(chat, image.id, width: 2400)
        } catch {
            isMissing = picture == nil && !(error is CancellationError)
        }
    }
}

/// Puts a picture of a chat among the user's photos.
@MainActor
enum PictureSaver {
    static func save(chat: String, image: String, from pictures: ChatPictures, tell banners: Banners) async {
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            return banners.show(Banners.Banner(title: "Non posso salvare nelle Foto", detail: "Manca il permesso.", glyph: .warning, key: "Apri Impostazioni",
                                               isProblem: true) { PhoneSettings.open() })
        }
        do {
            let data = try await pictures.original(chat, image)
            try await add(data)
            Haptics.success()
            banners.show("Salvata nelle Foto")
        } catch {
            banners.problem("Non l'ho salvata", "Riprova tra poco.")
        }
    }

    private nonisolated static func add(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
}
