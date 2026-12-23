import SwiftUI

/// The table with the cards. The finger belongs to the table, not to a card: one can leave while the next is already being caught.
struct DeckView: View {
    static let side: CGFloat = 16

    let session: TidySession
    /// Hidden while it is open on the whole screen: it is the same photo that grew.
    var hidden: String?
    /// Touched without moving: the photo opens, the video stops or goes on.
    let tapped: (CardNode, CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var engine: DeckEngine { session.engine }

    var body: some View {
        GeometryReader { space in
            let frame = space.frame(in: .global)
            let table = CGSize(width: max(1, space.size.width - Self.side * 2), height: max(1, space.size.height))
            ZStack {
                FrontLight(engine: engine)
                ForEach(engine.cards) { node in
                    let size = CardLayout.card(node.item.pixels, in: table)
                    PlacedCard(node: node, size: size) {
                        CardFace(node: node, session: session, size: size, photo: CardLayout.photo(node.item.pixels, in: table))
                    }
                    .opacity(hidden == node.id ? 0 : 1)
                    .zIndex(Double(node.level))
                }
            }
            .frame(width: space.size.width, height: space.size.height)
            .contentShape(Rectangle())
            .gesture(DeckPan(engine: engine, side: Self.side))
            .gesture(SpatialTapGesture().onEnded { touch in
                guard let front = engine.front, front.phase == .resting, session.live.id == nil else { return }
                let size = CardLayout.card(front.item.pixels, in: table)
                let place = CGRect(x: (space.size.width - size.width) / 2, y: (space.size.height - size.height) / 2, width: size.width, height: size.height)
                if place.contains(touch.location) { tapped(front, place.offsetBy(dx: frame.minX, dy: frame.minY)) }
            })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.35, maximumDistance: 8).onEnded { _ in session.playLive() })
            .onChange(of: frame, initial: true) { _, frame in
                engine.table = .init(size: table, screenWidth: frame.width, above: frame.midY)
            }
            .onChange(of: reduceMotion, initial: true) { _, on in engine.reduceMotion = on }
        }
        .modifier(CardAccessibility(session: session, open: tapped))
    }
}

/// Follows the finger from the first point and tells the engine also when iOS takes it away.
private struct DeckPan: UIGestureRecognizerRepresentable {
    let engine: DeckEngine
    let side: CGFloat

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let place = context.converter
        switch pan.state {
        case .began:
            let finger = place.localLocation
            engine.dragBegan(at: CGPoint(x: finger.x - side, y: finger.y), translation: place.localTranslation ?? .zero)
        case .changed: engine.dragMoved(place.localTranslation ?? .zero)
        case .ended: engine.dragEnded(velocity: place.localVelocity ?? .zero)
        case .cancelled, .failed: engine.dragCancelled()
        default: break
        }
    }
}

/// Where the card is now. Only this is worked out again at every frame, never what is on the card.
private struct PlacedCard<Content: View>: View {
    let node: CardNode
    let size: CGSize
    @ViewBuilder let content: Content

    var body: some View {
        let pose = node.pose
        let depth = min(2, max(0, pose.depth))
        content
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                    .fill(Theme.night.opacity(0.4 * min(1, depth)))
                    .allowsHitTesting(false)
            }
            .overlay { CardStamp(node: node, size: size) }
            .opacity(pose.opacity * (depth <= 1 ? 1 - 0.25 * depth : 0.75 * (2 - depth)))
            .scaleEffect(1 - 0.05 * depth)
            .rotationEffect(.radians(pose.angle), anchor: UnitPoint(x: 0.5 + pose.anchor.x / size.width, y: 0.5 + pose.anchor.y / size.height))
            .offset(x: pose.offset.x, y: pose.offset.y + 14 * depth)
            .allowsHitTesting(!node.isLeaving && depth < 0.5)
    }
}

/// The light that the photo in front throws on the night around it.
private struct FrontLight: View {
    let engine: DeckEngine

    var body: some View {
        ZStack {
            if let front = engine.front, let light = front.media.light {
                PictureLightView(light)
                    .frame(width: engine.table.size.width, height: engine.table.size.height * 0.86)
                    .id(front.id)
            }
        }
        .animation(.easeOut(duration: 0.35), value: engine.front?.id)
        .animation(.easeOut(duration: 0.35), value: engine.front?.media.light != nil)
        .zIndex(-100)
    }
}

/// For VoiceOver the table is one thing: the photo in front, with what can be done with it.
private struct CardAccessibility: ViewModifier {
    let session: TidySession
    let open: (CardNode, CGRect) -> Void
    @Environment(PhotosModel.self) private var photos

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("photo-card")
            .accessibilityLabel(label)
            .accessibilityValue("\(PhotoText.count(session.number)) di \(PhotoText.count(session.total))")
            .accessibilityAddTraits(session.current?.isVideo == true ? [] : .isImage)
            .accessibilityAction { if let front = session.engine.front { open(front, .zero) } }
            .accessibilityActions {
                Button("Elimina") { act(.left, "Nel cestino") }
                Button("Tieni") { act(.right, "Tenuta") }
                Button("Preferita e tenuta") { act(.up, "Preferita e tenuta") }
                if session.canUndo {
                    Button("Annulla l'ultima") {
                        session.undo()
                        say("Tornata")
                    }
                }
                if let front = session.engine.front {
                    if front.item.isVideo { Button(session.video.hasSound ? "Togli l'audio" : "Attiva l'audio") { session.video.toggleSound() } }
                    if front.media.problem != nil {
                        Button("Riprova") { session.retry() }
                        Button("Lasciala per dopo") { session.skip() }
                    }
                }
            }
    }

    private var label: String {
        guard let item = session.current else { return "Nessuna foto" }
        let kind = item.isVideo ? "Video di \(PhotoText.length(item.duration)), " : item.isScreenshot ? "Screenshot, " : ""
        let size = photos.sizes[item.id].map { ", circa \(PhotoText.spoken($0))" } ?? ""
        return kind + PhotoText.day(item.date) + size
    }

    private func act(_ side: SwipeSide, _ result: String) {
        if session.engine.press(side) { say(result) } else if session.engine.refusal == .cannotDelete { say("Non si può eliminare") }
    }

    private func say(_ words: String) {
        UIAccessibility.post(notification: .announcement, argument: words)
    }
}
