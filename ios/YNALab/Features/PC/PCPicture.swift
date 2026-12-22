import SwiftUI

/// A monitor of the PC, seen from the phone: a slow preview, or live for a call.
struct PCPicture: View {
    let screen: Int
    var isLive = false

    var body: some View { Theme.deep.aspectRatio(16 / 9, contentMode: .fit) }
}
