import SwiftUI

/// The settings: a list of pages, one file each.
struct SettingsView: View {
    let start: SettingsPage
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsPage] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                RowGroup {
                    ForEach(SettingsPage.allCases.filter { $0 != .home }, id: \.self) { page in
                        Button { path.append(page) } label: { Row(page.rawValue, glyph: .settings) { RowArrow() } }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Theme.margin)
            }
            .safeAreaInset(edge: .top) { PageHeader("Impostazioni") { dismiss() } }
            .page()
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .home: EmptyView()
                case .connection: ConnectionPage()
                case .voice: VoicePage()
                case .face: FacePage()
                case .notices: NoticesPage()
                case .alarms: AlarmsPage()
                case .permissions: PermissionsPage()
                case .about: AboutPage()
                }
            }
        }
        .onAppear { if start != .home { path = [start] } }
    }
}
