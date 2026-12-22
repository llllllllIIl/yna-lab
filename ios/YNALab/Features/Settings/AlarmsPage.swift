import SwiftUI

/// The morning call, the snooze, the test of an alarm.
struct AlarmsPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Sveglie") { dismiss() }
            Spacer()
        }
        .page()
    }
}
