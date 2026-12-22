struct DeckPan: UIGestureRecognizerRepresentable {
    let engine: DeckEngine
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let c = context.converter
        switch pan.state {
        case .began: engine.dragBegan(at: c.localLocation, translation: c.localTranslation ?? .zero)
        case .changed: engine.dragMoved(c.localTranslation ?? .zero)
        case .ended: engine.dragEnded(velocity: c.localVelocity ?? .zero)
        case .cancelled, .failed: engine.dragCancelled()
        default: break
        }
    }
}

struct DeckView: View {
    let engine: DeckEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let card = CGSize(width: geo.size.width - 32, height: geo.size.height - 28)
            ZStack {
                ForEach(engine.cards) { node in
                    DeckCard(node: node, size: card, engine: engine)
                        .zIndex(Double(node.level))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DeckPan(engine: engine))          // on the container: the card can change under the finger
            .onChange(of: geo.size, initial: true) { _, size in
                engine.metrics = .init(card: card, container: size)
                engine.reduceMotion = reduceMotion
            }
        }
        // no .clipped(): the card must be able to leave the screen
    }
}

private struct DeckCard: View {
    let node: CardNode
    let size: CGSize
    let engine: DeckEngine

    var body: some View {
        let p = node.pose
        CardFace(node: node)                           // does not read `pose`: not re-evaluated while moving
            .frame(width: size.width, height: size.height)
            .overlay { DeckStamps(node: node, engine: engine) }
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.28 * max(0, p.depth))) }
            .scaleEffect(1 - 0.05 * p.depth)
            .rotationEffect(.radians(p.angle), anchor: UnitPoint(x: 0.5 + p.anchor.x / size.width, y: 0.5 + p.anchor.y / size.height))
            .offset(x: p.x, y: p.y + 14 * p.depth)     // rotate first, then move
            .opacity(p.opacity)
            .allowsHitTesting(!node.isLeaving)
    }
}
