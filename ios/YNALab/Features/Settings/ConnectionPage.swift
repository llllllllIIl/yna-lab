import SwiftUI

/// Where the PC is, its addresses, unpairing.
struct ConnectionPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Collegamento") { dismiss() }
            Spacer()
        }
        .page()
    }
}
