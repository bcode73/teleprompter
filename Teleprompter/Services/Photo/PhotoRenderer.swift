import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import TeleprompterCore
import UIKit
import UniformTypeIdentifiers

extension CGAffineTransform {
    init(_ map: AffineMap) {
        self.init(a: map.a, b: map.b, c: map.c, d: map.d, tx: map.tx, ty: map.ty)
    }
}

/// Turns an original photo and its edit recipe into pixels: the geometry
/// (turns, flips, straightening, crop), then the look, using the same
/// `GradeRenderer` as video, in Display P3. Previews, thumbnails and the
/// full-resolution export all go through `render`, so what the editor
/// shows is what gets saved. Originals are only ever read.
enum PhotoRenderer {

    enum FileFormat: Sendable {
        case heif
        case jpeg

        var type: UTType { self == .heif ? .heic : .jpeg }
        var fileExtension: String { self == .heif ? "heic" : "jpg" }
    }

    enum RenderError: LocalizedError {
        case unreadable
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The photo couldn't be read."
            case .writeFailed: return "The edited photo couldn't be saved. Check that there's free storage and try again."
            }
        }
    }

    static let rawExtensions: Set<String> = ["dng"]

    static func isRAW(_ url: URL) -> Bool {
        rawExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: Loading

    /// The original, upright, with its origin at (0, 0). RAW files are
    /// developed with Core Image's default RAW settings.
    static func loadOriginal(at url: URL) -> CIImage? {
        var image: CIImage?
        if isRAW(url), let raw = CIRAWFilter(imageURL: url) {
            image = raw.outputImage
        }
        if image == nil {
            image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        return image.map(normalized)
    }

    /// A small upright version of the original, read without decoding the
    /// full image (for thumbnails and the editor's working preview).
    static func loadPreview(at url: URL, maxPixelSize: Int) -> CIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return CIImage(cgImage: thumbnail)
    }

    /// Pixel size of the original, upright (width and height swapped for
    /// sideways EXIF orientations).
    static func uprightPixelSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func normalized(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.origin != .zero else { return image }
        return image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    }

    // MARK: Rendering

    static func editSize(of image: CIImage) -> EditSize {
        EditSize(width: image.extent.width, height: image.extent.height)
    }

    /// The finished photo: geometry, then the look.
    static func render(_ source: CIImage, recipe: PhotoEditRecipe, look: ResolvedLook?) -> CIImage {
        let image = normalized(source)
        var output = image
        if recipe.hasGeometryEdits {
            let size = editSize(of: image)
            let out = recipe.outputSize(source: size)
            output = image.clampedToExtent()
                .transformed(by: CGAffineTransform(recipe.outputTransform(source: size)))
                .cropped(to: CGRect(x: 0, y: 0, width: out.width, height: out.height))
        }
        return applyLook(look, to: output)
    }

    /// The picture turned, flipped and straightened but not cropped, for
    /// the editor's crop view.
    static func renderCanvas(_ source: CIImage, recipe: PhotoEditRecipe, look: ResolvedLook?) -> CIImage {
        let image = normalized(source)
        let size = editSize(of: image)
        let canvas = recipe.canvasSize(source: size)
        let output = image.clampedToExtent()
            .transformed(by: CGAffineTransform(recipe.canvasTransform(source: size)))
            .cropped(to: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        return applyLook(look, to: output)
    }

    static func applyLook(_ look: ResolvedLook?, to image: CIImage) -> CIImage {
        guard let look else { return image }
        return GradeRenderer.render(image, look: look, colorSpace: GradingContext.photoColorSpace, grainSeed: 11)
    }

    /// Renders to a displayable image (sRGB-compatible Display P3).
    static func makeCGImage(_ image: CIImage) -> CGImage? {
        GradingContext.context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: GradingContext.photoColorSpace)
    }

    /// A rendered thumbnail of an original with its edits.
    static func thumbnail(for url: URL, recipe: PhotoEditRecipe, look: ResolvedLook?, maxPixelSize: Int) -> UIImage? {
        guard let preview = loadPreview(at: url, maxPixelSize: maxPixelSize) else { return nil }
        return makeCGImage(render(preview, recipe: recipe, look: look)).map { UIImage(cgImage: $0) }
    }

    // MARK: Export

    /// Renders the original at full resolution with its edits and writes a
    /// new file, keeping the original's camera, date and location metadata
    /// (with orientation reset, since the picture is now upright). HEIF
    /// falls back to JPEG where HEIF encoding isn't available.
    /// - Returns: The format actually written.
    @discardableResult
    static func export(original url: URL, recipe: PhotoEditRecipe, look: ResolvedLook?, format: FileFormat, to destination: URL, quality: Double = 0.92) throws -> FileFormat {
        guard let source = loadOriginal(at: url) else { throw RenderError.unreadable }
        let rendered = render(source, recipe: recipe, look: look)
        guard let cgImage = makeCGImage(rendered) else { throw RenderError.writeFailed }
        let metadata = exportMetadata(from: url, pixelWidth: cgImage.width, pixelHeight: cgImage.height)

        func write(_ format: FileFormat) -> Bool {
            try? FileManager.default.removeItem(at: destination)
            guard let output = CGImageDestinationCreateWithURL(destination as CFURL, format.type.identifier as CFString, 1, nil) else {
                return false
            }
            var properties = metadata
            properties[kCGImageDestinationLossyCompressionQuality] = quality
            CGImageDestinationAddImage(output, cgImage, properties as CFDictionary)
            return CGImageDestinationFinalize(output)
        }

        if write(format) { return format }
        if format == .heif, write(.jpeg) { return .jpeg }
        try? FileManager.default.removeItem(at: destination)
        throw RenderError.writeFailed
    }

    /// The original's metadata for an edited copy: EXIF (camera, lens,
    /// exposure, date), GPS, TIFF and IPTC, with orientation set to upright
    /// and dimensions updated. Maker notes are dropped because they
    /// describe the unedited picture (e.g. its HDR gain map).
    static func exportMetadata(from url: URL, pixelWidth: Int, pixelHeight: Int) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return [kCGImagePropertyOrientation: 1]
        }
        var metadata: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary] {
            if let value = original[key] { metadata[key] = value }
        }
        if var exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = pixelWidth
            exif[kCGImagePropertyExifPixelYDimension] = pixelHeight
            metadata[kCGImagePropertyExifDictionary] = exif
        }
        var tiff = (metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any]) ?? [:]
        tiff[kCGImagePropertyTIFFOrientation] = 1
        tiff[kCGImagePropertyTIFFSoftware] = Branding.appName
        metadata[kCGImagePropertyTIFFDictionary] = tiff
        metadata[kCGImagePropertyOrientation] = 1
        return metadata
    }
}
