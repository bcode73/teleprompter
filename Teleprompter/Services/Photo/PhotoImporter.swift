import Foundation
import PhotosUI
import SwiftUI

/// Brings photos from the Photos picker into the app's library as copies.
/// The originals in the user's photo library are never changed.
@MainActor
enum PhotoImporter {
    struct Result {
        var imported: [PhotoItem] = []
        var failed = 0
    }

    static func importPicked(_ picked: [PhotosPickerItem], into library: PhotoLibrary) async -> Result {
        var result = Result()
        for item in picked {
            do {
                guard let file = try await item.loadTransferable(type: ImportedImageFile.self) else {
                    result.failed += 1
                    continue
                }
                do {
                    result.imported.append(try library.importPhoto(movingFileAt: file.url))
                } catch {
                    try? FileManager.default.removeItem(at: file.url)
                    result.failed += 1
                }
            } catch {
                result.failed += 1
            }
        }
        return result
    }
}
