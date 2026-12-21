import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Metal
import TeleprompterCore

/// Core Image resources shared by every renderer. `CIContext` is
/// thread-safe and expensive to create, so there is exactly one.
enum GradingContext {
    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()

    static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            // Video frames are never re-rendered, so caching only costs memory.
            .cacheIntermediates: false,
            .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue),
        ]
        if let device {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()

    /// Rec. 709 for video files; sRGB for the screen and thumbnails.
    static let videoColorSpace = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
    static let displayColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// Photos are captured and saved in Display P3, so their looks are
    /// applied in P3 to keep the wide colour gamut.
    static let photoColorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? displayColorSpace
}

/// Applies a `ResolvedLook` to images: the colour table (an imported LUT,
/// if any, then the grade), then texture (glow, sharpness, vignette, grain),
/// then the intensity blend with the original. The one engine for photos
/// and videos: the live previews, recorded files, captured photos, both
/// editors and every export use it, so they all look the same.
///
/// The colour table is applied in `colorSpace`: sRGB for video, Display P3
/// for photos. Preview and export of the same medium use the same space.
///
/// Thread-safe: the look can change on the main thread while frames are
/// rendered on a capture or export queue.
final class GradeRenderer: @unchecked Sendable {

    private struct State {
        var look: ResolvedLook?
        var cubeData: Data?
    }

    private let lock = NSLock()
    private var state = State()
    private let buildQueue = DispatchQueue(label: "Teleprompter.grade.build", qos: .userInitiated)
    private var requestGeneration = 0
    let colorSpace: CGColorSpace

    init(look: ResolvedLook? = nil, colorSpace: CGColorSpace = GradingContext.displayColorSpace) {
        self.colorSpace = colorSpace
        setLook(look)
    }

