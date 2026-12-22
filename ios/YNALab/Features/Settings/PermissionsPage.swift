import SwiftUI

/// What the iPhone lets the app do, and how to give a permission back.
struct PermissionsPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Permessi") { dismiss() }
            Spacer()
        }
        .page()
    }
}
