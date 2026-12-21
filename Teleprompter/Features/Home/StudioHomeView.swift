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
        .background {
            ZStack(alignment: .top) {
                Color.black
                // A faint warm glow behind the header, like light spill.
                RadialGradient(
                    colors: [Color(red: 0.55, green: 0.28, blue: 0.12).opacity(0.35), .clear],
                    center: .top,
                    startRadius: 10,
                    endRadius: 420
                )
                .frame(height: 420)
            }
            .ignoresSafeArea()
        }
        // The studio is always dark, like a camera, whatever the app's
        // appearance setting.
        .environment(\.colorScheme, .dark)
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
            Text(Branding.appName.uppercased())
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .tracking(4)
                .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.42))
            Text(greeting)
                .font(.system(size: 34, weight: .bold, design: .serif))
            Text("What are we shooting today?")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, Theme.Spacing.l)
        .accessibilityElement(children: .combine)
    }

    private var captureTiles: some View {
        VStack(spacing: Theme.Spacing.s) {
            CaptureTile(
                title: "Photo",
                subtitle: "Cinematic looks, live",
                scene: .night,
                height: 210,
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
                    scene: .goldenHour,
                    height: 180,
                    readoutLeading: "REC",
                    readoutTrailing: "4K  24",
                    showsRec: true
                ) {
                    openVideoCamera()
                }
                CaptureTile(
                    title: "Prompter",
                    subtitle: "Read on camera",
                    scene: .stage,
                    height: 180,
                    readoutLeading: "140 WPM",
                    readoutTrailing: "",
                    showsRec: false,
                    showsScript: true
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
                ZStack {
                    ForEach(Array(LookSample.all.prefix(3).enumerated()), id: \.element.id) { index, sample in
                        LookSampleFrame(sample: sample, showsName: false)
                            .frame(width: 46)
                            .rotationEffect(.degrees(Double(index - 1) * 9))
                            .offset(x: CGFloat(index - 1) * 10)
                            .shadow(color: .black.opacity(0.5), radius: 4)
                    }
                }
                .frame(width: 78, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Grade from Gallery")
                        .font(.headline)
                    Text("\(PresetCatalog.all.count) looks and your LUTs on any photo, all at once")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.Spacing.m)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.10, blue: 0.06), Color(red: 0.05, green: 0.08, blue: 0.10)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1))
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
        .buttonStyle(TilePressStyle())
        .accessibilityLabel("Grade from Gallery")
        .accessibilityHint("Pick photos and apply a look to all of them")
    }

    private var looksCard: some View {
        NavigationLink(value: StudioRoute.looks) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Looks")
                            .font(.headline)
                        Text("Photo: \(looks.title(for: preferences.preferences.photo.look)) · Video: \(looks.title(for: preferences.preferences.look))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(LookSample.all) { sample in
                        LookSampleFrame(sample: sample)
                    }
                }
            }
            .padding(Theme.Spacing.m)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08))
            }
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
                    FilmStripPlaceholder()
                        .frame(height: 92)
                    Text("Your first shot lands here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.m)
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

/// A large, tappable entry to one of the cameras or the prompter, drawn
/// like a frame seen through a cinema camera.
struct CaptureTile: View {
    let title: String
    let subtitle: String
    let scene: CinematicScene
    let height: CGFloat
    let readoutLeading: String
    let readoutTrailing: String
    let showsRec: Bool
    var showsScript = false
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
                CinematicBackdrop(scene: scene)
                if showsScript {
                    ScriptLines()
                        .padding(.horizontal, 22)
                        .padding(.top, 42)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                LetterboxBars(height: 8)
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
                        .font(.system(size: 24, weight: .bold, design: .serif))
                    Text(subtitle)
                        .font(.footnote.weight(.medium))
                        .opacity(0.85)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 26)
                .padding(.bottom, 30)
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

/// A few prompter lines, the current one bright, on the Prompter tile.
struct ScriptLines: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Welcome back.")
                .opacity(0.35)
            Text("Today I'm showing you")
                .foregroundStyle(.white)
            Text("how I light a scene")
                .opacity(0.5)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityHidden(true)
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

/// Three empty film frames, shown before anything is recorded.
struct FilmStripPlaceholder: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.05))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08))
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 14)
            }
        }
        .padding(.horizontal, 6)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { sprockets }
        .accessibilityHidden(true)
    }

    private var sprockets: some View {
        VStack {
            holes
            Spacer()
            holes
        }
        .padding(.vertical, 4)
    }

    private var holes: some View {
        HStack(spacing: 10) {
            ForEach(0..<14, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 7, height: 5)
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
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
