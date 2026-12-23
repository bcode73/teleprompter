import SwiftUI
import SwiftData

@main
struct TeleprompterApp: App {
    @State private var services = AppServices()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(storageWarning: services.storageWarning)
                .environment(services.preferences)
                .environment(services.recordings)
                .environment(services.photos)
                .environment(services.permissions)
                .environment(services.entitlements)
                .environment(services.purchases)
                .environment(services.looks)
                .preferredColorScheme(services.preferences.colorScheme)
                .task {
                    services.purchases.start()
                    await services.recordings.load()
                    await services.photos.load()
                }
        }
        .modelContainer(services.modelContainer)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                services.permissions.refresh()
            case .background:
                try? services.modelContainer.mainContext.save()
            default:
                break
            }
        }
    }
}