    /// Changes the look without blocking the caller: the colour table is
    /// built in the background, and when several changes arrive quickly
    /// (dragging a slider) only the latest is built.
    /// - Parameter applied: Called (on a background queue) once this look is
    ///   in use, unless a newer change replaced it first.
    func update(_ look: ResolvedLook?, applied: (@Sendable () -> Void)? = nil) {
        lock.lock()
        requestGeneration += 1
        let generation = requestGeneration
        lock.unlock()
        buildQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let isLatest = generation == self.requestGeneration
            self.lock.unlock()
            guard isLatest else { return }
            self.setLook(look)
            applied?()
        }
    }

    /// Changes the look immediately (builds the colour table on the
    /// calling thread). Nil leaves frames untouched.
    func setLook(_ look: ResolvedLook?) {
        lock.lock()
        let current = state
        lock.unlock()
        guard current.look != look else { return }

        // Building the LUT takes a few milliseconds: do it outside the lock.
        var cubeData = current.cubeData
        if let look, look.hasColorTransform {
            if current.look?.grade != look.grade || current.look?.lut != look.lut || cubeData == nil {
                let values = ColorCube.data(for: look.grade, lut: look.lut?.lut)
                cubeData = values.withUnsafeBufferPointer { Data(buffer: $0) }
            }
        } else {
            cubeData = nil
        }

        lock.lock()
        state = State(look: look, cubeData: cubeData)
        lock.unlock()
    }

    var look: ResolvedLook? {
        lock.lock()
        defer { lock.unlock() }
        return state.look
    }

    var isActive: Bool { look != nil }

    /// Returns the graded image, the same size as `image`.
    /// - Parameter grainSeed: Varies the grain pattern from frame to frame.
    func apply(to image: CIImage, grainSeed: UInt32 = 0) -> CIImage {
        lock.lock()
        let current = state
        lock.unlock()
        guard let look = current.look else { return image }
        return Self.render(image, grade: look.grade, intensity: look.intensity, cubeData: current.cubeData, colorSpace: colorSpace, grainSeed: grainSeed)
    }

    /// Stateless rendering, for thumbnails of many presets and one-off
    /// photo renders. A smaller colour table is accurate enough at thumbnail
    /// size and much quicker to build.
    static func render(
        _ image: CIImage,
        look: ResolvedLook,
        cubeDimension: Int = ColorCube.defaultDimension,
        colorSpace: CGColorSpace = GradingContext.displayColorSpace,
        grainSeed: UInt32 = 7
    ) -> CIImage {
        let data: Data? = look.hasColorTransform
            ? ColorCube.data(for: look.grade, lut: look.lut?.lut, dimension: cubeDimension).withUnsafeBufferPointer { Data(buffer: $0) }
            : nil
        return render(image, grade: look.grade, intensity: look.intensity, cubeData: data, cubeDimension: cubeDimension, colorSpace: colorSpace, grainSeed: grainSeed)
    }

    private static func render(
        _ image: CIImage,
        grade: ColorGrade,
        intensity: Double,
        cubeData: Data?,
        cubeDimension: Int = ColorCube.defaultDimension,
        colorSpace: CGColorSpace,
        grainSeed: UInt32
    ) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return image }
        // Texture sizes are relative to 1080p so the preview (smaller) and
        // the file (larger) look alike.
        let scale = max(extent.width, extent.height) / 1920

        var output = image

        if let cubeData {
            let cube = CIFilter.colorCubeWithColorSpace()
            cube.inputImage = output
            cube.cubeDimension = Float(cubeDimension)
            cube.cubeData = cubeData
            cube.colorSpace = colorSpace
            output = cube.outputImage ?? output
        }

        if grade.glow > 0 {
            let bloom = CIFilter.bloom()
            bloom.inputImage = output.clampedToExtent()
            bloom.radius = Float(14 * scale)
            bloom.intensity = Float(grade.glow * 0.7)
            output = bloom.outputImage?.cropped(to: extent) ?? output
        }

        if grade.sharpness > 0 {
            let sharpen = CIFilter.sharpenLuminance()
            sharpen.inputImage = output
            sharpen.sharpness = Float(grade.sharpness * 0.9)
            // Core Image's default radius (1.69 px) at 1080p, scaled like the
            // other textures so a large photo is sharpened as its preview was.
            sharpen.radius = Float(1.69 * min(max(scale, 1), 3))
            output = sharpen.outputImage?.cropped(to: extent) ?? output
        }

        if grade.vignette > 0 {
            let vignette = CIFilter.vignetteEffect()
            vignette.inputImage = output
            vignette.center = CGPoint(x: extent.midX, y: extent.midY)
            vignette.radius = Float(hypot(extent.width, extent.height) * 0.42)
            vignette.intensity = Float(grade.vignette * 0.85)
            vignette.falloff = 0.6
            output = vignette.outputImage?.cropped(to: extent) ?? output
        }

        if grade.grain > 0 {
            output = addGrain(to: output, amount: grade.grain, scale: scale, seed: grainSeed)
        }

        if intensity < 0.999 {
            // The intensity slider blends the untouched image with the
            // fully graded one.
            let blend = CIFilter.dissolveTransition()
            blend.inputImage = image
            blend.targetImage = output
            blend.time = Float(max(0, min(1, intensity)))
            output = blend.outputImage ?? output
        }

        return output.cropped(to: extent)
    }

    /// Monochrome film grain: mid-grey noise overlaid on the image (grey
    /// leaves a pixel unchanged), moved every frame so it animates like film
    /// instead of looking like dirt on the lens.
    private static func addGrain(to image: CIImage, amount: Double, scale: CGFloat, seed: UInt32) -> CIImage {
        let extent = image.extent
        guard let noise = CIFilter.randomGenerator().outputImage else { return image }
        var generator = SeededGenerator(seed: seed)
        let offset = CGPoint(x: CGFloat(generator.next() % 512), y: CGFloat(generator.next() % 512))
        let grainSize = max(1, scale * 1.4)
        let positioned = noise
            .transformed(by: CGAffineTransform(translationX: -offset.x, y: -offset.y))
            .transformed(by: CGAffineTransform(scaleX: grainSize, y: grainSize))
            .cropped(to: extent)

        // Grey = 0.5 ± amplitude/2, taken from the noise's red channel for
        // every colour channel, fully opaque.
        let amplitude = CGFloat(amount * 0.18)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = positioned
        matrix.rVector = CIVector(x: amplitude, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: amplitude, y: 0, z: 0, w: 0)
        matrix.bVector = CIVector(x: amplitude, y: 0, z: 0, w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        let bias = 0.5 - amplitude / 2
        matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 1)
        guard let grain = matrix.outputImage else { return image }

        let overlay = CIFilter.overlayBlendMode()
        overlay.inputImage = grain
        overlay.backgroundImage = image
        return overlay.outputImage?.cropped(to: extent) ?? image
    }
}

/// Small deterministic generator for grain offsets (xorshift).
private struct SeededGenerator {
    private var state: UInt32

    init(seed: UInt32) {
        state = seed == 0 ? 0x9E37_79B9 : seed
    }

    mutating func next() -> UInt32 {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        return state
    }
}
