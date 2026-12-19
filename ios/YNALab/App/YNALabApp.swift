import SwiftData
import SwiftUI

@main
struct YNALabApp: App {
    @State private var model = AppModel()
    @State private var player = StreamPlayer()
    @State private var avatar = AvatarStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(player)
                .environment(avatar)
                .preferredColorScheme(.dark)
                .tint(Theme.primary)
                .onAppear {
                    model.startPolling()
                    model.consumePendingAnsweredAlarm()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.consumePendingAnsweredAlarm() }
                }
        }
        .modelContainer(for: [AgendaItem.self, AlarmEntry.self])
    }
}
