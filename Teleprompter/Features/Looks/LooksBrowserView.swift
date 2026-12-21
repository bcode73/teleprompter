import CoreImage
import SwiftUI
import TeleprompterCore

/// Browse every look on a large preview and choose the default look for
/// new photos or new videos. Favourites, saved looks and imported LUTs are
/// managed here too, through the same picker the cameras use.
struct LooksBrowserView: View {
    enum Target: String, CaseIterable, Identifiable {
        case photos, videos
        var id: String { rawValue }
        var title: String { self == .photos ? "Photos" : "Videos" }
        /// Matches where each camera applies looks.
        var colorSpace: CGColorSpace {
            self == .photos ? GradingContext.photoColorSpace : GradingContext.displayColorSpace
        }
    }

    enum PreviewSource: Hashable {
        case sample
        case latestPhoto(UUID)
    }

    @Environment(PreferencesStore.self) private var preferences
    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(PhotoLibrary.self) private var photos

    @AppStorage("looks.browser.target") private var target: Target = .photos
    @State private var previewSource: PreviewSource = .sample
    @State private var hasChosenSource = false
    @State private var baseImage: CGImage?
    /// Counts loaded base images, so renders follow a change of picture.
    @State private var imageGeneration = 0
    @State private var preview: UIImage?
    @State private var isComparing = false

    private var selection: LookSelection {
        target == .photos ? preferences.preferences.photo.look : preferences.preferences.look
    }

    private var resolvedLook: ResolvedLook? {
        looks.resolve(entitlements.access.sanitized(looks.library.validated(selection)))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Theme.Spacing.xxs) {
                Picker("Default look for", selection: $target) {
                    ForEach(Target.allCases) { target in
                        Text(target.title).tag(target)
                    }
                }
                .pickerStyle(.segmented)
                Text(target == .photos
                     ? "New photos use this look. Each photo's look can be changed later."
                     : "New videos are recorded with this look.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.xs)

            previewArea

            LookPickerView(
                selection: selection,
                onChange: setSelection,
                thumbnailSource: { baseImage },
                isComparing: isComparing,
                onCompareChange: { isComparing = $0 },
                colorSpace: target.colorSpace
            )
            .id(PickerIdentity(target: target, imageGeneration: imageGeneration))
            .background(.bar)
        }
        .navigationTitle("Looks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Preview On", selection: $previewSource) {
                        Label("Sample Scene", systemImage: "photo.artframe").tag(PreviewSource.sample)
                        if let latest = photos.items.first {
                            Label("Latest Photo", systemImage: "photo").tag(PreviewSource.latestPhoto(latest.id))
                        }
                    }
                } label: {
                    Label("Preview On", systemImage: "photo.on.rectangle")
                }
            }
        }
        .task {
            if !hasChosenSource {
                hasChosenSource = true
                if let latest = photos.items.first {
                    previewSource = .latestPhoto(latest.id)
                }
            }
        }
        .task(id: previewSource) { await loadBaseImage() }
        .task(id: RenderKey(look: isComparing ? nil : resolvedLook, target: target, imageGeneration: imageGeneration)) {
            await renderPreview()
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private var previewArea: some View {
        ZStack {
            Color.black
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("Preview of \(looks.title(for: selection))")
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .overlay(alignment: .topLeading) {
            if isComparing || resolvedLook == nil {
                Text("Original")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(Theme.Spacing.s)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if previewSource == .sample {
                Text("Sample scene")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(Theme.Spacing.s)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 40) {
        } onPressingChanged: { pressing in
            isComparing = pressing
        }
        .accessibilityHint("Touch and hold to see the original.")
    }

    // MARK: - Actions

    private func setSelection(_ new: LookSelection) {
        let allowed = entitlements.access.sanitized(looks.library.validated(new))
        switch target {
        case .photos: preferences.preferences.photo.look = allowed
        case .videos: preferences.preferences.look = allowed
        }
    }

    private func loadBaseImage() async {
        switch previewSource {
        case .sample:
            baseImage = await Task.detached(priority: .userInitiated) {
                let scene = LookSampleScene.image(size: CGSize(width: 900, height: 1200))
                return GradingContext.context.createCGImage(scene, from: scene.extent, format: .RGBA8, colorSpace: GradingContext.displayColorSpace)
            }.value
            imageGeneration += 1
        case .latestPhoto(let id):
            guard let item = photos.item(withID: id) else {
                previewSource = .sample
                return
            }
            let url = photos.url(for: item)
            let image = await Task.detached(priority: .userInitiated) {
                PhotoRenderer.loadPreview(at: url, maxPixelSize: 1600).flatMap(PhotoRenderer.makeCGImage)
            }.value
            if let image {
                baseImage = image
                imageGeneration += 1
            } else {
                previewSource = .sample
            }
        }
    }

    private func renderPreview() async {
        guard let baseImage else { return }
        let look = isComparing ? nil : resolvedLook
        let colorSpace = target.colorSpace
        let rendered = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let base = CIImage(cgImage: baseImage)
            guard let look else { return baseImage }
            let graded = GradeRenderer.render(base, look: look, colorSpace: colorSpace)
            return GradingContext.context.createCGImage(graded, from: base.extent, format: .RGBA8, colorSpace: colorSpace)
        }.value
        guard !Task.isCancelled, let rendered else { return }
        preview = UIImage(cgImage: rendered)
    }

    private struct RenderKey: Hashable {
        let look: ResolvedLook?
        let target: Target
        let imageGeneration: Int
    }

    /// Rebuilds the picker (and its thumbnails) when what it renders on changes.
    private struct PickerIdentity: Hashable {
        let target: Target
        let imageGeneration: Int
    }
}
