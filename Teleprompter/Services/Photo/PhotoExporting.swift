import Foundation
import TeleprompterCore

/// Saving and sharing photos from the library, with their edits.
@MainActor
enum PhotoExporting {

    /// Adds the photo to the user's Photos library as a new item. An
    /// unedited HEIF or JPEG is added as it is; anything else is rendered
    /// at full resolution first. A RAW original goes along with the
    /// rendered picture when the framing is unchanged, so Photos keeps the
    /// RAW file too. Nothing in the app's library changes.
    static func saveToPhotos(_ item: PhotoItem, look: ResolvedLook?, library: PhotoLibrary) async throws {
        let original = library.url(for: item)
        let needsRendering = look != nil || item.recipe.hasGeometryEdits || item.isRAW
        guard needsRendering else {
            try await PhotoLibrarySaver.savePhoto(at: original)
            library.markSavedToPhotos(item)
            return
        }
        let rendered = try await library.renderExport(of: item, look: look)
        defer { try? FileManager.default.removeItem(at: rendered.deletingLastPathComponent()) }
        let rawAlternate = item.isRAW && !item.recipe.hasGeometryEdits ? original : nil
        try await PhotoLibrarySaver.savePhoto(at: rendered, rawAlternate: rawAlternate)
        library.markSavedToPhotos(item)
    }
}
