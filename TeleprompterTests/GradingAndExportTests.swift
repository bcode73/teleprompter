import AVFoundation
import CoreImage
import XCTest
import TeleprompterCore
@testable import Teleprompter

/// Runs the real Core Image pipeline (on the simulator's GPU or CPU).
final class GradeRendererTests: XCTestCase {

    func testEveryPresetVisiblyGradesThePicture() {
        let card = TestImages.card(size: 48)
        let original = TestImages.pixels(of: card)
        for preset in PresetCatalog.all {
            let graded = GradeRenderer.render(card, look: ResolvedLook(grade: preset.grade, intensity: 1))
            XCTAssertEqual(graded.extent, card.extent, "\(preset.name) must keep the frame size")
            let difference = TestImages.maximumDifference(original, TestImages.pixels(of: graded))
            XCTAssertGreaterThan(difference, 8, "\(preset.name) should visibly change the picture")
        }
    }

    func testZeroIntensityLeavesThePictureUnchanged() {
        let card = TestImages.card(size: 32)
        let original = TestImages.pixels(of: card)
        for preset in PresetCatalog.all {
            let graded = GradeRenderer.render(card, look: ResolvedLook(grade: preset.grade, intensity: 0))
            XCTAssertLessThanOrEqual(TestImages.maximumDifference(original, TestImages.pixels(of: graded)), 2, preset.name)
        }
    }

    /// The colour table drawn by Core Image gives the colours the core
    /// package computes, so the cube's layout and colour space are right.
    func testRenderedColoursMatchTheColourTable() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let colours = [RGBVector(0.6, 0.4, 0.3), RGBVector(0.2, 0.5, 0.8), RGBVector(0.85, 0.85, 0.85), RGBVector(0.1, 0.12, 0.1)]
        for preset in PresetCatalog.all {
            var grade = preset.grade
            grade.vignette = 0
            grade.grain = 0
            grade.sharpness = 0
            grade.glow = 0
            let look = ResolvedLook(grade: grade, intensity: 1)
            let table = ColorCube.data(for: look.grade)
            for colour in colours {
                let ciColour = try XCTUnwrap(CIColor(red: colour.r, green: colour.g, blue: colour.b, alpha: 1, colorSpace: sRGB))
                let image = CIImage(color: ciColour).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
                let pixel = TestImages.pixels(of: GradeRenderer.render(image, look: look))
                let expected = ColorCube.sample(table, dimension: ColorCube.defaultDimension, at: colour)
                let message = "\(preset.name) at \(colour)"
                XCTAssertEqual(Double(pixel[0]) / 255, expected.r, accuracy: 0.02, message)
                XCTAssertEqual(Double(pixel[1]) / 255, expected.g, accuracy: 0.02, message)
                XCTAssertEqual(Double(pixel[2]) / 255, expected.b, accuracy: 0.02, message)
            }
        }
    }

    func testUpdateEndsOnTheLatestLook() {
        let renderer = GradeRenderer()
        let looks = PresetCatalog.all.prefix(6).map { ResolvedLook(grade: $0.grade, intensity: 0.8) }
        let applied = expectation(description: "latest look applied")
        for (index, look) in looks.enumerated() {
            if index == looks.count - 1 {
                renderer.update(look) { applied.fulfill() }
            } else {
                renderer.update(look)
            }
        }
        wait(for: [applied], timeout: 10)
        XCTAssertEqual(renderer.look, looks.last)

        let cleared = expectation(description: "look cleared")
        renderer.update(nil) { cleared.fulfill() }
        wait(for: [cleared], timeout: 10)
        XCTAssertFalse(renderer.isActive)
    }
}

/// Exports real (generated) video files with the app's exporter.
final class VideoExporterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTrimOnlyExportKeepsTheChosenRange() async throws {
        let source = try await TestVideo.make(in: directory, duration: 1, portrait: false)
        let destination = directory.appendingPathComponent("trimmed.mov")
        let exporter = VideoExporter(request: .init(
            sourceURL: source, destinationURL: destination, start: 0.25, end: 0.75, look: nil, codec: .h264
        ))
        let output = try await exporter.run { _ in }

