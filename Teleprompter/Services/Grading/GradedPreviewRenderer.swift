import CoreImage
import Metal
import QuartzCore
import SwiftUI
import UIKit
import TeleprompterCore

/// Draws video frames on screen with Core Image and Metal, so a preview
/// shows the selected look exactly as it will be recorded or exported. Used
/// for the live camera and for the video editor.
///
/// Frames are rendered on the caller's queue (the camera's output queue,
/// or the editor's render queue) straight into a `CAMetalLayer`; nothing
/// touches the main thread. At most two frames are in flight on the GPU, and
/// further frames are skipped instead of queued, so the preview never builds
/// up latency.
///
/// Thread-safe.
final class GradedPreviewRenderer: @unchecked Sendable {

    enum CompareMode: Sendable, Equatable {
        case off
        /// Original on the left half, graded on the right.
        case split
    }

    enum ContentMode: Sendable, Equatable {
        /// Fill the view, cropping the edges (camera).
        case fill
        /// Show the whole frame, with black bars (editor).
        case fit
    }

    private struct State {
        var layer: CAMetalLayer?
        var drawableSize: CGSize = .zero
        /// Degrees clockwise, from the rotation coordinator.
        var rotationAngle: CGFloat = 90
        var isMirrored = false
        var compare: CompareMode = .off
        var contentMode: ContentMode = .fill
        var isEnabled = true
        var framesInFlight = 0
        var pendingSnapshot: SnapshotRequest?
        /// Size of the last frame as the sensor delivered it (unrotated).
        var sensorFrameSize: CGSize = .zero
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
    /// The screen colours are drawn in: sRGB for video, Display P3 for the
    /// photo camera (whose photos are saved in P3).
    let displayColorSpace: CGColorSpace

    init(displayColorSpace: CGColorSpace = GradingContext.displayColorSpace) {
        self.displayColorSpace = displayColorSpace
    }

    // MARK: - Configuration (any thread)

    func attach(_ layer: CAMetalLayer) {
        layer.device = GradingContext.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = false
        layer.colorspace = displayColorSpace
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

    func setContentMode(_ mode: ContentMode) {
        withState { $0.contentMode = mode }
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
            state.sensorFrameSize = frame.extent.size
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
        let visible = CGRect(origin: .zero, size: target)
        // The frame placed in drawable coordinates (it may extend past the
        // edges when filling).
        let placed = current.contentMode == .fill
            ? Self.aspectFill(oriented, in: target)
            : Self.aspectFit(oriented, in: target)
        var image = placed
        if grader.isActive {
            let graded = grader.apply(to: placed, grainSeed: frameNumber)
            switch current.compare {
            case .off:
                image = graded
            case .split:
                let rightHalf = CGRect(x: target.width / 2, y: 0, width: target.width / 2, height: target.height)
                image = graded.cropped(to: rightHalf).composited(over: placed)
            }
        }
        image = image
            .composited(over: CIImage(color: .black).cropped(to: visible))
            .cropped(to: visible)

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
        destination.colorSpace = displayColorSpace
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

    /// Converts a point in the preview view (in points, origin top left) to
    /// the camera's point-of-interest space: 0...1 across the unrotated,
    /// unmirrored sensor image. Nil until a frame has been shown, or for a
    /// point outside the picture.
    func sensorPoint(forViewPoint point: CGPoint, viewSize: CGSize) -> CGPoint? {
        let current = withState { $0 }
        let sensor = current.sensorFrameSize
        guard sensor.width > 0, sensor.height > 0, viewSize.width > 0, viewSize.height > 0 else { return nil }
        let quarterTurns = ((Int((current.rotationAngle / 90).rounded()) % 4) + 4) % 4
        let oriented = quarterTurns % 2 == 0 ? sensor : CGSize(width: sensor.height, height: sensor.width)
        let scale = current.contentMode == .fill
            ? max(viewSize.width / oriented.width, viewSize.height / oriented.height)
            : min(viewSize.width / oriented.width, viewSize.height / oriented.height)
        let shown = CGSize(width: oriented.width * scale, height: oriented.height * scale)
        var u = (point.x - (viewSize.width - shown.width) / 2) / shown.width
        let v = (point.y - (viewSize.height - shown.height) / 2) / shown.height
        guard (0...1).contains(u), (0...1).contains(v) else { return nil }
        if current.isMirrored { u = 1 - u }
        // Undo the clockwise quarter turns that oriented the sensor image.
        switch quarterTurns {
        case 1: return CGPoint(x: v, y: 1 - u)
        case 2: return CGPoint(x: 1 - u, y: 1 - v)
        case 3: return CGPoint(x: 1 - v, y: u)
        default: return CGPoint(x: u, y: v)
        }
    }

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

    /// Scales the image to cover `size`, centred on it (so it may extend
    /// past the edges).
    static func aspectFill(_ image: CIImage, in size: CGSize) -> CIImage {
        place(image, in: size, scale: { max($0, $1) })
    }

    /// Scales the image to fit inside `size`, centred.
    static func aspectFit(_ image: CIImage, in size: CGSize) -> CIImage {
        place(image, in: size, scale: { min($0, $1) })
    }

    private static func place(_ image: CIImage, in size: CGSize, scale pick: (CGFloat, CGFloat) -> CGFloat) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let scale = pick(size.width / extent.width, size.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).movedToOrigin()
        let offset = CGPoint(
            x: ((size.width - scaled.extent.width) / 2).rounded(),
            y: ((size.height - scaled.extent.height) / 2).rounded()
        )
        return scaled.transformed(by: CGAffineTransform(translationX: offset.x, y: offset.y))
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

/// Shows the graded frames drawn by a `GradedPreviewRenderer`.
struct GradedPreviewView: UIViewRepresentable {
    let renderer: GradedPreviewRenderer
    var accessibilityLabel = "Camera preview"
    /// Receives the view's layer (the camera's rotation coordinator follows
    /// the interface orientation through it).
    var onLayerReady: (CALayer) -> Void = { _ in }

    func makeUIView(context: Context) -> MetalPreviewView {
        let view = MetalPreviewView(renderer: renderer)
        view.backgroundColor = .black
        view.isAccessibilityElement = true
        view.accessibilityLabel = accessibilityLabel
        onLayerReady(view.layer)
        return view
    }

    func updateUIView(_ uiView: MetalPreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: MetalPreviewView, coordinator: ()) {
        uiView.detach()
    }

    final class MetalPreviewView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }

        private let renderer: GradedPreviewRenderer

        private var metalLayer: CAMetalLayer {
            // The layer class is fixed above, so this cast always succeeds.
            layer as! CAMetalLayer // swiftlint:disable:this force_cast
        }

        init(renderer: GradedPreviewRenderer) {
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
