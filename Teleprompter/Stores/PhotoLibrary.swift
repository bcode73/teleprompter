import Foundation
import ImageIO
import Observation
import TeleprompterCore
import UIKit
import UniformTypeIdentifiers

/// The app's local library of photos.
///
/// Originals are stored once, untouched, in Documents/Photos (visible in
/// the Files app). Edits live in a JSON index in Application Support as
/// recipes, so nothing is duplicated: an edited version is only rendered
/// when it is shared or saved to Photos, into a temporary file. On load the
/// index is reconciled with the folder, like the video library.
@MainActor
@Observable
final class PhotoLibrary {

    enum LibraryError: LocalizedError {
        case unsupportedFile
        case notEnoughSpace

        var errorDescription: String? {
            switch self {
            case .unsupportedFile: return "This file isn't a photo the app can open."
            case .notEnoughSpace: return "There isn't enough free storage. Free up some space and try again."
            }
        }
    }

    private(set) var items: [PhotoItem] = []
    private(set) var isLoaded = false

    let photosDirectory: URL
    private let indexURL: URL
    private let temporaryDirectory: URL
    private let thumbnailCache = NSCache<NSString, UIImage>()

    static let photoExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "dng", "tif", "tiff"]

    /// - Parameter rootDirectory: Overrides the system directories (tests).
    init(rootDirectory: URL? = nil) {
        if let root = rootDirectory {
            photosDirectory = root.appendingPathComponent("Photos", isDirectory: true)
            indexURL = root.appendingPathComponent("photos-index.json")
            temporaryDirectory = root.appendingPathComponent("PhotoExports", isDirectory: true)
        } else {
            photosDirectory = URL.documentsDirectory.appendingPathComponent("Photos", isDirectory: true)
            indexURL = URL.applicationSupportDirectory.appendingPathComponent("photos-index.json")
            temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoExports", isDirectory: true)
        }
        for directory in [photosDirectory, temporaryDirectory, indexURL.deletingLastPathComponent()] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        thumbnailCache.countLimit = 300
    }

    func url(for item: PhotoItem) -> URL {
        photosDirectory.appendingPathComponent(item.fileName)
    }

    func item(withID id: UUID) -> PhotoItem? {
        items.first { $0.id == id }
    }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.fileSize } }

    // MARK: Loading

    func load() async {
        var index = readIndex()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: photosDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let photoFiles = files.filter { Self.photoExtensions.contains($0.pathExtension.lowercased()) }
        let names = Set(photoFiles.map(\.lastPathComponent))

        // Forget photos deleted outside the app; adopt ones added in Files.
        index.removeAll { !names.contains($0.fileName) }
        let known = Set(index.map(\.fileName))
        for file in photoFiles where !known.contains(file.lastPathComponent) {
            if let item = Self.makeItem(for: file, origin: .imported) {
                index.append(item)
            }
        }
        for i in index.indices {
            let fileURL = photosDirectory.appendingPathComponent(index[i].fileName)
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                index[i].fileSize = Int64(size)
            }
        }
        items = index.sorted { $0.createdAt > $1.createdAt }
        isLoaded = true
        writeIndex()
        removeTemporaryFiles()
    }

    // MARK: Adding

    /// Stores a newly captured or imported photo, written once from `data`.
    /// - Parameter recipe: The starting edits, made from the photo's upright
    ///   size (for example the crop for the camera's frame shape).
    @discardableResult
    func addPhoto(
        data: Data,
        fileExtension: String,
        origin: PhotoItem.Origin,
        recipe: (EditSize) -> PhotoEditRecipe = { _ in PhotoEditRecipe() },
        createdAt: Date = .now
    ) throws -> PhotoItem {
        let ext = fileExtension.lowercased()
        guard Self.photoExtensions.contains(ext) else { throw LibraryError.unsupportedFile }
        if let free = RecordingLibrary.availableCapacity(), free < Int64(data.count) + 50_000_000 {
            throw LibraryError.notEnoughSpace
        }
        let destination = uniqueDestination(for: createdAt, fileExtension: ext, prefix: Self.filePrefix(for: origin))
        try data.write(to: destination, options: .atomic)
        guard var item = Self.makeItem(for: destination, origin: origin) else {
            try? FileManager.default.removeItem(at: destination)
            throw LibraryError.unsupportedFile
        }
        item.createdAt = createdAt
        item.recipe = recipe(EditSize(width: Double(item.pixelWidth), height: Double(item.pixelHeight)))
        items.insert(item, at: 0)
        writeIndex()
        return item
    }

    /// Moves a picked or imported image file (in a temporary folder) into
    /// the library, without reading it into memory.
    @discardableResult
    func importPhoto(movingFileAt source: URL, createdAt: Date = .now) throws -> PhotoItem {
        var ext = source.pathExtension.lowercased()
        if !Self.photoExtensions.contains(ext), let detected = Self.detectedExtension(of: source) {
            ext = detected
        }
        guard Self.photoExtensions.contains(ext) else { throw LibraryError.unsupportedFile }
        // The file is moved, so it only needs room for the index.
        if let free = RecordingLibrary.availableCapacity(), free < 50_000_000 {
            throw LibraryError.notEnoughSpace
        }
        let destination = uniqueDestination(for: createdAt, fileExtension: ext, prefix: Self.filePrefix(for: .imported))
        try FileManager.default.moveItem(at: source, to: destination)
        guard var item = Self.makeItem(for: destination, origin: .imported) else {
            try? FileManager.default.removeItem(at: destination)
            throw LibraryError.unsupportedFile
        }
        item.createdAt = createdAt
        items.insert(item, at: 0)
        writeIndex()
        return item
    }

    /// Renders the photo with its edits at full resolution and adds the
    /// result as a new photo. The original and its edits are unchanged.
    @discardableResult
    func addFinishedCopy(of item: PhotoItem, look: ResolvedLook?) async throws -> PhotoItem {
        let rendered = try await renderExport(of: item, look: look)
        defer { try? FileManager.default.removeItem(at: rendered.deletingLastPathComponent()) }
        let data = try Data(contentsOf: rendered)
        return try addPhoto(data: data, fileExtension: rendered.pathExtension, origin: .edited)
    }

    // MARK: Editing

    /// Stores new edits for a photo. The original file is not touched.
    func updateRecipe(_ recipe: PhotoEditRecipe, for item: PhotoItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }), items[index].recipe != recipe else { return }
        items[index].recipe = recipe
        items[index].editedAt = .now
        items[index].savedToPhotos = false
        writeIndex()
    }

    func markSavedToPhotos(_ item: PhotoItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].savedToPhotos = true
        writeIndex()
    }

    func delete(_ item: PhotoItem) throws {
        let fileURL = url(for: item)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        items.removeAll { $0.id == item.id }
        writeIndex()
    }

    // MARK: Rendering

    /// A thumbnail already in memory, without rendering one.
    func cachedThumbnail(for item: PhotoItem, look: ResolvedLook?, maxPixelSize: Int = 360) -> UIImage? {
        thumbnailCache.object(forKey: thumbnailKey(for: item, look: look, maxPixelSize: maxPixelSize))
    }

    /// The resolved look is part of the key: editing a custom look changes
    /// what the same recipe produces.
    private func thumbnailKey(for item: PhotoItem, look: ResolvedLook?, maxPixelSize: Int) -> NSString {
        var hasher = Hasher()
        hasher.combine(item.recipe)
        hasher.combine(look)
        return "\(item.id.uuidString)-\(hasher.finalize())-\(maxPixelSize)" as NSString
    }

    /// A screen-sized rendering of the photo with its edits (not cached).
    func displayImage(for item: PhotoItem, look: ResolvedLook?, maxPixelSize: Int) async -> UIImage? {
        let url = url(for: item)
        let recipe = item.recipe
        return await Task.detached(priority: .userInitiated) {
            PhotoRenderer.thumbnail(for: url, recipe: recipe, look: look, maxPixelSize: maxPixelSize)
        }.value
    }

    /// A rendered thumbnail of the photo with its edits.
    func thumbnail(for item: PhotoItem, look: ResolvedLook?, maxPixelSize: Int = 360) async -> UIImage? {
        let key = thumbnailKey(for: item, look: look, maxPixelSize: maxPixelSize)
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        let url = url(for: item)
        let recipe = item.recipe
        let image = await Task.detached(priority: .userInitiated) {
            PhotoRenderer.thumbnail(for: url, recipe: recipe, look: look, maxPixelSize: maxPixelSize)
        }.value
        if let image { thumbnailCache.setObject(image, forKey: key) }
        return image
    }

    /// Renders the photo with its edits at full resolution into a temporary
    /// file for sharing or saving. The caller removes it when done.
    func renderExport(of item: PhotoItem, look: ResolvedLook?, format: PhotoRenderer.FileFormat = .heif) async throws -> URL {
        let source = url(for: item)
        let recipe = item.recipe
        let base = (item.fileName as NSString).deletingPathExtension
        let folder = temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try await Task.detached(priority: .userInitiated) {
            let suffix = recipe.isUnedited ? "" : " Edited"
            var destination = folder.appendingPathComponent("\(base)\(suffix).\(format.fileExtension)")
            let written = try PhotoRenderer.export(original: source, recipe: recipe, look: look, format: format, to: destination)
            if written != format {
                let renamed = folder.appendingPathComponent("\(base)\(suffix).\(written.fileExtension)")
                try FileManager.default.moveItem(at: destination, to: renamed)
                destination = renamed
            }
            return destination
        }.value
    }

    func removeTemporaryFiles() {
        let contents = (try? FileManager.default.contentsOfDirectory(at: temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in contents { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Private

    nonisolated static func filePrefix(for origin: PhotoItem.Origin) -> String {
        switch origin {
        case .captured: return "Photo"
        case .imported: return "Imported"
        case .edited: return "Edited"
        }
    }

    /// The file extension for an image file's actual format.
    nonisolated static func detectedExtension(of url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier) else { return nil }
        // Of the RAW formats only DNG is supported.
        if type.identifier == "com.adobe.raw-image" { return "dng" }
        if type.conforms(to: .rawImage) { return nil }
        return type.preferredFilenameExtension?.lowercased()
    }

    nonisolated static func makeItem(for url: URL, origin: PhotoItem.Origin) -> PhotoItem? {
        guard let size = PhotoRenderer.uprightPixelSize(at: url) else { return nil }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        return PhotoItem(
            fileName: url.lastPathComponent,
            createdAt: captureDate(of: url) ?? values?.creationDate ?? .now,
            pixelWidth: Int(size.width),
            pixelHeight: Int(size.height),
            fileSize: Int64(values?.fileSize ?? 0),
            origin: origin
        )
    }

    /// The EXIF capture date, if the file has one.
    nonisolated static func captureDate(of url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    private func uniqueDestination(for date: Date, fileExtension: String, prefix: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "\(prefix) \(formatter.string(from: date))"
        var candidate = photosDirectory.appendingPathComponent("\(base).\(fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = photosDirectory.appendingPathComponent("\(base) \(counter).\(fileExtension)")
            counter += 1
        }
        return candidate
    }

    private func readIndex() -> [PhotoItem] {
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        return (try? JSONDecoder().decode([PhotoItem].self, from: data)) ?? []
    }

    private func writeIndex() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