        XCTAssertEqual(output.duration, 0.5, accuracy: 0.001)
        XCTAssertEqual(output.pixelWidth, TestVideo.width)
        XCTAssertEqual(output.pixelHeight, TestVideo.height)
        let asset = AVURLAsset(url: destination)
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(duration, 0.5, accuracy: 0.1)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1)
    }

    func testGradedExportBurnsInTheLookAndKeepsOrientationAndSound() async throws {
        let source = try await TestVideo.make(in: directory, duration: 1, portrait: true)
        let noir = try XCTUnwrap(PresetCatalog.all.first { $0.grade.monochrome })
        let destination = directory.appendingPathComponent("graded.mov")
        let exporter = VideoExporter(request: .init(
            sourceURL: source,
            destinationURL: destination,
            start: 0.2,
            end: 0.8,
            look: ResolvedLook(grade: noir.grade, intensity: 1),
            codec: .h264
        ))
        let progress = ProgressLog()
        let output = try await exporter.run { progress.append($0) }

        // Portrait: the stored frames are landscape, shown turned.
        XCTAssertEqual(output.pixelWidth, TestVideo.height)
        XCTAssertEqual(output.pixelHeight, TestVideo.width)
        XCTAssertEqual(output.frameRate, Int(TestVideo.frameRate))
        XCTAssertEqual(progress.values.last, 1)
        XCTAssertEqual(progress.values, progress.values.sorted(), "progress only moves forward")

        let asset = AVURLAsset(url: destination)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 0.6, accuracy: 0.1)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let transform = try await videoTrack.load(.preferredTransform)
        XCTAssertEqual(transform, TestVideo.portraitTransform)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1, "sound is kept")

        // The source is orange; the export must be black and white.
        let sourceColour = try await TestVideo.averageColour(of: AVURLAsset(url: source), at: 0.4)
        XCTAssertGreaterThan(sourceColour.r - sourceColour.b, 0.3)
        let exportedColour = try await TestVideo.averageColour(of: asset, at: 0.2)
        XCTAssertEqual(exportedColour.r, exportedColour.g, accuracy: 0.05)
        XCTAssertEqual(exportedColour.g, exportedColour.b, accuracy: 0.05)
    }

    func testCancelledExportLeavesNoFile() async throws {
        let source = try await TestVideo.make(in: directory, duration: 0.5, portrait: false)
        let destination = directory.appendingPathComponent("cancelled.mov")
        let exporter = VideoExporter(request: .init(
            sourceURL: source,
            destinationURL: destination,
            start: 0,
            end: 0.5,
            look: ResolvedLook(grade: PresetCatalog.all[0].grade, intensity: 1),
            codec: .h264
        ))
        exporter.cancel()
        do {
            _ = try await exporter.run { _ in }
            XCTFail("The export should have been cancelled")
        } catch VideoExporter.ExportError.cancelled {
            // Expected.
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}

@MainActor
final class LooksStoreTests: XCTestCase {
    func testFavouritesAndCustomLooksPersist() throws {
        let suiteName = "LooksStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LooksStore(defaults: defaults)
        let preset = PresetCatalog.all[0]
        store.toggleFavorite(preset)
        let custom = try XCTUnwrap(store.saveCustomPreset(
            named: "Interview",
            from: LookSelection(source: .preset(preset.id), intensity: 0.6)
        ))

        let reloaded = LooksStore(defaults: defaults)
        XCTAssertTrue(reloaded.isFavorite(preset))
        XCTAssertEqual(reloaded.customPresets.map(\.name), ["Interview"])
        XCTAssertNotNil(reloaded.resolve(LookSelection(source: .custom(custom.id))))

        reloaded.deleteCustomPreset(custom)
        XCTAssertNil(reloaded.resolve(LookSelection(source: .custom(custom.id))), "a deleted look falls back to the original")
    }
}

// MARK: - Helpers

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    func append(_ value: Double) {
        lock.withLock { stored.append(value) }
    }

    var values: [Double] {
        lock.withLock { stored }
    }
}

private enum TestImages {
    /// Gradients in every channel, so any colour change shows up.
    static func card(size: Int) -> CIImage {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let index = (y * size + x) * 4
                bytes[index] = UInt8(x * 255 / (size - 1))
                bytes[index + 1] = UInt8(y * 255 / (size - 1))
                bytes[index + 2] = UInt8(((x + y) % size) * 255 / (size - 1))
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        return CIImage(cgImage: image)
    }

    /// RGBA8 sRGB pixels, as shown on screen.
    static func pixels(of image: CIImage) -> [UInt8] {
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            GradingContext.context.render(
                image,
                toBitmap: buffer.baseAddress!,
                rowBytes: width * 4,
                bounds: image.extent,
                format: .RGBA8,
                colorSpace: GradingContext.displayColorSpace
            )
        }
        return bytes
    }

    /// Largest difference in any colour channel (alpha ignored).
    static func maximumDifference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var largest = 0
        for index in a.indices where index % 4 != 3 {
            largest = max(largest, abs(Int(a[index]) - Int(b[index])))
        }
        return largest
    }
}

/// Each counter is used only on its own track's queue.
private final class Feed: @unchecked Sendable {
    var videoIndex = 0
    var videoDone = false
    var audioFrame = 0
    var audioDone = false
}

