import PhotosUI
import SwiftUI
import TeleprompterCore

/// Grade photos from the gallery in one go: pick photos, try any preset,
/// saved look or imported LUT on them live, then apply it to all of them.
///
/// The photos are copied into the app's library first, so the originals in
/// the user's photo library never change. The look is stored as an edit on
/// each copy (it can be changed or removed later in the photo editor), and
/// the finished pictures can be saved back to Photos as new photos.
struct GalleryGradeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PhotoLibrary.self) private var library
    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var photoIDs: [UUID] = []
    @State private var focusedID: UUID?
    @State private var selection: LookSelection = .original
    @State private var preview: UIImage?
    @State private var isImporting = false
    @State private var isComparing = false
    @State private var progress: (done: Int, total: Int)?
    @State private var applied = false
    @State private var message: StatusMessage?

    static let maximumPhotos = 30

    private var photos: [PhotoItem] { photoIDs.compactMap(library.item(withID:)) }
    private var focused: PhotoItem? { focusedID.flatMap(library.item(withID:)) ?? photos.first }

    /// The look as it can be used now (locked parts removed).
    private var usableLook: LookSelection { entitlements.access.sanitized(looks.library.validated(selection)) }
    private var resolvedLook: ResolvedLook? { looks.resolve(usableLook) }

    var body: some View {
        NavigationStack {
            Group {
                if photoIDs.isEmpty {
                    emptyState
                } else {
                    editor
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Grade from Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(applied ? "Done" : "Close") { dismiss() }
                        .disabled(progress != nil)
                }
                if !photoIDs.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: Self.maximumPhotos,
                            matching: .images,
                            preferredItemEncoding: .current
                        ) {
                            Label("Add Photos", systemImage: "plus")
                        }
                        .disabled(isImporting || progress != nil)
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPicked(items) }
        }
        .task(id: PreviewKey(id: focused?.id, look: resolvedLook, comparing: isComparing)) {
            await renderPreview()
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer()
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(LookSample.all) { LookSampleFrame(sample: $0) }
            }
            .frame(maxWidth: 360)
            VStack(spacing: Theme.Spacing.xs) {
                Text("Your photos, graded like a film")
                    .font(.system(size: 24, weight: .bold, design: .serif))
                    .multilineTextAlignment(.center)
                Text("Pick up to \(Self.maximumPhotos) photos. Try \(PresetCatalog.all.count) looks, your saved looks and your LUTs on them, then apply one to all. The originals in Photos never change.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Theme.Spacing.l)
            PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: Self.maximumPhotos,
                matching: .images,
                preferredItemEncoding: .current
            ) {
                HStack {
                    if isImporting { ProgressView().tint(.black) }
                    Label("Choose Photos", systemImage: "photo.on.rectangle.angled")
                }
                .font(.headline)
                .foregroundStyle(.black)
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, Theme.Spacing.s)
                .background(Color.white, in: Capsule())
            }
            .disabled(isImporting)
            if let message {
                StatusBanner(message: message)
                    .padding(.horizontal, Theme.Spacing.l)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Editor

    private var editor: some View {
        VStack(spacing: Theme.Spacing.s) {
            previewArea
            photoStrip
            LookPickerView(
                selection: selection,
                onChange: { newValue in
                    selection = newValue
                    applied = false
                },
                thumbnailSource: { await thumbnailSource() },
                isComparing: isComparing,
                onCompareChange: { isComparing = $0 },
                colorSpace: GradingContext.photoColorSpace
            )
            .id(focused?.id)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .padding(.horizontal, Theme.Spacing.s)
            actionBar
        }
        .padding(.bottom, Theme.Spacing.xs)
    }

    private var previewArea: some View {
        ZStack {
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .transition(.opacity)
            } else {
                ProgressView()
            }
            if isComparing {
                Text("Original")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(Theme.Spacing.s)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, Theme.Spacing.s)
        .animation(.easeInOut(duration: 0.2), value: preview)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isComparing ? "Original photo" : "Photo with \(looks.title(for: usableLook))")
    }

    private var photoStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(photos) { item in
                    GalleryThumb(item: item, look: resolvedLook, isFocused: item.id == focused?.id)
                        .onTapGesture { focusedID = item.id }
                        .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
        }
        .frame(height: 52)
    }

    private var actionBar: some View {
        VStack(spacing: Theme.Spacing.xs) {
            if let progress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                    Text("Saving \(progress.done) of \(progress.total)…")
                        .font(.footnote)
                }
                .tint(.white)
            } else if let message {
                StatusBanner(message: message)
            }
            HStack(spacing: Theme.Spacing.s) {
                Button {
                    applyToAll()
                } label: {
                    Label(photos.count == 1 ? "Apply Look" : "Apply to \(photos.count) Photos", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(progress != nil)

                if applied {
                    Button {
                        Task { await saveAllToPhotos() }
                    } label: {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(progress != nil)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    // MARK: - Work

    private struct PreviewKey: Equatable {
        let id: UUID?
        let look: ResolvedLook?
        let comparing: Bool
    }

    private func renderPreview() async {
        guard var item = focused else { preview = nil; return }
        // Show the photo with its framing edits and the look being tried.
        item.recipe.look = isComparing ? .original : usableLook
        let image = await library.displayImage(for: item, look: isComparing ? nil : resolvedLook, maxPixelSize: 1400)
        guard !Task.isCancelled else { return }
        preview = image
    }

    private func thumbnailSource() async -> CGImage? {
        guard var item = focused else { return nil }
        item.recipe.look = .original
        return await library.displayImage(for: item, look: nil, maxPixelSize: 360)?.cgImage
    }

    private func importPicked(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer {
            isImporting = false
            pickerItems = []
        }
        let room = Self.maximumPhotos - photoIDs.count
        let result = await PhotoImporter.importPicked(Array(items.prefix(max(room, 0))), into: library)
        let newIDs = result.imported.map(\.id).filter { !photoIDs.contains($0) }
        photoIDs += newIDs
        if focusedID == nil { focusedID = newIDs.first }
        applied = false
        let skipped = max(0, items.count - max(room, 0))
        if result.failed > 0 || skipped > 0 {
            var text = result.failed > 0 ? "\(result.failed) couldn't be imported. Only HEIF, JPEG, PNG, TIFF and DNG photos are supported." : ""
            if skipped > 0 { text += (text.isEmpty ? "" : " ") + "Up to \(Self.maximumPhotos) photos at a time." }
            message = StatusMessage(text: text, isError: true)
        } else {
            message = nil
        }
    }

    /// Stores the look as an edit on every copy. Framing edits are kept.
    private func applyToAll() {
        let look = usableLook
        for item in photos {
            var recipe = item.recipe
            recipe.look = look
            library.updateRecipe(recipe, for: item)
        }
        applied = true
        let count = photos.count
        message = StatusMessage(
            text: "\(looks.title(for: look)) applied to \(count) \(count == 1 ? "photo" : "photos") in your Library. Change it any time in the editor.",
            isError: false
        )
    }

    /// Saves each finished photo to the user's photo library as a new photo.
    private func saveAllToPhotos() async {
        let items = photos
        progress = (0, items.count)
        var failures = 0
        var lastError: Error?
        for (index, item) in items.enumerated() {
            let look = looks.resolve(entitlements.access.sanitized(looks.library.validated(item.recipe.look)))
            do {
                try await PhotoExporting.saveToPhotos(item, look: look, library: library)
            } catch {
                failures += 1
                lastError = error
            }
            progress = (index + 1, items.count)
        }
        progress = nil
        if failures == 0 {
            message = StatusMessage(text: "Saved \(items.count) \(items.count == 1 ? "photo" : "photos") to your photo library.", isError: false)
        } else {
            message = StatusMessage(
                text: "\(failures) of \(items.count) couldn't be saved. \(lastError?.localizedDescription ?? "")",
                isError: true
            )
        }
    }
}

/// A small thumbnail in the gallery strip, rendered with the look on trial.
private struct GalleryThumb: View {
    let item: PhotoItem
    let look: ResolvedLook?
    let isFocused: Bool

    @Environment(PhotoLibrary.self) private var library
    @State private var image: UIImage?

    var body: some View {
        Color.white.opacity(0.08)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.clear, lineWidth: 2)
            }
            .task(id: look) {
                var shown = item
                shown.recipe.look = .original
                image = await library.thumbnail(for: shown, look: look, maxPixelSize: 120)
            }
            .accessibilityLabel("Photo")
            .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}
