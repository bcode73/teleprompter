import Foundation
import TeleprompterCore
import UniformTypeIdentifiers

/// Imported `.cube` LUT files, kept on the device in Application
/// Support/LUTs, one file per LUT named by its ID. Tables are parsed on
/// first use and cached; renderers may load from any thread.
final class LUTStore: @unchecked Sendable {

    enum ImportError: LocalizedError {
        case unreadable
        case invalid(CubeLUT.ParseError)
        case libraryFull

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The file couldn't be opened."
            case .invalid(let error): return "This isn't a LUT the app can use. \(error.description)"
            case .libraryFull: return "You've imported the maximum of \(LookLibrary.maximumImportedLUTs) LUTs. Delete one to import another."
            }
        }
    }

    /// The `.cube` file type, for the document picker.
    static let cubeType = UTType(filenameExtension: "cube", conformingTo: .data) ?? .data

    let directory: URL
    private let lock = NSLock()
    private var cache: [UUID: CubeLUT] = [:]

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory.appendingPathComponent("LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).cube")
    }

    /// Reads and validates a `.cube` file (from the Files app or any URL)
    /// and stores a copy under `id`. Returns the parsed table and a name
    /// for it (the file's TITLE, or its file name).
    func importFile(at url: URL, id: UUID) throws -> (lut: CubeLUT, name: String) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { throw ImportError.unreadable }
        let lut = try store(data, id: id)
        let name = lut.title ?? url.deletingPathExtension().lastPathComponent
        return (lut, name)
    }

    /// Validates a `.cube` file's contents (for example a downloaded pack
    /// LUT) and stores them under `id`.
    @discardableResult
    func store(_ data: Data, id: UUID) throws -> CubeLUT {
        let lut: CubeLUT
        do {
            lut = try CubeLUT(data: data)
        } catch let error as CubeLUT.ParseError {
            throw ImportError.invalid(error)
        }
        try data.write(to: fileURL(for: id), options: .atomic)
        remember(lut, for: id)
        return lut
    }

    /// The table for an imported LUT, or nil if its file is missing or broken.
    func load(_ id: UUID) -> CubeLUT? {
        if let cached = lock.withLock({ cache[id] }) { return cached }
        guard let data = try? Data(contentsOf: fileURL(for: id)),
              let lut = try? CubeLUT(data: data) else { return nil }
        remember(lut, for: id)
        return lut
    }

    /// Keeps recently used tables in memory, but only a few: a big LUT pack
    /// would otherwise hold hundreds of megabytes.
    private func remember(_ lut: CubeLUT, for id: UUID) {
        lock.withLock {
            if cache[id] == nil, cache.count >= Self.cacheLimit, let evicted = cache.keys.first {
                cache[evicted] = nil
            }
            cache[id] = lut
        }
    }

    private static let cacheLimit = 16

    func delete(_ id: UUID) {
        lock.withLock { cache[id] = nil }
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    /// Removes files that no longer belong to a LUT in the library.
    func removeFiles(notIn ids: Set<UUID>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "cube" {
            if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), ids.contains(id) { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    var totalSize: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}
