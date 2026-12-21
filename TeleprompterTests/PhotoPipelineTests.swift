import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
import TeleprompterCore
@testable import Teleprompter

/// Renders and exports real image files with the photo pipeline.
final class PhotoRendererTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoRendererTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRotatingClockwiseTurnsWhatTheUserSees() {
        // Red on the left, blue on the right.
        let source = TestPhotos.halves(width: 40, height: 20)
        var recipe = PhotoEditRecipe()
        recipe.rotateClockwise()

        let output = PhotoRenderer.render(source, recipe: recipe, look: nil)
        XCTAssertEqual(output.extent, CGRect(x: 0, y: 0, width: 20, height: 40))
        // Turned clockwise, the left side is now at the top (high y in Core Image).
        let top = TestPhotos.average(of: output, in: CGRect(x: 0, y: 22, width: 20, height: 16))
        let bottom = TestPhotos.average(of: output, in: CGRect(x: 0, y: 2, width: 20, height: 16))
        XCTAssertGreaterThan(top.r, 0.8)
        XCTAssertLessThan(top.b, 0.2)
        XCTAssertGreaterThan(bottom.b, 0.8)
        XCTAssertLessThan(bottom.r, 0.2)
    }

    func testFlipAndCropKeepTheChosenPart() {
        let source = TestPhotos.halves(width: 40, height: 20)
        var recipe = PhotoEditRecipe()
        recipe.flipHorizontally()
        // The left half of the flipped picture: the original's blue half.
        recipe.setCrop(EditRect(x: 0, y: 0, width: 0.5, height: 1), source: EditSize(width: 40, height: 20))

        let output = PhotoRenderer.render(source, recipe: recipe, look: nil)
        XCTAssertEqual(output.extent.width, 20, accuracy: 0.5)
        XCTAssertEqual(output.extent.height, 20, accuracy: 0.5)
        let colour = TestPhotos.average(of: output, in: output.extent.insetBy(dx: 2, dy: 2))
        XCTAssertGreaterThan(colour.b, 0.8)
        XCTAssertLessThan(colour.r, 0.2)
    }

    func testStraighteningKeepsTheFrameAndThePicture() {
        let source = TestPhotos.halves(width: 40, height: 30)
        var recipe = PhotoEditRecipe()
        recipe.setStraighten(12)
        let output = PhotoRenderer.render(source, recipe: recipe, look: nil)
        XCTAssertEqual(output.extent, CGRect(x: 0, y: 0, width: 40, height: 30))
        let corner = TestPhotos.average(of: output, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        XCTAssertGreaterThan(corner.alpha, 0.99, "no transparent corners")
        let left = TestPhotos.average(of: output, in: CGRect(x: 4, y: 12, width: 6, height: 6))
        let right = TestPhotos.average(of: output, in: CGRect(x: 30, y: 12, width: 6, height: 6))
        XCTAssertGreaterThan(left.r, 0.8)
        XCTAssertGreaterThan(right.b, 0.8)
    }

    func testExportWritesAnUprightGradedCopyWithMetadataAndKeepsTheOriginal() throws {
        // Stored sideways (EXIF orientation 6): shown 30 wide and 40 tall.
        let original = try TestPhotos.writeJPEG(width: 40, height: 30, orientation: 6, in: directory)
        let originalBytes = try Data(contentsOf: original)
        XCTAssertEqual(PhotoRenderer.uprightPixelSize(at: original), CGSize(width: 30, height: 40))

        let noir = try XCTUnwrap(PresetCatalog.all.first { $0.grade.monochrome })
        let destination = directory.appendingPathComponent("edited.jpg")
        let written = try PhotoRenderer.export(
            original: original,
            recipe: PhotoEditRecipe(),
            look: ResolvedLook(grade: noir.grade, intensity: 1),
            format: .jpeg,
            to: destination
        )
        XCTAssertEqual(written, .jpeg)
        XCTAssertEqual(try Data(contentsOf: original), originalBytes, "the original is never changed")

        let properties = try TestPhotos.properties(of: destination)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 30)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 40)
        XCTAssertEqual((properties[kCGImagePropertyOrientation] as? Int) ?? 1, 1)
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, TestPhotos.captureDate)
        XCTAssertEqual(exif[kCGImagePropertyExifLensModel] as? String, TestPhotos.lens)
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        XCTAssertEqual(gps[kCGImagePropertyGPSLatitude] as? Double ?? 0, 6.45, accuracy: 0.01)
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFSoftware] as? String, Branding.appName)

        // The source is orange; the export must be black and white.
        let exported = try XCTUnwrap(CIImage(contentsOf: destination))
        let colour = TestPhotos.average(of: exported, in: exported.extent)
        XCTAssertEqual(colour.r, colour.g, accuracy: 0.04)
        XCTAssertEqual(colour.g, colour.b, accuracy: 0.04)
    }

    func testHEIFExportWritesTheFormatItReports() throws {
        let original = try TestPhotos.writeJPEG(width: 32, height: 24, orientation: 1, in: directory)
        let destination = directory.appendingPathComponent("edited.heic")
        let written = try PhotoRenderer.export(original: original, recipe: PhotoEditRecipe(), look: nil, format: .heif, to: destination)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(destination as CFURL, nil))
        let type = try XCTUnwrap(CGImageSourceGetType(source) as String?)
        XCTAssertEqual(UTType(type), written.type)
    }

    func testPreviewIsSmallAndUpright() throws {
        let original = try TestPhotos.writeJPEG(width: 400, height: 300, orientation: 6, in: directory)
        let preview = try XCTUnwrap(PhotoRenderer.loadPreview(at: original, maxPixelSize: 100))
        XCTAssertEqual(preview.extent.width, 75, accuracy: 1)
        XCTAssertEqual(preview.extent.height, 100, accuracy: 1)
    }
}

