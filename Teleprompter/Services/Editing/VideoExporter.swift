import AVFoundation
import CoreImage
import TeleprompterCore

/// Exports an edited copy of a video: trimmed, and graded with a look.
///
/// Trim-only edits copy the frames without re-encoding
/// (`AVAssetExportSession` passthrough). With a look, frames are read one at
/// a time with `AVAssetReader`, graded on the GPU with the same renderer as
/// the camera, and written with `AVAssetWriter`, so memory stays flat even
/// for long 4K videos. The source file is never modified.
///
/// Use each exporter for one export. `cancel()` may be called from any
/// thread.
final class VideoExporter: @unchecked Sendable {

    struct Request: Sendable {
        let sourceURL: URL
        let destinationURL: URL
        /// Seconds into the source.
        let start: TimeInterval
        let end: TimeInterval
        /// Nil to only trim.
        let look: ResolvedLook?
        let codec: VideoCodecOption
    }

    struct Output: Sendable {
        let url: URL
        let duration: TimeInterval
        /// As displayed (portrait videos are taller than wide).
        let pixelWidth: Int
        let pixelHeight: Int
        let frameRate: Int
    }

    enum ExportError: LocalizedError {
        case noVideoTrack
        case cannotRead(String?)
        case cannotWrite(String?)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "This file doesn't contain a video track."
            case .cannotRead(let reason): return "The video couldn't be read" + (reason.map { ": \($0)" } ?? ".")
            case .cannotWrite(let reason): return "The edited video couldn't be written" + (reason.map { ": \($0)" } ?? ".")
            case .cancelled: return "The export was cancelled."
            }
        }
    }

    let request: Request
    private let lock = NSLock()
    private var isCancelled = false
    private var reader: AVAssetReader?
    private var exportSession: AVAssetExportSession?

    init(request: Request) {
        self.request = request
    }

    var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let reader = self.reader
        let session = exportSession
        lock.unlock()
        session?.cancelExport()
        reader?.cancelReading()
    }

    /// Runs the export. `progress` (0…1) is called on a background queue.
    func run(progress: @escaping @Sendable (Double) -> Void) async throws -> Output {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: request.destinationURL)

        let asset = AVURLAsset(url: request.sourceURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        let (naturalSize, transform, nominalFrameRate, dataRate) = try await videoTrack.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate
        )
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let assetDuration = try await asset.load(.duration).seconds

        let end = min(request.end, assetDuration.isFinite ? assetDuration : request.end)
        let start = min(max(0, request.start), end)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: end, preferredTimescale: 600)
        )

        do {
            if let look = request.look {
                try await render(
                    asset: asset,
                    videoTrack: videoTrack,
                    audioTrack: audioTrack,
                    timeRange: timeRange,
                    look: look,
                    naturalSize: naturalSize,
                    transform: transform,
                    frameRate: Double(nominalFrameRate),
                    sourceBitRate: Double(dataRate),
                    progress: progress
                )
            } else {
                try await passthrough(asset: asset, timeRange: timeRange, progress: progress)
            }
        } catch {
            try? fileManager.removeItem(at: request.destinationURL)
            if cancelled { throw ExportError.cancelled }
            throw error
        }

        let displayed = CGRect(origin: .zero, size: naturalSize).applying(transform)
        progress(1)
        return Output(
            url: request.destinationURL,
            duration: end - start,
            pixelWidth: Int(abs(displayed.width).rounded()),
            pixelHeight: Int(abs(displayed.height).rounded()),
            frameRate: Int(nominalFrameRate.rounded())
        )
    }

    // MARK: - Trim only

    private func passthrough(asset: AVAsset, timeRange: CMTimeRange, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportError.cannotWrite(nil)
        }
        session.outputURL = request.destinationURL
        session.outputFileType = .mov
        session.timeRange = timeRange
        let cancelledEarly = lock.withLock {
            exportSession = session
            return isCancelled
        }
        if cancelledEarly { throw ExportError.cancelled }

        let monitor = Task.detached {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        await session.export()
        monitor.cancel()

        switch session.status {
        case .completed:
            return
        case .cancelled:
            throw ExportError.cancelled
        default:
            throw ExportError.cannotWrite(session.error?.localizedDescription)
        }
    }

    // MARK: - Graded

    private func render(
        asset: AVAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        timeRange: CMTimeRange,
        look: ResolvedLook,
        naturalSize: CGSize,
        transform: CGAffineTransform,
        frameRate: Double,
        sourceBitRate: Double,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw ExportError.cannotRead(error.localizedDescription)
        }
        reader.timeRange = timeRange

        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw ExportError.cannotRead(nil) }
        reader.add(videoOutput)

        // Audio is decoded and re-encoded so the cut is sample-accurate.
        var audioOutput: AVAssetReaderTrackOutput?
        var audioSettings: [String: Any]?
        if let audioTrack {
            let formats = try await audioTrack.load(.formatDescriptions)
            let description = formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
            let sourceRate = description?.mSampleRate ?? 44_100
            let sampleRate = min(max(sourceRate > 0 ? sourceRate : 44_100, 8_000), 48_000)
            let channels = min(max(Int(description?.mChannelsPerFrame ?? 1), 1), 2)
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
            ])
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
                audioSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000,
                ]
            }
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: request.destinationURL, fileType: .mov)
        } catch {
            throw ExportError.cannotWrite(error.localizedDescription)
        }
        let width = Int(naturalSize.width.rounded())
        let height = Int(naturalSize.height.rounded())
        let videoSettings = Self.videoSettings(
            codec: request.codec,
            width: width,
            height: height,
            frameRate: frameRate,
            sourceBitRate: sourceBitRate,
            writer: writer
        )
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.transform = transform
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        guard writer.canAdd(videoInput) else { throw ExportError.cannotWrite(nil) }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if let audioSettings, audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        let cancelledEarly = lock.withLock {
            self.reader = reader
            return isCancelled
        }
        if cancelledEarly { throw ExportError.cancelled }

        guard writer.startWriting() else { throw ExportError.cannotWrite(writer.error?.localizedDescription) }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw ExportError.cannotRead(reader.error?.localizedDescription)
        }
        writer.startSession(atSourceTime: timeRange.start)

        let grader = GradeRenderer(look: look)
        let pump = Pump(hasAudio: audioInput != nil)
        let start = timeRange.start.seconds
        let duration = timeRange.duration.seconds

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pump.onAllFinished = { [weak self] in
                let wasCancelled = self?.cancelled ?? true
                if wasCancelled {
                    reader.cancelReading()
                    writer.cancelWriting()
                    continuation.resume(throwing: ExportError.cancelled)
                } else if reader.status == .failed {
                    writer.cancelWriting()
                    continuation.resume(throwing: ExportError.cannotRead(reader.error?.localizedDescription))
                } else if writer.status != .writing {
                    reader.cancelReading()
                    if writer.status != .failed { writer.cancelWriting() }
                    continuation.resume(throwing: ExportError.cannotWrite(writer.error?.localizedDescription))
                } else {
                    writer.endSession(atSourceTime: timeRange.end)
                    writer.finishWriting {
                        if writer.status == .completed {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: ExportError.cannotWrite(writer.error?.localizedDescription))
                        }
                    }
                }
            }

            let videoQueue = DispatchQueue(label: "Teleprompter.export.video", qos: .userInitiated)
            videoInput.requestMediaDataWhenReady(on: videoQueue) { [weak self] in
                guard !pump.isFinished(.video) else { return }
                while videoInput.isReadyForMoreMediaData {
                    let isCancelled = self?.cancelled ?? true
                    guard !isCancelled, let sample = videoOutput.copyNextSampleBuffer() else {
                        videoInput.markAsFinished()
                        pump.finish(.video)
                        return
                    }
                    let appended: Bool = autoreleasepool {
                        guard let source = CMSampleBufferGetImageBuffer(sample) else { return true }
                        let time = CMSampleBufferGetPresentationTimeStamp(sample)
                        guard let buffer = Self.makeBuffer(adaptor: adaptor),
                              Self.renderGraded(source, into: buffer, grader: grader, frameNumber: pump.nextFrameNumber()) else {
                            return false
                        }
                        MovieWriter.tagRec709(buffer)
                        guard adaptor.append(buffer, withPresentationTime: time) else { return false }
                        pump.report(ExportPlanning.progress(at: time.seconds, start: start, duration: duration), to: progress)
                        return true
                    }
                    if !appended {
                        // Rendering or writing failed: stop both tracks.
                        reader.cancelReading()
                        videoInput.markAsFinished()
                        pump.finishAll()
                        return
                    }
                }
            }

            if let audioInput, let audioOutput {
                let audioQueue = DispatchQueue(label: "Teleprompter.export.audio", qos: .userInitiated)
                audioInput.requestMediaDataWhenReady(on: audioQueue) { [weak self] in
                    guard !pump.isFinished(.audio) else { return }
                    while audioInput.isReadyForMoreMediaData {
                        let isCancelled = self?.cancelled ?? true
                        guard !isCancelled, let sample = audioOutput.copyNextSampleBuffer() else {
                            audioInput.markAsFinished()
                            pump.finish(.audio)
                            return
                        }
                        if !audioInput.append(sample) {
                            reader.cancelReading()
                            audioInput.markAsFinished()
                            pump.finishAll()
                            return
                        }
                    }
                }
            }
        }
    }

    private static func videoSettings(
        codec: VideoCodecOption,
        width: Int,
        height: Int,
        frameRate: Double,
        sourceBitRate: Double,
        writer: AVAssetWriter
    ) -> [String: Any] {
        func settings(for codec: VideoCodecOption) -> [String: Any] {
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: ExportPlanning.videoBitRate(
                    sourceBitRate: sourceBitRate,
                    width: width,
                    height: height,
                    frameRate: frameRate,
                    codec: codec
                ),
                AVVideoExpectedSourceFrameRateKey: max(1, Int(frameRate.rounded())),
            ]
            if codec == .h264 {
                compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            }
            return [
                AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: compression,
                AVVideoColorPropertiesKey: MovieWriter.rec709ColorProperties,
            ]
        }
        let preferred = settings(for: codec)
        if writer.canApply(outputSettings: preferred, forMediaType: .video) {
            return preferred
        }
        return settings(for: .h264)
    }

    private static func makeBuffer(adaptor: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer? {
        guard let pool = adaptor.pixelBufferPool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        return buffer
    }

    private static func renderGraded(_ source: CVPixelBuffer, into destination: CVPixelBuffer, grader: GradeRenderer, frameNumber: UInt32) -> Bool {
        let image = CIImage(cvPixelBuffer: source)
        let graded = grader.apply(to: image, grainSeed: frameNumber)
        let target = CIRenderDestination(pixelBuffer: destination)
        target.colorSpace = GradingContext.videoColorSpace
        do {
            let task = try GradingContext.context.startTask(toRender: graded, from: image.extent, to: target, at: .zero)
            _ = try task.waitUntilCompleted()
            return true
        } catch {
            return false
        }
    }
}

