import SwiftUI
import SwiftData

enum AppTab: Hashable {
    case home
    case scripts
    case videos
    case settings
}

/// Navigation destinations reachable from any tab.
enum ScriptRoute: Hashable {
    case editor(Script)
    case setup(Script)
}

struct RootView: View {
    let storageWarning: String?

    @Environment(\.modelContext) private var modelContext
    @State private var selectedTab: AppTab = .home
    @State private var homePath: [ScriptRoute] = []
    @State private var scriptsPath: [ScriptRoute] = []

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack(path: $homePath) {
                HomeView(storageWarning: storageWarning, path: $homePath, selectedTab: $selectedTab)
                    .scriptDestinations()
            }
            .tabItem { Label("Home", systemImage: "house.fill") }
            .tag(AppTab.home)

            NavigationStack(path: $scriptsPath) {
                ScriptLibraryView(path: $scriptsPath)
                    .scriptDestinations()
            }
            .tabItem { Label("Scripts", systemImage: "doc.text.fill") }
            .tag(AppTab.scripts)

            NavigationStack {
                VideoLibraryView()
            }
            .tabItem { Label("Videos", systemImage: "play.rectangle.fill") }
            .tag(AppTab.videos)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            .tag(AppTab.settings)
        }
        .task {
            SampleContent.removeEmptyScripts(in: modelContext)
            SampleContent.seedIfNeeded(in: modelContext)
        }
    }
}

extension View {
    /// Registers the editor and setup screens for `ScriptRoute` values.
    func scriptDestinations() -> some View {
        navigationDestination(for: ScriptRoute.self) { route in
            switch route {
            case .editor(let script):
                ScriptEditorView(script: script)
            case .setup(let script):
                TeleprompterSetupView(script: script)
            }
        }
    }
}
