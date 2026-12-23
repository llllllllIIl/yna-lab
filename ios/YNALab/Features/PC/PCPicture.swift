import SwiftUI

/// A monitor of the PC, seen from the phone: a still that is renewed now and then, or live for the page of the PC and
/// for a call. Without the PC the last picture stays, almost dark.
struct PCPicture: View {
    let screen: Int
    var isLive = false
    /// The outline of a monitor while there is no picture.
    var hasPlaceholder = true
    @Environment(PCModel.self) private var pc
    @Environment(Connection.self) private var connection
    @Environment(\.isInFront) private var isInFront
    @Environment(\.scenePhase) private var scenePhase

    private struct Look: Equatable {
        let screen: Int
        let isLive: Bool
        let isSeen: Bool
    }

    var body: some View {
        let image = pc.pictures.images[screen]
        Theme.deep
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().opacity(brightness)
                } else {
                    Icon(.pc, size: 34).foregroundStyle(Theme.tick).opacity(hasPlaceholder ? 1 : 0)
                }
            }
            .background(.black)
            .clipped()
            .animation(.easeOut(duration: 0.45), value: brightness)
            .task(id: Look(screen: screen, isLive: isLive, isSeen: isInFront && scenePhase != .background)) {
                if isInFront, scenePhase != .background { await pc.pictures.follow(screen, isLive: isLive) }
            }
            .accessibilityElement()
            .accessibilityLabel("Schermo \(screen + 1) del PC")
            .accessibilityAddTraits(.isImage)
    }

    private var brightness: Double {
        switch connection.state {
        case .online: 1
        case .reconnecting, .searching: 0.45
        default: 0.12
        }
    }
}
