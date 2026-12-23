import SwiftUI

/// The sections stay still when the keyboard opens, because of the tab bar: a field at the bottom rises by itself.
private struct RisesWithKeyboard: ViewModifier {
    /// Of this view at rest, and of the top of the keyboard, from the top of the screen.
    @State private var bottom: CGFloat = 0
    @State private var keyboard = CGFloat.infinity

    func body(content: Content) -> some View {
        content
            .offset(y: min(0, keyboard - bottom))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
                withAnimation(.easeOut(duration: duration)) { keyboard = frame.minY }
            }
    }
}

extension View {
    func risesWithKeyboard() -> some View { modifier(RisesWithKeyboard()) }
}
