import SwiftUI

/// How a picture is enlarged with two fingers and moved with one.
struct ZoomArea: Equatable {
    static let largest: CGFloat = 5

    var scale: CGFloat = 1
    /// Of the centre of the picture, in points.
    var offset = CGSize.zero

    var isZoomed: Bool { scale > 1.01 }

    /// The point under the fingers stays under the fingers.
    func zoomed(by factor: CGFloat, at point: CGPoint, in size: CGSize) -> ZoomArea {
        let new = min(Self.largest, max(0.8, scale * factor))
        let ratio = new / scale
        let x = point.x - size.width / 2, y = point.y - size.height / 2
        return ZoomArea(scale: new, offset: CGSize(width: x - (x - offset.width) * ratio, height: y - (y - offset.height) * ratio))
    }

    func moved(by translation: CGSize) -> ZoomArea {
        ZoomArea(scale: scale, offset: CGSize(width: offset.width + translation.width, height: offset.height + translation.height))
    }

    /// Never smaller than its place, never away from its borders.
    func settled(in size: CGSize) -> ZoomArea {
        let scale = max(1, scale)
        let x = size.width * (scale - 1) / 2, y = size.height * (scale - 1) / 2
        return ZoomArea(scale: scale, offset: CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height))))
    }
}

/// The monitor Claude is looking at, from one side of the phone to the other, between two lines of light.
struct CallPicture: View {
    let screen: Int
    /// The PC does not answer: this is the last thing that was seen.
    var isLost = false
    /// 0…1: the two lines open from the middle when the call starts.
    var opening: CGFloat = 1

    @State private var area = ZoomArea()
    @State private var start: ZoomArea?
    @State private var isPinching = false

    var body: some View {
        GeometryReader { space in
            let size = space.size
            PCPicture(screen: screen, isLive: !isLost)
                .frame(width: size.width, height: size.width * 9 / 16)
                .scaleEffect(area.scale)
                .offset(area.offset)
                .frame(width: size.width, height: size.height)
                .opacity(isLost ? 0.35 : 1)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let from = isPinching ? start ?? area : area
                            isPinching = true
                            start = from
                            area = from.zoomed(by: value.magnification, at: value.startLocation, in: size)
                        }
                        .onEnded { _ in settle(in: size) }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard !isPinching else { return }
                            let from = start ?? area
                            start = from
                            area = from.moved(by: value.translation).settled(in: size)
                        }
                        .onEnded { _ in settle(in: size) },
                    including: area.isZoomed ? .all : .subviews)
                .onTapGesture(count: 2) { point in
                    withAnimation(Theme.Motion.panel) {
                        area = area.isZoomed ? ZoomArea() : area.zoomed(by: 2.5, at: point, in: size).settled(in: size)
                    }
                }
        }
        .overlay(alignment: .top) { line(isLost ? Theme.edge : Theme.liveEdge.opacity(0.8), 1) }
        .overlay(alignment: .bottom) { line(isLost ? Theme.keyEdge : Theme.neon, 1.5) }
        .onChange(of: screen) { area = ZoomArea() }
        .accessibilityElement()
        .accessibilityLabel("Schermo \(screen + 1) del PC")
        .accessibilityValue(isLost ? "Non arriva più" : "In diretta")
        .accessibilityAddTraits(.isImage)
    }

    private func settle(in size: CGSize) {
        start = nil
        isPinching = false
        withAnimation(Theme.Motion.panel) { area = area.settled(in: size) }
    }

    private func line(_ color: Color, _ height: CGFloat) -> some View {
        Rectangle().fill(color).frame(height: height).scaleEffect(x: opening)
    }
}
