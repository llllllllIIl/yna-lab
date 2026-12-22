import SwiftUI

/// The voice Claude speaks with in a call, and how fast.
struct VoicePage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            PageHeader("Voce di Claude") { dismiss() }
            Spacer()
        }
        .page()
    }
}
