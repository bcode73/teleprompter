import Foundation
import TeleprompterCore

/// A photo in the app's library: the untouched original file (in
/// Documents/Photos, visible in the Files app) and the edits made to it,
/// kept as a recipe so editing never changes the original.
struct PhotoItem: Codable, Identifiable, Hashable, Sendable {
    enum Origin: String, Codable, Sendable {
        /// Taken with the in-app camera.
        case captured
        /// Brought in from Photos or the Files app.
        case imported
        /// A finished copy saved from the editor ("Save as New Photo").
        case edited
    }

    var id: UUID
    var fileName: String
    var createdAt: Date
    /// Size of the original, upright.
    var pixelWidth: Int
    var pixelHeight: Int
    var fileSize: Int64
    var origin: Origin
    var recipe: PhotoEditRecipe
    var editedAt: Date?
    /// True once the current version has been saved to Photos.
    var savedToPhotos: Bool

    var isRAW: Bool { PhotoRenderer.isRAW(URL(fileURLWithPath: fileName)) }
    var isEdited: Bool { !recipe.isUnedited }

    var sizeDescription: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "Unknown size" }
        let megapixels = Double(pixelWidth * pixelHeight) / 1_000_000
        return String(format: "%d × %d · %.0f MP", pixelWidth, pixelHeight, megapixels.rounded())
    }

    init(id: UUID = UUID(), fileName: String, createdAt: Date, pixelWidth: Int, pixelHeight: Int, fileSize: Int64, origin: Origin, recipe: PhotoEditRecipe = PhotoEditRecipe(), editedAt: Date? = nil, savedToPhotos: Bool = false) {
        self.id = id
        self.fileName = fileName
        self.createdAt = createdAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSize = fileSize
        self.origin = origin
        self.recipe = recipe
        self.editedAt = editedAt
        self.savedToPhotos = savedToPhotos
    }
}
