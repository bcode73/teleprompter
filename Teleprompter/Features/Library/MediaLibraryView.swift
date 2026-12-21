import PhotosUI
import SwiftUI
import TeleprompterCore
import UniformTypeIdentifiers

/// A photo or a video in the unified library.
enum MediaItem: Identifiable, Hashable {
    case photo(PhotoItem)
    case video(RecordingItem)

    var id: UUID {
        switch self {
        case .photo(let item): return item.id
        case .video(let item): return item.id
        }
    }

    var createdAt: Date {
        switch self {
        case .photo(let item): return item.createdAt
        case .video(let item): return item.createdAt
        }
    }
}

/// Where a library item opens.
enum MediaRoute: Hashable {
    case photo(UUID)
    case video(RecordingItem)
}

extension View {
    /// Registers the photo and video detail screens for `MediaRoute` values.
    func mediaDestinations() -> some View {
        navigationDestination(for: MediaRoute.self) { route in
            switch route {
            case .photo(let id):
                PhotoDetailView(itemID: id)
            case .video(let item):
                VideoDetailView(item: item)
            }
        }
    }
}

/// Every photo and video made or imported in the app, newest first, in
/// one grid. Files are stored once; edits are kept alongside them.
struct MediaLibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all, photos, videos
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All"
            case .photos: return "Photos"
            case .videos: return "Videos"
            }
        }
    }

    @Environment(PhotoLibrary.self) private var photos
    @Environment(RecordingLibrary.self) private var videos

    @AppStorage("library.filter") private var filter: Filter = .all
    @State private var pendingDeletion: MediaItem?
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showsFileImporter = false
    @State private var isImporting = false
    @State private var message: StatusMessage?
    @State private var showsStorage = false

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 2)]

    private var items: [MediaItem] {
        var all: [MediaItem] = []
        if filter != .videos { all += photos.items.map(MediaItem.photo) }
        if filter != .photos { all += videos.items.map(MediaItem.video) }
        return all.sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        Group {
            if !photos.isLoaded || !videos.isLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(items) { item in
                            NavigationLink(value: route(for: item)) {
                                MediaTile(item: item)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { contextMenu(for: item) }
                        }
                    }
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, Theme.Spacing.l)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.xs)
            .background(.bar)
        }
        .safeAreaInset(edge: .bottom) {
            if let message {
                StatusBanner(message: message)
                    .padding(.bottom, Theme.Spacing.s)
                    .onTapGesture { self.message = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: message)
        .task(id: message?.id) {
            guard message != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { message = nil }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showsStorage = true
                } label: {
                    Label("Storage", systemImage: "internaldrive")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                importMenu
            }
        }
        .mediaDestinations()
        .refreshable {
            await photos.load()
            await videos.load()
        }
        .onChange(of: pickedPhotos) { _, picked in
            guard !picked.isEmpty else { return }
            Task { await importPicked(picked) }
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                message = StatusMessage(text: error.localizedDescription, isError: true)
            }
        }
        .confirmationDialog(
            deletionTitle,
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { item in
            Button("Delete", role: .destructive) { delete(item) }
        } message: { item in
            Text(deletionMessage(for: item))
        }
        .sheet(isPresented: $showsStorage) {
            NavigationStack {
                StorageView()
            }
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Pieces

    private var emptyState: some View {
        ContentUnavailableView {
            Label(filter == .videos ? "No Videos Yet" : filter == .photos ? "No Photos Yet" : "Nothing Here Yet", systemImage: "photo.stack")
        } description: {
            Text("Photos and videos you take in \(Branding.appName), or import, appear here. They stay on this device unless you save or share them.")
        } actions: {
            importMenu
                .buttonStyle(.borderedProminent)
        }
    }

    private var importMenu: some View {
        Menu {
            PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 20, matching: .images, preferredItemEncoding: .current) {
                Label("From Photos", systemImage: "photo.on.rectangle")
            }
            Button {
                showsFileImporter = true
            } label: {
                Label("From Files", systemImage: "folder")
            }
        } label: {
            if isImporting {
                ProgressView()
            } else {
                Label("Import Photos", systemImage: "square.and.arrow.down.on.square")
            }
        }
        .disabled(isImporting)
    }

    @ViewBuilder
    private func contextMenu(for item: MediaItem) -> some View {
        if case .video(let video) = item {
            ShareLink(item: videos.url(for: video)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        Button(role: .destructive) {
            pendingDeletion = item
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func route(for item: MediaItem) -> MediaRoute {
        switch item {
        case .photo(let photo): return .photo(photo.id)
        case .video(let video): return .video(video)
        }
    }

    private var summary: String {
        let photoCount = photos.items.count
        let videoCount = videos.items.count
        let photoText = "\(photoCount) \(photoCount == 1 ? "photo" : "photos")"
        let videoText = "\(videoCount) \(videoCount == 1 ? "video" : "videos")"
        return "\(photoText) · \(videoText) · \(DurationFormatting.fileSize(photos.totalSize + videos.totalSize))"
    }

    // MARK: - Deleting

    private var deletionTitle: String {
        if case .video = pendingDeletion { return "Delete this video?" }
        return "Delete this photo?"
    }

    private func deletionMessage(for item: MediaItem) -> String {
        let saved: Bool
        let noun: String
        switch item {
        case .photo(let photo):
            saved = photo.savedToPhotos
            noun = "photo"
        case .video(let video):
            saved = video.savedToPhotos
            noun = "video"
        }
        return saved
            ? "It will be removed from this app. The copy in your photo library is not affected."
            : "This \(noun) hasn't been saved to Photos. Deleting it can't be undone."
    }

    private func delete(_ item: MediaItem) {
        switch item {
        case .photo(let photo):
            do {
                try withAnimation { try photos.delete(photo) }
            } catch {
                message = StatusMessage(text: "The photo couldn't be deleted. \(error.localizedDescription)", isError: true)
            }
        case .video(let video):
            withAnimation { videos.delete(video) }
        }
    }

    // MARK: - Importing

    private func importPicked(_ picked: [PhotosPickerItem]) async {
        isImporting = true
        defer {
            isImporting = false
            pickedPhotos = []
        }
        var imported = 0
        var failed = 0
        for item in picked {
            do {
                guard let file = try await item.loadTransferable(type: ImportedImageFile.self) else {
                    failed += 1
                    continue
                }
                do {
                    _ = try photos.importPhoto(movingFileAt: file.url)
                    imported += 1
                } catch {
                    try? FileManager.default.removeItem(at: file.url)
                    failed += 1
                }
            } catch {
                failed += 1
            }
        }
        reportImport(imported: imported, failed: failed)
    }

    private func importFiles(_ urls: [URL]) {
        var imported = 0
        var failed = 0
        for url in urls {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let file = try ImportedImageFile(copying: url)
                do {
                    _ = try photos.importPhoto(movingFileAt: file.url)
                    imported += 1
                } catch {
                    try? FileManager.default.removeItem(at: file.url)
                    failed += 1
                }
            } catch {
                failed += 1
            }
        }
        reportImport(imported: imported, failed: failed)
    }

    private func reportImport(imported: Int, failed: Int) {
        if imported > 0, filter == .videos {
            filter = .all
        }
        switch (imported, failed) {
        case (_, 0):
            message = StatusMessage(text: "Imported \(imported) \(imported == 1 ? "photo" : "photos"). Edits never change them.", isError: false)
        case (0, _):
            message = StatusMessage(text: "The \(failed == 1 ? "photo" : "photos") couldn't be imported. Only HEIF, JPEG, PNG, TIFF and DNG photos are supported, and there must be free storage.", isError: true)
        default:
            message = StatusMessage(text: "Imported \(imported); \(failed) couldn't be imported.", isError: true)
        }
    }
}

// MARK: - Tiles

/// A square thumbnail: photos with their edits, videos with their length.
struct MediaTile: View {
    let item: MediaItem

    @Environment(PhotoLibrary.self) private var photos
    @Environment(RecordingLibrary.self) private var videos
    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements
    @State private var thumbnail: UIImage?

    var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    Image(systemName: isVideo ? "video.fill" : "photo")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) { badges }
            .contentShape(Rectangle())
            .task(id: loadKey) { await loadThumbnail() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
    }

    private var isVideo: Bool {
        if case .video = item { return true }
        return false
    }

    private var look: ResolvedLook? {
        guard case .photo(let photo) = item else { return nil }
        return looks.resolve(entitlements.access.sanitized(looks.library.validated(photo.recipe.look)))
    }

    private var loadKey: PhotoRenderKey? {
        guard case .photo(let photo) = item else { return nil }
        return PhotoRenderKey(recipe: photo.recipe, look: look)
    }

    @ViewBuilder
    private var badges: some View {
        HStack(spacing: 4) {
            switch item {
            case .photo(let photo):
                if photo.isRAW { badge("RAW") }
                if photo.isEdited {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2.weight(.bold))
                }
            case .video(let video):
                Image(systemName: "video.fill")
                    .font(.caption2)
                Text(DurationFormatting.clock(video.duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 2)
        .padding(5)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .heavy))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3))
    }

    private var accessibilityText: String {
        switch item {
        case .photo(let photo):
            let date = photo.createdAt.formatted(date: .abbreviated, time: .shortened)
            return "Photo, \(date)\(photo.isEdited ? ", edited" : "")\(photo.isRAW ? ", RAW" : "")"
        case .video(let video):
            let date = video.createdAt.formatted(date: .abbreviated, time: .shortened)
            return "Video, \(DurationFormatting.clock(video.duration)), \(date)"
        }
    }

    private func loadThumbnail() async {
        switch item {
        case .photo(let photo):
            let look = self.look
            if let cached = photos.cachedThumbnail(for: photo, look: look) {
                thumbnail = cached
                return
            }
            let image = await photos.thumbnail(for: photo, look: look)
            withAnimation(.easeOut(duration: 0.2)) { thumbnail = image }
        case .video(let video):
            if let cached = videos.cachedThumbnail(for: video) {
                thumbnail = cached
                return
            }
            let image = await videos.thumbnail(for: video)
            withAnimation(.easeOut(duration: 0.2)) { thumbnail = image }
        }
    }
}

/// What a photo's rendering depends on: its edits and the look they use.
struct PhotoRenderKey: Hashable {
    let recipe: PhotoEditRecipe
    let look: ResolvedLook?
}
