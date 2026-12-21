import AVFoundation
import Observation
import Photos
import Speech
import UIKit

/// The privacy permissions the app uses, with a uniform status model.
enum PermissionKind: String, CaseIterable, Identifiable {
    case camera
    case microphone
    case speechRecognition
    case photos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera: return "Camera"
        case .microphone: return "Microphone"
        case .speechRecognition: return "Speech Recognition"
        case .photos: return "Save to Photos"
        }
    }

    var systemImage: String {
        switch self {
        case .camera: return "camera.fill"
        case .microphone: return "mic.fill"
        case .speechRecognition: return "waveform"
        case .photos: return "photo.on.rectangle"
        }
    }

    var purpose: String {
        switch self {
        case .camera: return "Take photos and record videos."
        case .microphone: return "Record sound and power Voice Follow."
        case .speechRecognition: return "Voice Follow, processed on this iPhone."
        case .photos: return "Save photos and finished videos to your library."
        }
    }
}

enum PermissionStatus: Equatable {
    case notDetermined
    case granted
    /// Limited Photos access still allows adding videos.
    case limited
    case denied
    case restricted

    var isUsable: Bool { self == .granted || self == .limited }

    var title: String {
        switch self {
        case .notDetermined: return "Not Asked"
        case .granted: return "Allowed"
        case .limited: return "Limited"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        }
    }
}

/// Reads and requests permissions. Statuses are refreshed when the app
/// becomes active, so changes made in the Settings app are reflected.
@MainActor
@Observable
final class PermissionCenter {
    private(set) var statuses: [PermissionKind: PermissionStatus] = [:]

    init() {
        refresh()
    }

    func status(_ kind: PermissionKind) -> PermissionStatus {
        statuses[kind] ?? .notDetermined
    }

    func refresh() {
        for kind in PermissionKind.allCases {
            statuses[kind] = Self.currentStatus(kind)
        }
    }

    /// Requests a permission if it hasn't been asked yet, then returns the
    /// resulting status. Already-decided permissions are returned unchanged
    /// (iOS only shows each prompt once; afterwards the user must use Settings).
    @discardableResult
    func request(_ kind: PermissionKind) async -> PermissionStatus {
        if Self.currentStatus(kind) == .notDetermined {
            switch kind {
            case .camera:
                _ = await AVCaptureDevice.requestAccess(for: .video)
            case .microphone:
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            case .speechRecognition:
                _ = await Self.requestSpeechAuthorization()
            case .photos:
                _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            }
        }
        let status = Self.currentStatus(kind)
        statuses[kind] = status
        return status
    }

    static func currentStatus(_ kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .camera:
            return captureStatus(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone:
            return captureStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        case .speechRecognition:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .granted
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .denied
            }
        case .photos:
            switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
            case .authorized: return .granted
            case .limited: return .limited
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .denied
            }
        }
    }

    private static func captureStatus(_ status: AVAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static var settingsURL: URL? {
        URL(string: UIApplication.openSettingsURLString)
    }
}
