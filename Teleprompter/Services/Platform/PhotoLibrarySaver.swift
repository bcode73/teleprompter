import Foundation
import Photos

/// Saves photos and videos to the user's Photos library using add-only
/// access, so the app never needs (or asks for) permission to read the
/// library. Every save creates a new item; nothing in Photos is changed.
enum PhotoLibrarySaver {

    enum SaveError: LocalizedError {
        case notAuthorized
        case fileMissing

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "\(Branding.appName) doesn't have permission to add to Photos. You can allow it in Settings › Privacy & Security › Photos."
            case .fileMissing:
                return "The file could not be found."
            }
        }
    }

    static var authorizationStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .addOnly)
    }

    static func requestAuthorization() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }

    static func saveVideo(at url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw SaveError.fileMissing }
        try await ensureAuthorized()

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .video, fileURL: url, options: options)
        }
    }

    /// Saves a photo as a new item. A RAW original can be attached, so
    /// Photos shows the finished picture and keeps the RAW file with it.
    static func savePhoto(at url: URL, rawAlternate: URL? = nil) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw SaveError.fileMissing }
        try await ensureAuthorized()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .photo, fileURL: url, options: options)
            if let rawAlternate {
                let rawOptions = PHAssetResourceCreationOptions()
                rawOptions.shouldMoveFile = false
                request.addResource(with: .alternatePhoto, fileURL: rawAlternate, options: rawOptions)
            }
        }
    }

    private static func ensureAuthorized() async throws {
        var status = authorizationStatus
        if status == .notDetermined {
            status = await requestAuthorization()
        }
        guard status == .authorized || status == .limited else { throw SaveError.notAuthorized }
    }
}
