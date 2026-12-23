import SwiftUI

/// Elimina, the way back, Tieni: exactly what the swipe does, and a gauge of the swipe while it happens.
struct DecisionKeys: View {
    let session: TidySession

    var body: some View {
        let engine = session.engine
        let pull = engine.pull
        let hasPhoto = !session.isFinished
        let filled = engine.armed == .none ? pull.amount : 0
        HStack(spacing: 10) {
            Button { engine.press(.left) } label: { label("Elimina", .trash, pull.side == .left ? filled : 0, .leading, [Theme.red.opacity(0.4), Theme.red.opacity(0.4)]) }
                .buttonStyle(.key(pull.side == .left && engine.armed == .left ? .red : .quietRed, height: 60))
                .opacity(pull.side == .right || pull.side == .up ? 0.42 : 1)
                .disabled(!hasPhoto)
            Button { session.undo() } label: {
                Icon(.undo, size: 24).foregroundStyle(session.canUndo ? Theme.light : Theme.text3).frame(width: 56, height: 60)
            }
            .buttonStyle(.key(.normal, height: 60))
            .disabled(!session.canUndo)
            .accessibilityLabel("Annulla l'ultima")
            Button { engine.press(.right) } label: {
                label("Tieni", .check, pull.side == .right || pull.side == .up ? filled : 0, .trailing, [Color(hex: 0x1B86FF), Color(hex: 0x0F52C8)])
            }
            .buttonStyle(.key(engine.armed == .right || engine.armed == .up ? .lit : .normal, height: 60))
            .opacity(pull.side == .left ? 0.42 : 1)
            .disabled(!hasPhoto)
        }
    }

    /// The key fills from its outer edge as the card approaches the threshold; past it, it becomes the full plate.
    private func label(_ title: String, _ glyph: Glyph, _ amount: Double, _ edge: HorizontalAlignment, _ colors: [Color]) -> some View {
        KeyLabel(title, glyph)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(alignment: Alignment(horizontal: edge, vertical: .center)) {
                if amount > 0 {
                    GeometryReader { space in
                        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                            .frame(width: space.size.width * amount)
                            .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
    }
}

/// How many photos wait in the bin, and the way there.
struct BinKey: View {
    let count: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Icon(.trash, size: 21).foregroundStyle(Theme.light)
                Text(PhotoText.count(count)).type(.strong).contentTransition(.numericText())
            }
            .padding(.horizontal, 13)
            .frame(minWidth: 44)
            .animation(.easeOut(duration: 0.2), value: count)
        }
        .buttonStyle(KeyStyle(height: 44, radius: Theme.Radius.icon))
        .accessibilityLabel(count == 1 ? "Cestino, 1 elemento" : "Cestino, \(PhotoText.count(count)) elementi")
        .accessibilityIdentifier("bin")
    }
}
