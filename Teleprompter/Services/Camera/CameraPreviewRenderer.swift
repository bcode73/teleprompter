import CoreImage
import Metal
import QuartzCore
import SwiftUI
import UIKit
import TeleprompterCore

/// Draws camera frames on screen with Core Image and Metal, so the live
/// preview shows the selected look exactly as it will be recorded.
///
/// Frames arrive on the camera's output queue and are rendered there
/// straight into a `CAMetalLayer`; nothing touches the main thread. At most
/// two frames are in flight on the GPU, and further frames are skipped
/// instead of queued, so the preview never builds up latency.
///
/// Thread-safe.
final class CameraPreviewRenderer: @unchecked Sendable {

    enum CompareMode: Sendable, Equatable {
        case off
        /// Original on the left half, graded on the right.
        case split
    }

    private struct State {
        var layer: CAMetalLayer?
        var drawableSize: CGSize = .zero
        /// Degrees clockwise, from the rotation coordinator.
        var rotationAngle: CGFloat = 90
        var isMirrored = false
        var compare: CompareMode = .off
        var isEnabled = true
        var framesInFlight = 0
        var pendingSnapshot: SnapshotRequest?
    }

    private struct SnapshotRequest {
        let maxDimension: CGFloat
        let completion: @Sendable (CGImage?) -> Void
    }

    /// Longest side of the preview drawable. The screen is never sharper than
    /// the camera feed at this size, and it keeps the GPU work small at 4K.
    static let maximumDrawableDimension: CGFloat = 1920

    private let lock = NSLock()
    private var state = State()
    private let commandQueue: MTLCommandQueue? = GradingContext.device?.makeCommandQueue()

    // MARK: - Configuration (any thread)

    func attach(_ layer: CAMetalLayer) {
        layer.device = GradingContext.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.colorspace = GradingContext.displayColorSpace
        layer.maximumDrawableCount = 3
        layer.isOpaque = true
        layer.contentsGravity = .resizeAspectFill
        withState { $0.layer = layer }
    }

    func detach(_ layer: CAMetalLayer) {
        withState { if $0.layer === layer { $0.layer = nil } }
    }