/// Tracks the two writer inputs of a graded export and calls
/// `onAllFinished` exactly once, when both are done (or one has failed).
private final class Pump: @unchecked Sendable {
    enum Track {
        case video
        case audio
    }

    var onAllFinished: (() -> Void)?

    private let lock = NSLock()
    private var videoFinished = false
    private var audioFinished: Bool
    private var didNotify = false
    private var frameNumber: UInt32 = 0
    private var lastReported = -1.0

    init(hasAudio: Bool) {
        audioFinished = !hasAudio
    }

    func isFinished(_ track: Track) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return track == .video ? videoFinished : audioFinished
    }

    func finish(_ track: Track) {
        lock.lock()
        if track == .video { videoFinished = true } else { audioFinished = true }
        lock.unlock()
        notifyIfDone()
    }

    func finishAll() {
        lock.lock()
        videoFinished = true
        audioFinished = true
        lock.unlock()
        notifyIfDone()
    }

    func nextFrameNumber() -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        frameNumber &+= 1
        return frameNumber
    }

    /// Reports progress in steps of half a percent at most.
    func report(_ value: Double, to progress: @Sendable (Double) -> Void) {
        lock.lock()
        let shouldReport = value - lastReported >= 0.005
        if shouldReport { lastReported = value }
        lock.unlock()
        if shouldReport { progress(value) }
    }

    private func notifyIfDone() {
        lock.lock()
        let done = videoFinished && audioFinished && !didNotify
        if done { didNotify = true }
        let handler = done ? onAllFinished : nil
        lock.unlock()
        handler?()
    }
}
