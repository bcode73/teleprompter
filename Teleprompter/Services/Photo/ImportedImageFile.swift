import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// An image picked in the Photos picker or the Files app, received as a
/// file (never read into memory) in a temporary folder, ready to be moved
/// into the library.
struct ImportedImageFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try Self(copying: received.file)
        }
    }

    /// Copies a file the app may only read for a moment (the picker's copy,
    /// or a security-scoped file from Files) into its own temporary folder.
    init(copying source: URL) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoImports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("\(UUID().uuidString)-\(source.lastPathComponent)")
        try FileManager.default.copyItem(at: source, to: destination)
        url = destination
    }
}
