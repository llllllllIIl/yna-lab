import SwiftUI

/// A picture of a chat, read from the PC and kept on the phone for a while.
struct ChatPicture: View {
    let chat: String
    let image: String
    /// Pixels: small ones for thumbnails, nil for the original.
    var width: Int? = 640
    var contentMode: ContentMode = .fill

    var body: some View { LoadingBlock() }
}

/// Pictures of a chat on the whole screen, with zoom.
struct PictureViewer: View {
    let chat: String
    let images: [ChatImage]
    @Binding var selection: String?

    var body: some View { Backdrop() }
}
