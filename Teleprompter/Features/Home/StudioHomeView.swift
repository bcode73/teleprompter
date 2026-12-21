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
    @State private var showsGalleryGrade = false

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

                galleryGradeCard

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
        .fullScreenCover(isPresented: $showsGalleryGrade) {
            GalleryGradeView()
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
                image: "TilePhoto",
                height: 170,
                readoutLeading: "ƒ1.8  1/125  ISO 200",
                readoutTrailing: "4:3  HEIF",
                showsRec: false
            ) {
                openPhotoCamera()
            }
            HStack(spacing: Theme.Spacing.s) {
                CaptureTile(
                    title: "Video",
                    subtitle: "Record with a look",
                    image: "TileVideo",
                    height: 150,
                    readoutLeading: "REC",
                    readoutTrailing: "4K  24",
                    showsRec: true
                ) {
                    openVideoCamera()
                }
                CaptureTile(
                    title: "Prompter",
                    subtitle: "Read on camera",
                    image: "TilePrompter",
                    height: 150,
                    readoutLeading: "140 WPM",
                    readoutTrailing: "",
                    showsRec: false
                ) {
                    selectedTab = .prompter
                }
            }
        }
    }

    /// Grade photos from the gallery with any look.
    private var galleryGradeCard: some View {
        Button {
            showsGalleryGrade = true
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: "photo.stack")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 44)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Grade from Gallery")
                        .font(.headline)
                    Text("Apply a look or LUT to your photos")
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
        .accessibilityHint("Pick photos and apply a look to all of them")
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

/// A large, tappable entry to one of the cameras or the prompter: a photo
/// with a light viewfinder readout. The photos are from Unsplash, see
/// docs/IMAGE_CREDITS.md.
struct CaptureTile: View {
    let title: String
    let subtitle: String
    let image: String
    let height: CGFloat
    let readoutLeading: String
    let readoutTrailing: String
    let showsRec: Bool
    let action: () -> Void

    @State private var taps = 0

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
    }

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            ZStack(alignment: .bottomLeading) {
                Color.black
                Image(image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .accessibilityHidden(true)
                ViewfinderCorners(inset: 16, length: 12)
                    .opacity(0.8)
                // Readout along the top.
                HStack(spacing: 6) {
                    if showsRec { RecDot() }
                    HUDText(text: readoutLeading)
                    Spacer(minLength: 4)
                    HUDText(text: readoutTrailing)
                }
                .padding(.horizontal, 22)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 18)
                // Title over a dark fade at the bottom.
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title2.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(subtitle)
                        .font(.footnote.weight(.medium))
                        .opacity(0.85)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(TilePressStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
        .accessibilityAddTraits(.isButton)
    }
}

/// One look shown on a sample frame.
struct LookSample: Identifiable {
    let id: String
    let name: String
    let scene: CinematicScene
    let saturation: Double
    let tint: Color
    let contrast: Double

    static let all: [LookSample] = [
        LookSample(id: "teal", name: "Teal & Orange", scene: .night, saturation: 1.2, tint: Color(red: 0.2, green: 0.6, blue: 0.7), contrast: 1.15),
        LookSample(id: "golden", name: "Golden", scene: .goldenHour, saturation: 1.1, tint: Color(red: 1.0, green: 0.7, blue: 0.3), contrast: 1.05),
        LookSample(id: "noir", name: "Noir", scene: .goldenHour, saturation: 0, tint: .clear, contrast: 1.25),
        LookSample(id: "faded", name: "Faded Film", scene: .goldenHour, saturation: 0.6, tint: Color(red: 0.6, green: 0.7, blue: 0.65), contrast: 0.85)
    ]
}

struct LookSampleFrame: View {
    let sample: LookSample
    var showsName = true

    var body: some View {
        VStack(spacing: 4) {
            CinematicBackdrop(scene: sample.scene)
                .saturation(sample.saturation)
                .contrast(sample.contrast)
                .overlay { sample.tint.opacity(0.18).blendMode(.softLight) }
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            if showsName {
                Text(sample.name)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// Shrinks a tile slightly while it's held.
struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
