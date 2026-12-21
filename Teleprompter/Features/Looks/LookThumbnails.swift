import CoreImage
import CoreImage.CIFilterBuiltins
import Observation
import UIKit
import TeleprompterCore

/// Identifies a thumbnail: the original image, a built-in preset, a
/// custom preset or an imported LUT.
enum LookThumbnailKey: Hashable, Sendable {
    case original
    case preset(String)
    case custom(UUID)
    case lut(UUID)

    init(_ source: LookSelection.Source) {
        switch source {
        case .original: self = .original
        case .preset(let id): self = .preset(id)
        case .custom(let id): self = .custom(id)
        case .lut(let id): self = .lut(id)
        }
    }
}

/// Small previews of every look, rendered from one frame of what the
/// camera (or the video being edited) shows, so the user sees each look on
/// their own picture before choosing it.
@MainActor
@Observable
final class LookThumbnailStore {
    private(set) var images: [LookThumbnailKey: UIImage] = [:]
    /// True when the thumbnails use a built-in sample scene because no frame
    /// was available.
    private(set) var usesSampleScene = false
    @ObservationIgnored private var generation = 0

    /// Renders all thumbnails in the background; the latest call wins.
    /// - Parameter colorSpace: Where looks are applied (sRGB for video,
    ///   Display P3 for photos), matching the preview.
    func generate(from source: CGImage?, looks: LooksStore, colorSpace: CGColorSpace = GradingContext.displayColorSpace) async {
        generation += 1
        let current = generation
        var jobs: [(LookThumbnailKey, ResolvedLook?)] = [(.original, nil)]
        jobs += PresetCatalog.all.map { (.preset($0.id), ResolvedLook(grade: $0.grade, intensity: 1)) }
        jobs += looks.library.customPresets.map { preset in
            (.custom(preset.id), looks.resolve(LookSelection(source: .custom(preset.id), intensity: preset.intensity)))
        }
        jobs += looks.library.importedLUTs.map { lut in
            (.lut(lut.id), looks.resolve(LookSelection(source: .lut(lut.id))))
        }
        let sendableJobs = jobs
        let rendered = await Task.detached(priority: .userInitiated) {
            Self.render(jobs: sendableJobs, source: source, colorSpace: colorSpace)
        }.value
        guard current == generation else { return }
        usesSampleScene = source == nil
        images = rendered.mapValues { UIImage(cgImage: $0) }
    }

    nonisolated private static func render(jobs: [(LookThumbnailKey, ResolvedLook?)], source: CGImage?, colorSpace: CGColorSpace) -> [LookThumbnailKey: CGImage] {
        let base = source.map { CIImage(cgImage: $0) } ?? LookSampleScene.image(size: CGSize(width: 240, height: 320))
        let extent = base.extent
        var output: [LookThumbnailKey: CGImage] = [:]
        for (key, look) in jobs {
            autoreleasepool {
                // A 17-point colour table is plenty at thumbnail size and
                // several times quicker to build than the full one.
                let image = look.map { GradeRenderer.render(base, look: $0, cubeDimension: 17, colorSpace: colorSpace) } ?? base
                output[key] = GradingContext.context.createCGImage(
                    image,
                    from: extent,
                    format: .RGBA8,
                    colorSpace: GradingContext.displayColorSpace
                )
            }
        }
        return output
    }
}

/// A simple synthetic scene (sky, skin tone, shadows) used for thumbnails
/// when there is no camera frame, so every look still shows its character.
enum LookSampleScene {
    static func image(size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)

        let sky = CIFilter.linearGradient()
        sky.point0 = CGPoint(x: 0, y: size.height)
        sky.point1 = CGPoint(x: 0, y: size.height * 0.35)
        sky.color0 = CIColor(red: 0.42, green: 0.62, blue: 0.85)
        sky.color1 = CIColor(red: 0.93, green: 0.78, blue: 0.62)
        var scene = (sky.outputImage ?? CIImage(color: .gray)).cropped(to: rect)

        let ground = CIImage(color: CIColor(red: 0.16, green: 0.17, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.3))
        scene = ground.composited(over: scene)

        let face = CIFilter.radialGradient()
        face.center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        face.radius0 = Float(size.width * 0.2)
        face.radius1 = Float(size.width * 0.27)
        face.color0 = CIColor(red: 0.86, green: 0.63, blue: 0.5, alpha: 1)
        face.color1 = CIColor(red: 0.86, green: 0.63, blue: 0.5, alpha: 0)
        if let faceImage = face.outputImage?.cropped(to: rect) {
            scene = faceImage.composited(over: scene)
        }

        let shirt = CIFilter.radialGradient()
        shirt.center = CGPoint(x: size.width * 0.5, y: 0)
        shirt.radius0 = Float(size.width * 0.32)
        shirt.radius1 = Float(size.width * 0.36)
        shirt.color0 = CIColor(red: 0.2, green: 0.32, blue: 0.55, alpha: 1)
        shirt.color1 = CIColor(red: 0.2, green: 0.32, blue: 0.55, alpha: 0)
        if let shirtImage = shirt.outputImage?.cropped(to: rect) {
            scene = shirtImage.composited(over: scene)
        }
        return scene.cropped(to: rect)
    }
}
