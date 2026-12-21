import SwiftData
import SwiftUI
import TeleprompterCore

/// The Studio tab: the photo camera, the video camera and the prompter one
/// tap away, then looks, the script in progress and recent media.
struct StudioHomeView: View {
    let storageWarning: String?
    @Binding var path: NavigationPath
    @Binding var selectedTab: AppTab

    @Environment(\.modelContext) private var modelContext
    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var recordings
    @Environment(PhotoLibrary.self) private var photos
    @Environment(PermissionCenter.self) private var permissions
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(LooksStore.self) private var looks

    @Query(StudioHomeView.recentScriptsDescriptor) private var recentScripts: [Script]

    @State private var photoCamera: PhotoCameraModel?
    @State private var videoStudio: StudioViewModel?

    nonisolated private static var recentScriptsDescriptor: FetchDescriptor<Script> {
        var descriptor = FetchDescriptor<Script>(sortBy: [SortDescriptor(\Script.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 12
        return descriptor
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                header

                if let storageWarning {
                    Label(storageWarning, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .card()
                }

                captureTiles

                looksCard

                if let script = continueScript {
                    continueCard(script)
                }

                recentMedia
            }
            .padding(.horizontal, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(Branding.appName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: StudioRoute.self) { route in
            switch route {
            case .looks:
                LooksBrowserView()
            }
        }
        .fullScreenCover(item: $photoCamera) { model in
            PhotoCameraView(model: model)
        }
        .fullScreenCover(item: $videoStudio) { model in
            RecordingStudioView(model: model)
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(Branding.appName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(greeting)
                .font(.largeTitle.bold())
        }
        .padding(.top, Theme.Spacing.l)
        .accessibilityElement(children: .combine)
    }

    private var captureTiles: some View {
        VStack(spacing: Theme.Spacing.s) {
            CaptureTile(
                title: "Photo",
                subtitle: "Cinematic looks, live",
                systemImage: "camera.aperture",
                colors: [Color(red: 0.95, green: 0.55, blue: 0.2), Color(red: 0.55, green: 0.18, blue: 0.35)],
                height: 150
            ) {
                openPhotoCamera()
            }
            HStack(spacing: Theme.Spacing.s) {
                CaptureTile(
                    title: "Video",
                    subtitle: "Record with a look",
                    systemImage: "video.fill",
                    colors: [Theme.recordRed, Color(red: 0.45, green: 0.08, blue: 0.12)],
                    height: 130
                ) {
                    openVideoCamera()
                }
                CaptureTile(
                    title: "Prompter",
                    subtitle: "Read on camera",
                    systemImage: "text.viewfinder",
                    colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                    height: 130
                ) {
                    selectedTab = .prompter
                }
            }
        }
    }

    private var looksCard: some View {
        NavigationLink(value: StudioRoute.looks) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: "camera.filters")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Looks")
                        .font(.headline)
                    Text("Photo: \(looks.title(for: preferences.preferences.photo.look)) · Video: \(looks.title(for: preferences.preferences.look))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    private func continueCard(_ script: Script) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Pick up where you left off")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(script.displayTitle)
                .font(.headline)
                .lineLimit(2)
            ScriptStatsLine(script: script, wordsPerMinute: preferences.teleprompter.wordsPerMinute)
            HStack(spacing: Theme.Spacing.s) {
                Button {
                    path.append(ScriptRoute.setup(script))
                } label: {
                    Label("Prompt", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    path.append(ScriptRoute.editor(script))
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, Theme.Spacing.xxs)
        }
        .card()
    }

    @ViewBuilder
    private var recentMedia: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("Recent")
                    .font(.title3.bold())
                Spacer()
                if !recentItems.isEmpty {
                    Button("Library") { selectedTab = .library }
                        .font(.subheadline.weight(.semibold))
                }
            }

            if recentItems.isEmpty {
                VStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "photo.stack")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("Photos and videos you make appear here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xl)
                .card()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Theme.Spacing.xs) {
                        ForEach(recentItems) { item in
                            NavigationLink(value: route(for: item)) {
                                MediaTile(item: item)
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 96)
            }
        }
    }

    // MARK: - Actions

    private func openPhotoCamera() {
        photoCamera = PhotoCameraModel(
            preferences: preferences,
            library: photos,
            permissions: permissions,
            entitlements: entitlements,
            looks: looks
        )
    }

    /// The video camera without a script: the same recorder, looks and
    /// controls as the prompter, with no text on screen.
    private func openVideoCamera() {
        videoStudio = StudioViewModel(
            text: "",
            scriptTitle: "",
            mode: .recordVideo,
            preferences: preferences,
            library: recordings,
            permissions: permissions,
            entitlements: entitlements,
            looks: looks,
            showsPrompter: false
        )
    }

    // MARK: - Helpers

    private var recentItems: [MediaItem] {
        let photoItems = photos.items.prefix(12).map(MediaItem.photo)
        let videoItems = recordings.items.prefix(12).map(MediaItem.video)
        return Array((photoItems + videoItems).sorted { $0.createdAt > $1.createdAt }.prefix(12))
    }

    private func route(for item: MediaItem) -> MediaRoute {
        switch item {
        case .photo(let photo): return .photo(photo.id)
        case .video(let video): return .video(video)
        }
    }

    private var continueScript: Script? {
        recentScripts
            .filter { $0.lastPromptedAt != nil }
            .max { ($0.lastPromptedAt ?? .distantPast) < ($1.lastPromptedAt ?? .distantPast) }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Hello"
        }
    }
}

/// Screens pushed from the Studio tab.
enum StudioRoute: Hashable {
    case looks
}

/// A large, tappable entry to one of the cameras or the prompter.
private struct CaptureTile: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let colors: [Color]
    let height: CGFloat
    let action: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Text(title)
                    .font(.title2.bold())
                Text(subtitle)
                    .font(.subheadline)
                    .opacity(0.85)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
        .buttonStyle(TilePressStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
    }
}

/// Shrinks a tile slightly while it's held.
private struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
