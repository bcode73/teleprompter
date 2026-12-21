import SwiftUI
import SwiftData

enum AppTab: Hashable {
    case studio
    case library
    case prompter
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
    @State private var selectedTab: AppTab = .studio
    @State private var studioPath = NavigationPath()
    @State private var prompterPath: [ScriptRoute] = []

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack(path: $studioPath) {
                StudioHomeView(storageWarning: storageWarning, path: $studioPath, selectedTab: $selectedTab)
                    .scriptDestinations()
                    .mediaDestinations()
            }
            .tabItem { Label("Studio", systemImage: "camera.aperture") }
            .tag(AppTab.studio)

            NavigationStack {
                MediaLibraryView()
            }
            .tabItem { Label("Library", systemImage: "photo.stack") }
            .tag(AppTab.library)

            NavigationStack(path: $prompterPath) {
                ScriptLibraryView(path: $prompterPath)
                    .scriptDestinations()
            }
            .tabItem { Label("Prompter", systemImage: "text.viewfinder") }
            .tag(AppTab.prompter)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            .tag(AppTab.settings)
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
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
