import SwiftUI

/// Version, updates, days left before the signature expires, diagnostics.
struct AboutPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Informazioni") { dismiss() }
            Spacer()
        }
        .page()
    }
}
