import SwiftUI
import TeleprompterCore

/// One photo, full screen with its edits, with Edit, Share, Save to
/// Photos, Save as New Photo and Delete.
struct PhotoDetailView: View {
    let itemID: UUID
    /// True when shown over the camera rather than pushed in a library.
    var showsDoneButton = false

    @Environment(PhotoLibrary.self) private var library
    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var editor: PhotoEditorModel?
    @State private var shareItem: ShareItem?
    @State private var isWorking = false
    @State private var message: StatusMessage?
    @State private var confirmsDelete = false
    @State private var confirmsRevert = false
    @State private var showsInfo = false

    private var item: PhotoItem? { library.item(withID: itemID) }

    private var look: ResolvedLook? {
        guard let item else { return nil }
        return looks.resolve(entitlements.access.sanitized(looks.library.validated(item.recipe.look)))
    }

    var body: some View {
        Group {
            if let item {
                viewer(for: item)
            } else {
                ContentUnavailableView("Photo Deleted", systemImage: "photo", description: Text("This photo is no longer in the library."))
            }
        }
        .navigationTitle(item.map { $0.createdAt.formatted(.dateTime.month(.abbreviated).day().year()) } ?? "Photo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            if item != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showsInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("Photo details")
                }
            }
        }
    }

    private func viewer(for item: PhotoItem) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            if let image {
                ZoomableImageView(image: image)
                    .ignoresSafeArea(edges: .horizontal)
                    .accessibilityLabel(item.isEdited ? "Edited photo" : "Photo")
            } else {
                ProgressView()
                    .tint(.white)
            }
            if let message {
                StatusBanner(message: message)
                    .padding(.bottom, Theme.Spacing.m)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { self.message = nil }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: message)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                shareMenu(for: item)
                Spacer()
                Button {
                    editor = PhotoEditorModel(item: item, library: library, looks: looks, entitlements: entitlements)
                } label: {
                    Label("Edit", systemImage: "slider.horizontal.3")
                }
                Spacer()
                moreMenu(for: item)
                Spacer()
                Button(role: .destructive) {
                    confirmsDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .toolbarBackground(.visible, for: .bottomBar)
        .disabled(isWorking)
        .overlay {
            if isWorking {
                ProgressView("Preparing full-resolution photo…")
                    .padding(Theme.Spacing.l)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            }
        }
        .task(id: RenderKey(recipe: item.recipe, look: look)) {
            await loadImage(for: item)
        }
        .fullScreenCover(item: $editor) { model in
            PhotoEditorView(model: model)
        }
        .sheet(item: $shareItem, onDismiss: removeShareFile) { share in
            ActivityView(items: [share.url]) {
                removeShareFile()
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showsInfo) {
            PhotoInfoSheet(item: item, lookTitle: look == nil ? nil : looks.title(for: item.recipe.look))
                .presentationDetents([.medium])
        }
        .confirmationDialog("Delete this photo?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Photo", role: .destructive) { delete(item) }
        } message: {
            Text(item.savedToPhotos
                 ? "It will be removed from this app, with its edits. The copy in your photo library is not affected."
                 : "This photo hasn't been saved to Photos. Deleting it can't be undone.")
        }
        .confirmationDialog("Revert to the original?", isPresented: $confirmsRevert, titleVisibility: .visible) {
            Button("Remove All Edits", role: .destructive) {
                library.updateRecipe(PhotoEditRecipe(), for: item)
            }
        } message: {
            Text("The look, adjustments and crop are removed. The original photo was never changed.")
        }
    }

    // MARK: - Menus

    @ViewBuilder
    private func shareMenu(for item: PhotoItem) -> some View {
        if item.isRAW {
            Menu {
                Button("Share Photo") { Task { await share(item, rawFile: false) } }
                Button("Share RAW File (DNG)") { Task { await share(item, rawFile: true) } }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        } else {
            Button {
                Task { await share(item, rawFile: false) }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func moreMenu(for item: PhotoItem) -> some View {
        Menu {
            Button {
                Task { await saveToPhotos(item) }
            } label: {
                Label(item.savedToPhotos ? "Save to Photos Again" : "Save to Photos", systemImage: "square.and.arrow.down")
            }
            if item.isEdited {
                Button {
                    Task { await saveAsNewPhoto(item) }
                } label: {
                    Label("Save as New Photo", systemImage: "plus.square.on.square")
                }
                Button(role: .destructive) {
                    confirmsRevert = true
                } label: {
                    Label("Revert to Original", systemImage: "arrow.counterclockwise")
                }
            }
        } label: {
            Label("Save", systemImage: "square.and.arrow.down")
        }
    }

    // MARK: - Actions

    private func loadImage(for item: PhotoItem) async {
        if image == nil, let cached = library.cachedThumbnail(for: item, look: look) {
            image = cached
        }
        // Sharp on any iPhone or iPad screen, and when zoomed in a little.
        let rendered = await library.displayImage(for: item, look: look, maxPixelSize: 3000)
        if let rendered {
            image = rendered
        }
    }

    private func share(_ item: PhotoItem, rawFile: Bool) async {
        if rawFile || (!item.isRAW && look == nil && !item.recipe.hasGeometryEdits) {
            // The original as it is.
            shareItem = ShareItem(url: library.url(for: item), isTemporary: false)
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let url = try await library.renderExport(of: item, look: look)
            shareItem = ShareItem(url: url, isTemporary: true)
        } catch {
            message = StatusMessage(text: error.localizedDescription, isError: true)
        }
    }

    private func removeShareFile() {
        // Rendered copies live in their own temporary folder.
        if let shareItem, shareItem.isTemporary {
            try? FileManager.default.removeItem(at: shareItem.url.deletingLastPathComponent())
        }
        shareItem = nil
    }

    private func saveToPhotos(_ item: PhotoItem) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await PhotoExporting.saveToPhotos(item, look: look, library: library)
            message = StatusMessage(text: "Saved to your photo library.", isError: false)
        } catch {
            message = StatusMessage(text: error.localizedDescription, isError: true)
        }
    }

    private func saveAsNewPhoto(_ item: PhotoItem) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await library.addFinishedCopy(of: item, look: look)
            message = StatusMessage(text: "Saved as a new photo in your library. This photo keeps its edits.", isError: false)
        } catch {
            message = StatusMessage(text: error.localizedDescription, isError: true)
        }
    }

    private func delete(_ item: PhotoItem) {
        do {
            try library.delete(item)
            dismiss()
        } catch {
            message = StatusMessage(text: "The photo couldn't be deleted. \(error.localizedDescription)", isError: true)
        }
    }
}

