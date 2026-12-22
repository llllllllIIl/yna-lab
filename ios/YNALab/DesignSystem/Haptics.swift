import UIKit

/// Four touches with a meaning; nothing else in the app vibrates.
@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let impact = UIImpactFeedbackGenerator(style: .rigid)
    private static let notification = UINotificationFeedbackGenerator()

    /// Something else is selected: a tab, a day, a tick of a ruler.
    static func selection() { selectionGenerator.selectionChanged() }
    /// A threshold is crossed: letting go now does something.
    static func threshold() { impact.impactOccurred() }
    static func success() { notification.notificationOccurred(.success) }
    static func warning() { notification.notificationOccurred(.warning) }

    /// Before a gesture, so that the first one comes without delay.
    static func prepare() {
        selectionGenerator.prepare()
        impact.prepare()
    }
}
