import SwiftUI

/// The picture that speaks in a call.
struct FacePage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Volto di Claude") { dismiss() }
            Spacer()
        }
        .page()
    }
}
