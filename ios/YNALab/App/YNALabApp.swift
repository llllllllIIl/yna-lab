import SwiftData
import SwiftUI

@main
struct YNALabApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.router)
                .environment(app.banners)
                .environment(app.connection)
                .environment(app.events)
                .environment(app.avatar)
                .environment(app.dictation)
                .environment(app.voices)
                .environment(app.inbox)
                .environment(app.pc)
                .environment(app.music)
                .environment(app.photos)
                .environment(app.agenda)
                .environment(app.alarms)
                .environment(app.call)
                .environment(app.updates)
                .preferredColorScheme(.dark)
                .tint(Theme.light)
                .onOpenURL { app.open($0) }
                .task { app.start() }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: app.becameActive()
                    case .background: app.wentToBackground()
                    default: break
                    }
                }
        }
        .modelContainer(app.store)
        .backgroundTask(.appRefresh("com.ynalab.app.refresh")) { await AppModel.shared.inbox.refreshInBackground() }
    }
}
