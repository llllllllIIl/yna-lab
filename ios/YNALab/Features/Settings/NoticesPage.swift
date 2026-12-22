import SwiftUI

/// Which news of the chats reach the phone.
struct NoticesPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Notifiche") { dismiss() }
            Spacer()
        }
        .page()
    }
}
