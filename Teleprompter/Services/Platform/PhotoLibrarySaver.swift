import Foundation
import Photos

/// Saves videos to the user's Photos library using add-only access, so the
/// app never needs (or asks for) permission to read the library.
enum PhotoLibrarySaver {

    enum SaveError: LocalizedError {
        case notAuthorized
        case fileMissing

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Teleprompter doesn't have permission to add videos to Photos. You can allow it in Settings › Privacy & Security › Photos."
            case .fileMissing:
                return "The video file could not be found."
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

        var status = authorizationStatus
        if status == .notDetermined {
            status = await requestAuthorization()
        }
        guard status == .authorized || status == .limited else { throw SaveError.notAuthorized }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(with: .video, fileURL: url, options: options)
        }
    }
}