// MARK: - Supporting types

private struct RenderKey: Hashable {
    let recipe: PhotoEditRecipe
    let look: ResolvedLook?
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
    /// A rendered copy to delete after sharing.
    let isTemporary: Bool
}

struct StatusMessage: Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct StatusBanner: View {
    let message: StatusMessage

    var body: some View {
        Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, Theme.Spacing.m)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// The photo's details.
private struct PhotoInfoSheet: View {
    let item: PhotoItem
    let lookTitle: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("Date") {
                    Text(item.createdAt, format: .dateTime.weekday(.wide).month().day().year().hour().minute())
                }
                LabeledContent("Original", value: item.sizeDescription)
                LabeledContent("Format", value: formatTitle)
                LabeledContent("File Size", value: DurationFormatting.fileSize(item.fileSize))
                LabeledContent("Source", value: sourceTitle)
                LabeledContent("Edits", value: editsTitle)
                LabeledContent("Photos", value: item.savedToPhotos ? "Saved" : "Not saved")
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var formatTitle: String {
        let ext = (item.fileName as NSString).pathExtension.uppercased()
        return item.isRAW ? "RAW (\(ext))" : ext
    }

    private var sourceTitle: String {
        switch item.origin {
        case .captured: return "Taken in \(Branding.appName)"
        case .imported: return "Imported"
        case .edited: return "Saved from the editor"
        }
    }

    private var editsTitle: String {
        guard item.isEdited else { return "None" }
        var parts: [String] = []
        if let lookTitle { parts.append(lookTitle) }
        if item.recipe.hasGeometryEdits { parts.append("Cropped or rotated") }
        return parts.isEmpty ? "Adjusted" : parts.joined(separator: ", ")
    }
}

/// The system share sheet for files.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    /// Called when sharing finishes or is cancelled (closes the sheet).
    var onFinish: () -> Void = {}

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            onFinish()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A photo that can be pinched, panned and double-tapped to zoom.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingScrollView {
        let view = ZoomingScrollView()
        view.setImage(image)
        return view
    }

    func updateUIView(_ view: ZoomingScrollView, context: Context) {
        if view.image !== image {
            view.setImage(image)
        }
    }

    final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
        private let imageView = UIImageView()
        private(set) var image: UIImage?

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            minimumZoomScale = 1
            maximumZoomScale = 6
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            backgroundColor = .clear
            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        func setImage(_ newImage: UIImage) {
            // A sharper version of the same picture keeps the zoom.
            let keepsZoom = image.map { abs($0.size.width / $0.size.height - newImage.size.width / newImage.size.height) < 0.01 } ?? false
            image = newImage
            imageView.image = newImage
            if !keepsZoom {
                zoomScale = 1
            }
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard zoomScale == 1 else {
                centreImage()
                return
            }
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centreImage()
        }

        private func centreImage() {
            let horizontal = max(0, (bounds.width - contentSize.width) / 2)
            let vertical = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        }

        @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            if zoomScale > 1.01 {
                setZoomScale(1, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
                zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
