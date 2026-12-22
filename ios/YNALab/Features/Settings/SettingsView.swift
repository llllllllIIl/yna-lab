import SwiftUI

struct SettingsView: View {
    let start: SettingsPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack {
                PageHeader("Impostazioni") { dismiss() }
                Spacer()
            }
            .page()
        }
    }
}