/// Writes short H.264 videos with AAC sound for the exporter tests.
private enum TestVideo {
    static let width = 160
    static let height = 96
    static let frameRate: Int32 = 30
    static let sampleRate = 44_100
    /// Shown turned a quarter turn clockwise, like a portrait recording.
    static let portraitTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)

    struct Failure: Error {
        let reason: String
    }

    static func make(in directory: URL, duration: Double, portrait: Bool) async throws -> URL {
        let url = directory.appendingPathComponent("source-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        video.expectsMediaDataInRealTime = false
        if portrait {
            video.transform = portraitTransform
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        audio.expectsMediaDataInRealTime = false
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else {
            throw writer.error ?? Failure(reason: "startWriting")
        }
        writer.startSession(atSourceTime: .zero)

        let format = try audioFormat()
        let frameCount = Int((duration * Double(frameRate)).rounded())
        let audioFrameCount = Int(duration * Double(sampleRate))
        let chunk = 1_024
        let rate = frameRate
        let feed = Feed()

        // Each track pulls its own samples when the writer can take them;
        // feeding them in a fixed order can stall the writer's interleaving.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            group.enter()
            group.enter()
            video.requestMediaDataWhenReady(on: DispatchQueue(label: "TestVideo.video")) {
                while video.isReadyForMoreMediaData, !feed.videoDone {
                    let index = feed.videoIndex
                    let time = CMTime(value: CMTimeValue(index), timescale: rate)
                    guard index < frameCount,
                          let frame = try? Self.makeFrame(adaptor: adaptor, index: index),
                          adaptor.append(frame, withPresentationTime: time) else {
                        feed.videoDone = true
                        video.markAsFinished()
                        group.leave()
                        return
                    }
                    feed.videoIndex += 1
                }
            }
            audio.requestMediaDataWhenReady(on: DispatchQueue(label: "TestVideo.audio")) {
                while audio.isReadyForMoreMediaData, !feed.audioDone {
                    let start = feed.audioFrame
                    let count = min(chunk, audioFrameCount - start)
                    guard count > 0,
                          let sound = try? Self.makeSound(format: format, start: start, count: count),
                          audio.append(sound) else {
                        feed.audioDone = true
                        audio.markAsFinished()
                        group.leave()
                        return
                    }
                    feed.audioFrame += count
                }
            }
            group.notify(queue: .global()) {
                continuation.resume()
            }
        }
        guard feed.videoIndex == frameCount, feed.audioFrame == audioFrameCount else {
            writer.cancelWriting()
            throw writer.error ?? Failure(reason: "wrote \(feed.videoIndex)/\(frameCount) frames, \(feed.audioFrame)/\(audioFrameCount) samples")
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? Failure(reason: "finishWriting")
        }
        return url
    }

    /// Average sRGB colour of the frame shown at `seconds`.
    static func averageColour(of asset: AVAsset, at seconds: Double) async throws -> (r: Double, g: Double, b: Double) {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image

        let size = 16
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        var sums = (r: 0.0, g: 0.0, b: 0.0)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            sums.r += Double(bytes[index])
            sums.g += Double(bytes[index + 1])
            sums.b += Double(bytes[index + 2])
        }
        let count = Double(size * size) * 255
        return (sums.r / count, sums.g / count, sums.b / count)
    }

    /// Orange with a white stripe that moves from frame to frame.
    private static func makeFrame(adaptor: AVAssetWriterInputPixelBufferAdaptor, index: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        }
        if buffer == nil {
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        }
        guard let buffer else { throw Failure(reason: "pixel buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failure(reason: "base address") }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * rowBytes + x * 4
                let isStripe = (x + index * 4) % 40 < 3
                pixels[offset] = isStripe ? 255 : 30       // blue
                pixels[offset + 1] = isStripe ? 255 : 110  // green
                pixels[offset + 2] = isStripe ? 255 : 230  // red
                pixels[offset + 3] = 255
            }
        }
        return buffer
    }

    private static func audioFormat() throws -> CMAudioFormatDescription {
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &description,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else { throw Failure(reason: "audio format \(status)") }
        return format
    }

    /// A quiet 440 Hz tone.
    private static func makeSound(format: CMAudioFormatDescription, start: Int, count: Int) throws -> CMSampleBuffer {
        let samples = (0..<count).map { offset -> Int16 in
            let time = Double(start + offset) / Double(sampleRate)
            return Int16(sin(2 * Double.pi * 440 * time) * 6_000)
        }
        let length = count * MemoryLayout<Int16>.size
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        )
        guard status == kCMBlockBufferNoErr, let block else { throw Failure(reason: "block buffer \(status)") }
        status = samples.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard status == kCMBlockBufferNoErr else { throw Failure(reason: "copy samples \(status)") }
        var sample: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else { throw Failure(reason: "audio sample \(status)") }
        return sample
    }
}