@MainActor
final class PhotoLibraryTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoLibraryTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAddEditReloadAndDelete() async throws {
        let library = PhotoLibrary(rootDirectory: directory)
        await library.load()
        let data = try TestPhotos.jpegData(width: 40, height: 30, orientation: 6)
        let item = try library.addPhoto(data: data, fileExtension: "JPG", origin: .captured)

        XCTAssertEqual(library.items.map(\.id), [item.id])
        XCTAssertEqual(item.pixelWidth, 30)
        XCTAssertEqual(item.pixelHeight, 40)
        XCTAssertFalse(item.isEdited)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.url(for: item).path))

        var recipe = item.recipe
        recipe.rotateClockwise()
        recipe.look = LookSelection(source: .preset(PresetCatalog.all[0].id), intensity: 0.5)
        library.updateRecipe(recipe, for: item)
        XCTAssertTrue(try XCTUnwrap(library.item(withID: item.id)).isEdited)
        XCTAssertEqual(try Data(contentsOf: library.url(for: item)), data, "editing never changes the original")

        let reloaded = PhotoLibrary(rootDirectory: directory)
        await reloaded.load()
        let stored = try XCTUnwrap(reloaded.item(withID: item.id))
        XCTAssertEqual(stored.recipe, recipe)

        try reloaded.delete(stored)
        XCTAssertTrue(reloaded.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reloaded.url(for: stored).path))
    }

    func testFilesAddedOrRemovedOutsideTheAppAreReconciled() async throws {
        let library = PhotoLibrary(rootDirectory: directory)
        await library.load()
        let kept = try library.addPhoto(data: TestPhotos.jpegData(width: 20, height: 20, orientation: 1), fileExtension: "jpg", origin: .captured)
        let removed = try library.addPhoto(data: TestPhotos.jpegData(width: 20, height: 20, orientation: 1), fileExtension: "jpg", origin: .imported)
        try FileManager.default.removeItem(at: library.url(for: removed))
        try TestPhotos.jpegData(width: 24, height: 16, orientation: 1)
            .write(to: library.photosDirectory.appendingPathComponent("From Files.jpg"))
        try Data("not a photo".utf8).write(to: library.photosDirectory.appendingPathComponent("notes.txt"))

        let reloaded = PhotoLibrary(rootDirectory: directory)
        await reloaded.load()
        XCTAssertNotNil(reloaded.item(withID: kept.id))
        XCTAssertNil(reloaded.item(withID: removed.id))
        let adopted = try XCTUnwrap(reloaded.items.first { $0.fileName == "From Files.jpg" })
        XCTAssertEqual(adopted.origin, .imported)
        XCTAssertEqual(adopted.pixelWidth, 24)
        XCTAssertEqual(reloaded.items.count, 2)
    }

    func testStartingEditsAreMadeFromTheUprightSize() async throws {
        let library = PhotoLibrary(rootDirectory: directory)
        await library.load()
        var sizes: [EditSize] = []
        let item = try library.addPhoto(
            data: TestPhotos.jpegData(width: 40, height: 30, orientation: 6),
            fileExtension: "jpg",
            origin: .captured,
            recipe: { size in
                sizes.append(size)
                var recipe = PhotoEditRecipe()
                recipe.setAspect(CameraAspect.wide.cropAspect(portrait: size.height > size.width), source: size)
                return recipe
            }
        )
        XCTAssertEqual(sizes, [EditSize(width: 30, height: 40)])
        XCTAssertEqual(item.recipe.aspect, .portrait9x16)
        XCTAssertTrue(item.isEdited)
        let output = item.recipe.outputSize(source: EditSize(width: 30, height: 40))
        XCTAssertEqual(output.width / output.height, 9.0 / 16.0, accuracy: 0.03)
    }

    func testUnsupportedFilesAreRefused() async throws {
        let library = PhotoLibrary(rootDirectory: directory)
        await library.load()
        XCTAssertThrowsError(try library.addPhoto(data: Data("text".utf8), fileExtension: "txt", origin: .imported))
        XCTAssertThrowsError(try library.addPhoto(data: Data("not really".utf8), fileExtension: "jpg", origin: .imported))
        let files = try FileManager.default.contentsOfDirectory(atPath: library.photosDirectory.path)
        XCTAssertTrue(files.isEmpty, "a refused file leaves nothing behind")
    }

    func testRenderedExportIsATemporaryNewFile() async throws {
        let library = PhotoLibrary(rootDirectory: directory)
        await library.load()
        let data = try TestPhotos.jpegData(width: 40, height: 30, orientation: 1)
        let item = try library.addPhoto(data: data, fileExtension: "jpg", origin: .captured)
        var recipe = item.recipe
        recipe.setAspect(.square, source: EditSize(width: 40, height: 30))
        library.updateRecipe(recipe, for: item)
        let edited = try XCTUnwrap(library.item(withID: item.id))

        let export = try await library.renderExport(of: edited, look: nil, format: .jpeg)
        XCTAssertFalse(export.path.hasPrefix(library.photosDirectory.path), "exports never go into the library")
        XCTAssertTrue(export.lastPathComponent.hasSuffix(" Edited.jpg"))
        let properties = try TestPhotos.properties(of: export)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 30)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 30)
        XCTAssertEqual(try Data(contentsOf: library.url(for: edited)), data)

        let thumbnail = await library.thumbnail(for: edited, look: nil, maxPixelSize: 20)
        XCTAssertNotNil(thumbnail)

        library.removeTemporaryFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.path))
        XCTAssertEqual(library.items.count, 1)
    }
}