    /// Size of the view in pixels; called on layout.
    func setViewPixelSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(1, Self.maximumDrawableDimension / max(size.width, size.height))
        let drawable = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let layer: CAMetalLayer? = withState {
            $0.drawableSize = drawable
            return $0.layer
        }
        layer?.drawableSize = drawable
    }

    func setRotationAngle(_ degrees: CGFloat) {
        withState { $0.rotationAngle = degrees }
    }

    /// The front camera is shown mirrored, like a mirror; recordings aren't.
    func setMirrored(_ mirrored: Bool) {
        withState { $0.isMirrored = mirrored }
    }

    func setCompareMode(_ mode: CompareMode) {
        withState { $0.compare = mode }
    }

    /// Stops drawing (for example while the camera is reconfigured).
    func setEnabled(_ enabled: Bool) {
        withState { $0.isEnabled = enabled }
    }

    /// Delivers the next camera frame, oriented as shown on screen and
    /// scaled to fit `maxDimension`, without any look applied. Completes
    /// with nil if no frame arrives within a second (camera not running).
    func requestSnapshot(maxDimension: CGFloat) async -> CGImage? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            let once = OnceFlag()
            let finish: @Sendable (CGImage?) -> Void = { image in
                if once.claim() { continuation.resume(returning: image) }
            }
            let previous = withState { state -> SnapshotRequest? in
                let old = state.pendingSnapshot
                state.pendingSnapshot = SnapshotRequest(maxDimension: maxDimension, completion: finish)
                return old
            }
            previous?.completion(nil)
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                finish(nil)
            }
        }
    }

    // MARK: - Rendering (camera output queue)

    /// Draws one camera frame with `grader`'s look.
    func render(_ frame: CIImage, grader: GradeRenderer, frameNumber: UInt32) {
        let (current, snapshot) = withState { state -> (State, SnapshotRequest?) in
            let request = state.pendingSnapshot
            state.pendingSnapshot = nil
            return (state, request)
        }
        let oriented = Self.orient(frame, angle: current.rotationAngle, mirrored: current.isMirrored)

        if let snapshot {
            snapshot.completion(Self.makeSnapshot(of: oriented, maxDimension: snapshot.maxDimension))
        }

        guard current.isEnabled, let layer = current.layer, let commandQueue,
              current.drawableSize.width > 0, current.drawableSize.height > 0 else { return }

        // Skip rather than queue when the GPU is behind.
        let canDraw: Bool = withState { state in
            guard state.framesInFlight < 2 else { return false }
            state.framesInFlight += 1
            return true
        }
        guard canDraw else { return }

        let target = current.drawableSize
        let fitted = Self.aspectFill(oriented, in: target)
        let visible = CGRect(origin: .zero, size: target)
        var image: CIImage
        if grader.isActive {
            let graded = grader.apply(to: fitted.image, grainSeed: frameNumber)
            switch current.compare {
            case .off:
                image = graded
            case .split:
                let rightHalf = CGRect(x: target.width / 2, y: 0, width: target.width / 2, height: target.height)
                    .offsetBy(dx: fitted.visibleOrigin.x, dy: fitted.visibleOrigin.y)
                image = graded.cropped(to: rightHalf).composited(over: fitted.image)
            }
        } else {
            image = fitted.image
        }
        image = image
            .cropped(to: CGRect(origin: fitted.visibleOrigin, size: target))
            .transformed(by: CGAffineTransform(translationX: -fitted.visibleOrigin.x, y: -fitted.visibleOrigin.y))

        guard let drawable = layer.nextDrawable(),
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            withState { $0.framesInFlight -= 1 }
            return
        }
        let texture = drawable.texture
        let destination = CIRenderDestination(
            width: texture.width,
            height: texture.height,
            pixelFormat: texture.pixelFormat,
            commandBuffer: commandBuffer,
            mtlTextureProvider: { texture }
        )
        destination.colorSpace = GradingContext.displayColorSpace
        do {
            _ = try GradingContext.context.startTask(toRender: image, from: visible, to: destination, at: .zero)
        } catch {
            withState { $0.framesInFlight -= 1 }
            return
        }
        commandBuffer.addCompletedHandler { [weak self] _ in
            self?.withState { $0.framesInFlight -= 1 }
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Geometry

    /// Rotates the sensor image clockwise by `angle` degrees (a multiple of
    /// 90), then mirrors it left-to-right if asked. The result starts at (0, 0).
    static func orient(_ image: CIImage, angle: CGFloat, mirrored: Bool) -> CIImage {
        let quarterTurns = ((Int((angle / 90).rounded()) % 4) + 4) % 4
        // `.right` means "rotate 90° clockwise to display", and so on.
        let orientation: CGImagePropertyOrientation
        switch quarterTurns {
        case 1: orientation = .right
        case 2: orientation = .down
        case 3: orientation = .left
        default: orientation = .up
        }
        var result = image.oriented(orientation).movedToOrigin()
        if mirrored {
            result = result.transformed(by: CGAffineTransform(scaleX: -1, y: 1)).movedToOrigin()
        }
        return result
    }

    /// Scales the image to cover `size`, and returns where the visible
    /// window (of `size`) starts within it.
    static func aspectFill(_ image: CIImage, in size: CGSize) -> (image: CIImage, visibleOrigin: CGPoint) {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return (image, .zero) }
        let scale = max(size.width / extent.width, size.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).movedToOrigin()
        let origin = CGPoint(
            x: ((scaled.extent.width - size.width) / 2).rounded(),
            y: ((scaled.extent.height - size.height) / 2).rounded()
        )
        return (scaled, origin)
    }

    private static func makeSnapshot(of image: CIImage, maxDimension: CGFloat) -> CGImage? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(extent.width, extent.height))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).movedToOrigin()
        let bounds = CGRect(origin: .zero, size: CGSize(width: scaled.extent.width.rounded(.down), height: scaled.extent.height.rounded(.down)))
        return GradingContext.context.createCGImage(scaled, from: bounds, format: .RGBA8, colorSpace: GradingContext.displayColorSpace)
    }

    // MARK: - Locking

    @discardableResult
    private func withState<T>(_ body: (inout State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }
}

extension CIImage {
    /// The same image translated so its extent starts at (0, 0).
    func movedToOrigin() -> CIImage {
        let origin = extent.origin
        guard origin != .zero, !extent.isInfinite else { return self }
        return transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
}

/// A flag that can be claimed exactly once, from any thread.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    /// True the first time only.
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

// MARK: - View

/// Shows the live, graded camera feed drawn by `CameraPreviewRenderer`.
struct LiveCameraPreview: UIViewRepresentable {
    let renderer: CameraPreviewRenderer
    /// Receives the view's layer so the rotation coordinator can follow the
    /// interface orientation.
    let onLayerReady: (CALayer) -> Void

    func makeUIView(context: Context) -> MetalPreviewView {
        let view = MetalPreviewView(renderer: renderer)
        view.backgroundColor = .black
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Camera preview"
        onLayerReady(view.layer)
        return view
    }

    func updateUIView(_ uiView: MetalPreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: MetalPreviewView, coordinator: ()) {
        uiView.detach()
    }

    final class MetalPreviewView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }

        private let renderer: CameraPreviewRenderer

        private var metalLayer: CAMetalLayer {
            // The layer class is fixed above, so this cast always succeeds.
            layer as! CAMetalLayer // swiftlint:disable:this force_cast
        }

        init(renderer: CameraPreviewRenderer) {
            self.renderer = renderer
            super.init(frame: .zero)
            renderer.attach(metalLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        func detach() {
            renderer.detach(metalLayer)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let scale = window?.screen.scale ?? traitCollection.displayScale
            renderer.setViewPixelSize(CGSize(width: bounds.width * scale, height: bounds.height * scale))
        }
    }
}
