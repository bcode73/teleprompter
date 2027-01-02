#if DEBUG
import CoreImage
import Foundation

/// Debug builds only: a still picture drawn in place of the camera feed.
///
/// The App Store screenshot tests set `image`, because the simulator has no
/// camera. The picture goes through the camera's own look, so a screenshot
/// shows what that look does to it. Release builds don't contain this type.
@MainActor
enum ScreenshotCameraFeed {
    static var image: CIImage?

    /// Draws `image` into the preview a few times a second until the task
    /// is cancelled.
    static func start(_ image: CIImage, preview: GradedPreviewRenderer, grader: GradeRenderer) -> Task<Void, Never> {
        preview.setRotationAngle(0)
        preview.setMirrored(false)
        preview.setEnabled(true)
        return Task { @MainActor in
            var frame: UInt32 = 0
            while !Task.isCancelled {
                frame &+= 1
                preview.render(image, grader: grader, frameNumber: frame)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
#endif
