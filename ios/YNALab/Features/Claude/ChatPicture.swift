import SwiftUI

/// A picture of a chat, read from the PC and kept on the phone for a while.
struct ChatPicture: View {
    let chat: String
    let image: String
    /// Pixels: small ones for thumbnails, nil for the original.
    var width: Int? = 640
    var contentMode: ContentMode = .fill
    @Environment(ClaudeInbox.self) private var inbox
    @Environment(Connection.self) private var connection
    @State private var picture: UIImage?
    @State private var isMissing = false

    private struct Wanted: Equatable {
        let chat, image: String
        let isOnline: Bool
    }

    var body: some View {
        Color.clear
            .overlay {
                if let shown = picture ?? known {
                    Image(uiImage: shown).resizable().aspectRatio(contentMode: contentMode)
                } else if isMissing {
                    ZStack {
                        Color(hex: 0x0D1F48)
                        Icon(.image, size: 22).foregroundStyle(Theme.tick)
                    }
                } else {
                    LoadingBlock().modifier(CrossingLight())
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: Wanted(chat: chat, image: image, isOnline: connection.isOnline)) { await load() }
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel("Immagine")
    }

    /// Any size already here is better than nothing.
    private var known: UIImage? {
        inbox.pictures.known(chat, image, width: width) ?? [2400, 1200, 480, 240].lazy.compactMap { inbox.pictures.known(chat, image, width: $0) }.first
    }

    private func load() async {
        do {
            let new = try await inbox.pictures.picture(chat, image, width: width)
            withAnimation(.easeOut(duration: picture == nil && known == nil ? 0.2 : 0)) { picture = new }
            isMissing = false
        } catch is CancellationError {
        } catch {
            isMissing = true
        }
    }
}
