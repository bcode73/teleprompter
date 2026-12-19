import AVFoundation
import Observation
import UIKit
import TeleprompterCore

/// The app's local library of recorded videos.
///
/// Videos are stored in Documents/Recordings (visible in the Files app under
/// On My iPhone › Teleprompter). A small JSON index in Application Support
/// keeps metadata such as the script title and whether the video was saved
/// to Photos. On load, the index is reconciled with the folder, so videos
/// removed or added through the Files app are handled.
@MainActor
@Observable
final class RecordingLibrary {

    /// Details known when a recording finishes.
    struct Draft: Sendable {
        var duration: TimeInterval
        var pixelWidth: Int
        var pixelHeight: Int
        var frameRate: Int
        var scriptTitle: String?
    }

    private(set) var items: [RecordingItem] = []
    private(set) var isLoaded = false
    private(set) var lastError: String?

    let recordingsDirectory: URL
    private let indexURL: URL
    private let thumbnailsDirectory: URL
    private let temporaryDirectory: URL
    private let thumbnailCache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var thumbnailTasks: [UUID: Task<UIImage?, Never>] = [:]

    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    /// - Parameter rootDirectory: Overrides the system directories (tests).
    init(rootDirectory: URL? = nil) {
        let fileManager = FileManager.default
        if let root = rootDirectory {
            recordingsDirectory = root.appendingPathComponent("Recordings", isDirectory: true)
            indexURL = root.appendingPathComponent("recordings-index.json")
            thumbnailsDirectory = root.appendingPathComponent("Thumbnails", isDirectory: true)
            temporaryDirectory = root.appendingPathComponent("Temporary", isDirectory: true)
        } else {
            recordingsDirectory = URL.documentsDirectory.appendingPathComponent("Recordings", isDirectory: true)
            indexURL = URL.applicationSupportDirectory.appendingPathComponent("recordings-index.json")
            thumbnailsDirectory = URL.cachesDirectory.appendingPathComponent("Thumbnails", isDirectory: true)
            temporaryDirectory = fileManager.temporaryDirectory.appendingPathComponent("Recording", isDirectory: true)
        }
        for directory in [recordingsDirectory, thumbnailsDirectory, temporaryDirectory, indexURL.deletingLastPathComponent()] {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        thumbnailCache.countLimit = 200
    }

    func url(for item: RecordingItem) -> URL {
        recordingsDirectory.appendingPathComponent(item.fileName)
    }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.fileSize } }

    // MARK: - Loading

    func load() async {
        let fileManager = FileManager.default
        var index = readIndex()

        let files = (try? fileManager.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let videoFiles = files.filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
        let fileNames = Set(videoFiles.map(\.lastPathComponent))

        // Forget entries whose file was deleted outside the app.
        index.removeAll { !fileNames.contains($0.fileName) }

        // Adopt videos that were added outside the app (e.g. via Files).
        let known = Set(index.map(\.fileName))
        for file in videoFiles where !known.contains(file.lastPathComponent) {
            if let item = await Self.makeItem(forExistingFile: file) {
                index.append(item)
            }
        }

        // Refresh sizes, which can change if a file was replaced.
        for i in index.indices {
            let fileURL = recordingsDirectory.appendingPathComponent(index[i].fileName)
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                index[i].fileSize = Int64(size)
            }
        }

        items = index.sorted { $0.createdAt > $1.createdAt }
        isLoaded = true
        writeIndex()
        removeOrphanedTemporaryFiles()
    }

    // MARK: - Adding

    /// A fresh location for an in-progress recording.
    func makeTemporaryRecordingURL() -> URL {
        temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
    }

    /// Moves a finished recording into the library.
    @discardableResult
    func addRecording(from temporaryURL: URL, draft: Draft) throws -> RecordingItem {
        let fileManager = FileManager.default
        let createdAt = Date.now
        let destination = uniqueDestination(for: createdAt)
        try fileManager.moveItem(at: temporaryURL, to: destination)

        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let item = RecordingItem(
            id: UUID(),
            fileName: destination.lastPathComponent,
            createdAt: createdAt,
            duration: draft.duration,
            pixelWidth: draft.pixelWidth,
            pixelHeight: draft.pixelHeight,
            frameRate: draft.frameRate,
            fileSize: Int64(size),
            scriptTitle: draft.scriptTitle,
            savedToPhotos: false
        )
        items.insert(item, at: 0)
        writeIndex()
        return item
    }

    /// A fresh location for an export in progress.
    func makeTemporaryExportURL() -> URL {
        temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-edit.mov")
    }

    /// Replaces a video's file with an edited version, keeping its place in
    /// the library. Only called after the user confirmed it.
    @discardableResult
    func replaceVideo(of item: RecordingItem, with editedURL: URL, draft: Draft) throws -> RecordingItem {
        let destination = url(for: item)
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: editedURL)
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        var updated = self.item(withID: item.id) ?? item
        updated.duration = draft.duration
        updated.pixelWidth = draft.pixelWidth
        updated.pixelHeight = draft.pixelHeight
        updated.frameRate = draft.frameRate
        updated.fileSize = Int64(size)
        // The copy in Photos (if any) is the old version.
        updated.savedToPhotos = false
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = updated
        }
        try? FileManager.default.removeItem(at: thumbnailURL(for: item))
        thumbnailCache.removeObject(forKey: item.id.uuidString as NSString)
        writeIndex()
        return updated
    }

    func markSavedToPhotos(_ item: RecordingItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].savedToPhotos = true
        writeIndex()
    }

    func item(withID id: UUID) -> RecordingItem? {
        items.first { $0.id == id }
    }

    // MARK: - Saving to Photos

    func saveToPhotos(_ item: RecordingItem) async throws {
        try await PhotoLibrarySaver.saveVideo(at: url(for: item))
        markSavedToPhotos(item)
    }

    // MARK: - Deleting

    func delete(_ item: RecordingItem) {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url(for: item))
        try? fileManager.removeItem(at: thumbnailURL(for: item))
        thumbnailCache.removeObject(forKey: item.id.uuidString as NSString)
        items.removeAll { $0.id == item.id }
        writeIndex()
    }

    func deleteAll() {
        for item in items {
            delete(item)
        }
    }

    // MARK: - Thumbnails

    func cachedThumbnail(for item: RecordingItem) -> UIImage? {
        thumbnailCache.object(forKey: item.id.uuidString as NSString)
    }

    func thumbnail(for item: RecordingItem) async -> UIImage? {
        let key = item.id.uuidString as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        if let running = thumbnailTasks[item.id] { return await running.value }

        let videoURL = url(for: item)
        let fileURL = thumbnailURL(for: item)
        let duration = item.duration
        let task = Task<UIImage?, Never> {
            if let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data) {
                return image
            }
            return await Self.generateThumbnail(videoURL: videoURL, duration: duration, saveTo: fileURL)
        }
        thumbnailTasks[item.id] = task
        let image = await task.value
        thumbnailTasks[item.id] = nil
        if let image { thumbnailCache.setObject(image, forKey: key) }
        return image
    }

    private nonisolated static func generateThumbnail(videoURL: URL, duration: TimeInterval, saveTo fileURL: URL) async -> UIImage? {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        let seconds = duration > 1 ? 0.5 : 0
        do {
            let result = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
            let image = UIImage(cgImage: result.image)
            if let data = image.jpegData(compressionQuality: 0.8) {
                try? data.write(to: fileURL, options: .atomic)
            }
            return image
        } catch {
            return nil
        }
    }

    private func thumbnailURL(for item: RecordingItem) -> URL {
        thumbnailsDirectory.appendingPathComponent("\(item.id.uuidString).jpg")
    }

    // MARK: - Storage

    /// Free space on the device, in bytes, for decisions like "is there room
    /// to start a recording?".
    nonisolated static func availableCapacity() -> Int64? {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: - Private

    private func uniqueDestination(for date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Teleprompter \(formatter.string(from: date))"
        var candidate = recordingsDirectory.appendingPathComponent("\(base).mov")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = recordingsDirectory.appendingPathComponent("\(base) \(counter).mov")
            counter += 1
        }
        return candidate
    }

    private func readIndex() -> [RecordingItem] {
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([RecordingItem].self, from: data)) ?? []
    }

    private func writeIndex() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(items)
            try data.write(to: indexURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Couldn't update the recordings index: \(error.localizedDescription)"
        }
    }

    /// Recordings interrupted by a crash leave files in the temporary folder.
    private func removeOrphanedTemporaryFiles() {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(at: temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date.now.addingTimeInterval(-24 * 3600)
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    private nonisolated static func makeItem(forExistingFile url: URL) async -> RecordingItem? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        var width = 0
        var height = 0
        var frameRate = 0
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let properties = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate) {
            let (size, transform, nominalRate) = properties
            let rect = CGRect(origin: .zero, size: size).applying(transform)
            width = Int(abs(rect.width).rounded())
            height = Int(abs(rect.height).rounded())
            frameRate = Int(nominalRate.rounded())
        }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        return RecordingItem(
            id: UUID(),
            fileName: url.lastPathComponent,
            createdAt: values?.creationDate ?? .now,
            duration: duration.seconds.isFinite ? duration.seconds : 0,
            pixelWidth: width,
            pixelHeight: height,
            frameRate: frameRate,
            fileSize: Int64(values?.fileSize ?? 0),
            scriptTitle: nil,
            savedToPhotos: false
        )
    }
}
