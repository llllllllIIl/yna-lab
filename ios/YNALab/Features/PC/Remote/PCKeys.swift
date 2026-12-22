import SwiftUI

/// The keys that an iPhone's keyboard does not have, in a row that scrolls.
struct PCKeys: View {
    let hand: RemoteHand

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                key("Esc", "escape", 47)
                key("Tab", "tab", 47)
                modifier("Ctrl", .ctrl, 49)
                modifier("Alt", .alt, 48)
                modifier("Win", .win, 49)
                arrow(.arrowLeft, "left", "Freccia a sinistra")
                arrow(.arrowUp, "up", "Freccia su")
                arrow(.arrowDown, "down", "Freccia giù")
                arrow(.arrowRight, "right", "Freccia a destra")
                key("Canc", "delete", 52, goesOn: true)
                key("Copia", "ctrl+c", 60)
                key("Incolla", "ctrl+v", 66)
                key("Annulla", "ctrl+z", 70)
                key("Tutto", "ctrl+a", 58)
                modifier("Maiusc", .shift, 66)
                key("Inizio", "home", 58)
                key("Fine", "end", 50)
                key("Pag su", "pageup", 64)
                key("Pag giù", "pagedown", 68)
                key("Start", "win", 54)
                key("Finestre", "win+tab", 76)
                key("Desktop", "win+d", 76)
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func key(_ title: String, _ name: String, _ width: CGFloat, goesOn: Bool = false) -> some View {
        PCKey(width: width, goesOn: goesOn) { hand.press(name) } label: { word(title) }
            .accessibilityLabel(title)
    }

    private func arrow(_ glyph: Glyph, _ name: String, _ title: String) -> some View {
        PCKey(width: 44, goesOn: true) { hand.press(name) } label: { Icon(glyph, size: 20) }
            .accessibilityLabel(title)
    }

    private func modifier(_ title: String, _ key: Modifiers.Key, _ width: CGFloat) -> some View {
        let state = hand.modifiers.state(key)
        return PCKey(kind: state == .off ? .normal : .lit, width: width) { hand.tap(key) } label: { word(title) }
            .overlay(alignment: .bottom) {
                // Locked: the light stays under it.
                if state == .locked { Capsule().fill(Theme.core).frame(height: 3).padding(.horizontal, 9).padding(.bottom, 4) }
            }
            .accessibilityLabel(title)
            .accessibilityValue(state == .off ? "" : state == .once ? "acceso per il prossimo tasto" : "bloccato")
            .accessibilityAddTraits(state == .off ? [] : .isSelected)
    }

    private func word(_ title: String) -> some View { Text(title).type(.key).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4) }
}

/// One key of the PC. `goesOn`: it repeats while it is held, as on a real keyboard.
struct PCKey<Label: View>: View {
    var kind = KeyStyle.Kind.normal
    let width: CGFloat
    var goesOn = false
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var going: Task<Void, Never>?
    @State private var hasRepeated = false

    var body: some View {
        Button {
            // The finger leaves after the repetitions: nothing more to do.
            if !hasRepeated { strike() }
            hasRepeated = false
        } label: { label.frame(width: width, height: ScreenLayout.rowHeight) }
            .buttonStyle(KeyStyle(kind: kind, height: ScreenLayout.rowHeight, radius: 9, onPress: goesOn ? { press($0) } : nil))
            .onDisappear { going?.cancel() }
    }

    private func strike() {
        Haptics.selection()
        action()
    }

    private func press(_ isDown: Bool) {
        going?.cancel()
        guard isDown else { return }
        hasRepeated = false
        going = Task {
            try? await Task.sleep(for: .milliseconds(350))
            while !Task.isCancelled {
                hasRepeated = true
                action()
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }
}
