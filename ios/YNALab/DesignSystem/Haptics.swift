import UIKit

/// Four touches, each with one meaning; nothing else in the app vibrates.
@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let gentle = UIImpactFeedbackGenerator(style: .soft)
    private static let notification = UINotificationFeedbackGenerator()

    /// You moved to another position: a tab, a day, a tick of a ruler.
    static func selection() { selectionGenerator.selectionChanged() }
    /// You crossed the point where letting go does something.
    static func threshold() { rigid.impactOccurred() }
    /// You came back from it, or something begins.
    static func soft() { gentle.impactOccurred(intensity: 0.5) }
    /// It is done.
    static func success() { notification.notificationOccurred(.success) }
    /// You are needed.
    static func warning() { notification.notificationOccurred(.warning) }

    /// Before a gesture, so that the first one comes without delay.
    static func prepare() {
        selectionGenerator.prepare()
        rigid.prepare()
    }
}