// MARK: - Helpers

private enum TestPhotos {
    static let captureDate = "2024:05:01 10:30:00"
    static let lens = "Test Lens 26mm"

    /// Left half red, right half blue (in Core Image's coordinates).
    static func halves(width: Int, height: Int) -> CIImage {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: width / 2, height: height))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1))
            .cropped(to: CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return red.composited(over: blue)
    }

    /// The average colour of part of an image, 0...1, in sRGB.
    static func average(of image: CIImage, in rect: CGRect) -> (r: Double, g: Double, b: Double, alpha: Double) {
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: image,
            kCIInputExtentKey: CIVector(cgRect: rect),
        ])!
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            GradingContext.context.render(
                filter.outputImage!,
                toBitmap: buffer.baseAddress!,
                rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: GradingContext.displayColorSpace
            )
        }
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255, Double(pixel[3]) / 255)
    }

    /// An orange JPEG with camera, date and location metadata.
    static func jpegData(width: Int, height: Int, orientation: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())

        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: captureDate,
                kCGImagePropertyExifLensModel: lens,
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 6.45,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 3.39,
                kCGImagePropertyGPSLongitudeRef: "E",
            ],
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func writeJPEG(width: Int, height: Int, orientation: Int, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("original-\(UUID().uuidString).jpg")
        try jpegData(width: width, height: height, orientation: orientation).write(to: url)
        return url
    }

    static func properties(of url: URL) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }
}
