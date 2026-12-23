import AVFoundation
import PhotosUI
import SwiftUI

/// What is on a card: the whole photo with its real proportions, and for videos their bar.
struct CardFace: View {
    let node: CardNode
    let session: TidySession
    let size: CGSize
    let photo: CGSize

    private var media: CardMedia { node.media }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
        ZStack {
            ground
            if let image = media.image {
                Image(uiImage: image).resizable().scaledToFit().frame(width: photo.width, height: photo.height)
            }
            if node.item.isVideo { CardFilm(video: session.video, id: node.id).frame(width: photo.width, height: photo.height) }
            if node.item.kind == .live { CardLive(live: session.live, id: node.id).frame(width: photo.width, height: photo.height) }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottom) { foot }
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(hex: 0xCFE6FF, opacity: 0.34), lineWidth: 1).allowsHitTesting(false) }
        .overlay { CardTrouble(media: media, session: session, isNarrow: size.width < 240) }
    }

    /// Around a panorama or a long screenshot, and while nothing has arrived yet.
    private var ground: some View {
        ZStack {
            Color(hex: 0x0A1A40)
            if let light = media.light {
                Image(uiImage: light.copy).resizable().blur(radius: 22).opacity(0.55)
                Theme.night.opacity(0.45)
            }
        }
    }

    @ViewBuilder
    private var foot: some View {
        if node.item.isVideo {
            VideoBar(video: session.video, item: node.item)
        } else if node.item.kind == .live, media.image != nil {
            Tag("Live, tieni premuto").padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// How far a video is, its length, and the key of its sound.
private struct VideoBar: View {
    let video: CardVideo
    let item: PhotoItem

    var body: some View {
        let isMine = video.id == item.id && video.player != nil
        VStack(spacing: 9) {
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    if isMine {
                        Capsule().fill(Theme.neon).frame(width: space.size.width * min(1, video.seconds / max(0.1, item.duration)))
                    }
                }
            }
            .frame(height: 3)
            HStack(spacing: 8) {
                if isMine, video.isPaused { Icon(.play, size: 18) }
                Text(isMine ? "Video, \(PhotoText.length(min(video.seconds, item.duration))) di \(PhotoText.length(item.duration))" : "Video, \(PhotoText.length(item.duration))")
                    .type(.key).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if isMine {
                    Button { video.toggleSound() } label: {
                        Icon(video.hasSound ? .volumeHigh : .mute, size: 21).foregroundStyle(Theme.light).frame(width: 44, height: 44)
                    }
                    .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon))
                }
            }
            .foregroundStyle(.white)
            .frame(height: 44)
        }
        .padding(.horizontal, 14)
        .padding(.top, 30)
        .padding(.bottom, 13)
        .background { LinearGradient(colors: [.clear, Color(hex: 0x020512, opacity: 0.78)], startPoint: .top, endPoint: .bottom) }
    }
}

/// The moving pictures, over the still one.
private struct CardFilm: View {
    let video: CardVideo
    let id: String

    var body: some View {
        if video.id == id, let player = video.player { PlayerSurface(player: player).allowsHitTesting(false) }
    }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var film: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.film?.videoGravity = .resizeAspect
        view.film?.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.film?.player !== player { view.film?.player = player }
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.film?.player = nil }
}

private struct CardLive: View {
    let live: CardLiveMotion
    let id: String

    var body: some View {
        if live.id == id, let photo = live.photo { LiveSurface(photo: photo) { live.stop() }.allowsHitTesting(false) }
    }
}

/// Plays a Live Photo once.
private struct LiveSurface: UIViewRepresentable {
    let photo: PHLivePhoto
    let ended: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(ended) }

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.isMuted = true
        view.delegate = context.coordinator
        view.livePhoto = photo
        view.startPlayback(with: .full)
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {}

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        private let ended: () -> Void
        init(_ ended: @escaping () -> Void) { self.ended = ended }

        func livePhotoView(_ view: PHLivePhotoView, didEndPlaybackWith style: PHLivePhotoViewPlaybackStyle) { ended() }
    }
}

/// Why a picture is not there, or not yet at its best.
private struct CardTrouble: View {
    let media: CardMedia
    let session: TidySession
    let isNarrow: Bool

    var body: some View {
        if media.image == nil, media.problem != nil {
            VStack(spacing: 12) {
                Icon(.warning, size: 34).foregroundStyle(Theme.light)
                Text(media.problem == .onlyInCloud ? "Questa foto è solo in iCloud" : "Questa foto non si apre").type(.strong).foregroundStyle(Theme.text)
                Text(media.problem == .onlyInCloud ? "Serve internet per vederla." : "È ancora nella libreria, non l'ho toccata.").type(.secondary).foregroundStyle(Theme.text2)
                keys
            }
            .multilineTextAlignment(.center)
            .padding(16)
        } else if media.problem == .onlyInCloud {
            VStack {
                HStack(spacing: 10) {
                    Text("L'originale è in iCloud").type(.tag).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Button { session.retry() } label: { Text("Riprova").type(.key).padding(.horizontal, 12) }
                        .buttonStyle(.key(.normal, height: 44))
                }
                .padding(.leading, 12)
                .padding(6)
                .background { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous).fill(Color(hex: 0x020614, opacity: 0.82)) }
                Spacer(minLength: 0)
            }
            .padding(10)
        } else if let progress = media.progress {
            DownloadNote(progress: progress).padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(false)
        }
    }

    private var keys: some View {
        let stack = isNarrow ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return stack {
            Button { session.retry() } label: { Text("Riprova").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
            Button { session.skip() } label: { Text("Lasciala per dopo").type(.key).padding(.horizontal, 14) }.buttonStyle(.key(.normal, height: 44))
        }
    }
}

/// Only when the wait can be felt.
private struct DownloadNote: View {
    let progress: Double
    @State private var isShown = false

    var body: some View {
        HStack(spacing: 7) {
            Icon(.download, size: 16)
            Text("Da iCloud, \(Int(progress * 100))%").type(.tag).contentTransition(.numericText())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(minHeight: 28)
        .background { RoundedRectangle(cornerRadius: Theme.Radius.tag, style: .continuous).fill(Color(hex: 0x020614, opacity: 0.82)) }
        .opacity(isShown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 0.2)) { isShown = true }
        }
    }
}
