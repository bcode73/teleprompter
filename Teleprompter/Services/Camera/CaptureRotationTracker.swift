import AVFoundation
import UIKit

/// Keeps the preview level and supplies the rotation to record with, using
/// `AVCaptureDevice.RotationCoordinator` (handles every device orientation,
/// including when the interface is locked to portrait).
@MainActor
final class CaptureRotationTracker {
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?
    private weak var previewLayer: CALayer?
    private var renderer: CameraPreviewRenderer?

    /// The layer showing the preview (its window's orientation is followed)
    /// and the renderer that draws into it.
    func setPreview(layer: CALayer, renderer: CameraPreviewRenderer) {
        previewLayer = layer
        self.renderer = renderer
    }

    func update(device: AVCaptureDevice?) {
        observation?.invalidate()
        observation = nil
        coordinator = nil
        guard let device else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        self.coordinator = coordinator
        let renderer = self.renderer
        observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { coordinator, _ in
            renderer?.setRotationAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
        }
    }

    /// Degrees clockwise to rotate captured frames so they are level.
    var captureAngle: CGFloat {
        coordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
    }
}
