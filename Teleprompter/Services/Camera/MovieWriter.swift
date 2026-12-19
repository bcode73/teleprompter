import AVFoundation
import TeleprompterCore

/// `CMTime` adapted to `PausableTimeline`.
struct MediaTime: TimelineTime {
    var time: CMTime

    static var timelineZero: MediaTime { MediaTime(time: .zero) }
    func timelineAdding(_ other: MediaTime) -> MediaTime { MediaTime(time: CMTimeAdd(time, other.time)) }
    func timelineSubtracting(_ other: MediaTime) -> MediaTime { MediaTime(time: CMTimeSubtract(time, other.time)) }
    func timelineIsBefore(_ other: MediaTime) -> Bool { CMTimeCompare(time, other.time) < 0 }

    static func == (lhs: MediaTime, rhs: MediaTime) -> Bool {
        CMTimeCompare(lhs.time, rhs.time) == 0
    }
}

/// Writes captured video and audio sample buffers to a QuickTime movie.
///
/// Only camera frames are written: the teleprompter overlay is a separate
/// on-screen view and never reaches these buffers, so it can't appear in the
/// recording.
///
/// Two ways to write video: camera sample buffers as they are, or, when a
/// look is applied, frames rendered by the caller into buffers from the
/// writer's pool (`rendersFrames`). The choice is fixed per recording.
///
/// Pausing drops samples and `PausableTimeline` closes the gap on resume,
/// producing one continuous file. Not thread-safe: use from the camera's
/// sample-buffer queue only.
final class MovieWriter {

    enum WriterError: LocalizedError {
        case cannotAddInput
        case noFrames
        case failed(String?)

        var errorDescription: String? {
            switch self {
            case .cannotAddInput: return "The recording couldn't be set up with these settings."
            case .noFrames: return "The recording ended before any video was captured."
            case .failed(let reason): return "The recording couldn't be saved" + (reason.map { ": \($0)" } ?? ".")
            }
        }
    }

    struct Output {
        let url: URL
        let duration: TimeInterval
    }

    let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let renderedFrameAttributes: [String: Any]?
    private var fallbackPool: CVPixelBufferPool?
    private let frameDuration: MediaTime
    private var timeline = PausableTimeline<MediaTime>()
    private var isFinishing = false

    /// - Parameter renderedFrameSize: Pass the frame size to write frames
    ///   rendered with `appendRenderedVideo`; nil to write camera buffers.
    init(
        url: URL,
        videoSettings: [String: Any],
        audioSettings: [String: Any]?,
        transform: CGAffineTransform,
        frameRate: Int,
        renderedFrameSize: CGSize? = nil
    ) throws {
        try? FileManager.default.removeItem(at: url)
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        var settings = videoSettings
        if renderedFrameSize != nil, settings[AVVideoColorPropertiesKey] == nil {
            settings[AVVideoColorPropertiesKey] = Self.rec709ColorProperties
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        video.transform = transform
        guard writer.canAdd(video) else { throw WriterError.cannotAddInput }
        writer.add(video)
        videoInput = video

        if let size = renderedFrameSize {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: attributes)
            renderedFrameAttributes = attributes
        } else {
            adaptor = nil
            renderedFrameAttributes = nil
        }

        if let audioSettings {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) {
                writer.add(audio)
                audioInput = audio
            } else {
                audioInput = nil
            }
        } else {
            audioInput = nil
        }

        frameDuration = MediaTime(time: CMTime(value: 1, timescale: CMTimeScale(max(frameRate, 1))))
        guard writer.startWriting() else {
            throw WriterError.failed(writer.error?.localizedDescription)
        }
    }

    var isPaused: Bool { timeline.isPaused }

    /// Seconds of video written so far (pauses excluded).
    var writtenDuration: TimeInterval {
        let seconds = timeline.writtenDuration.time.seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    var hasFailed: Bool { writer.status == .failed }

    /// True when video frames must be supplied with `appendRenderedVideo`.
    var rendersFrames: Bool { adaptor != nil }

    static let rec709ColorProperties: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    func pause() { timeline.pause() }
    func resume() { timeline.resume() }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard adaptor == nil, !isFinishing, writer.status == .writing, videoInput.isReadyForMoreMediaData else { return }
        let time = MediaTime(time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        switch timeline.processVideo(at: time, frameDuration: frameDuration) {
        case .drop:
            return
        case .write(let adjusted, let startsSession):
            if startsSession {
                writer.startSession(atSourceTime: adjusted.time)
            }
            append(sampleBuffer, at: adjusted.time, to: videoInput)
        }
    }

    /// Writes a frame the caller renders into a buffer from the writer's
    /// pool. `render` runs only when the frame will actually be written (not
    /// while paused or when the encoder is busy), so no work is wasted; it
    /// returns false if rendering failed.
    func appendRenderedVideo(at presentationTime: CMTime, render: (CVPixelBuffer) -> Bool) {
        guard let adaptor, !isFinishing, writer.status == .writing, videoInput.isReadyForMoreMediaData else { return }
        switch timeline.processVideo(at: MediaTime(time: presentationTime), frameDuration: frameDuration) {
        case .drop:
            return
        case .write(let adjusted, let startsSession):
            if startsSession {
                writer.startSession(atSourceTime: adjusted.time)
            }
            guard let buffer = makeRenderBuffer(), render(buffer) else { return }
            Self.tagRec709(buffer)
            adaptor.append(buffer, withPresentationTime: adjusted.time)
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let audioInput, !isFinishing, writer.status == .writing, audioInput.isReadyForMoreMediaData else { return }
        let time = MediaTime(time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        var duration = CMSampleBufferGetDuration(sampleBuffer)
        if !duration.isValid { duration = .zero }
        switch timeline.processAudio(at: time, duration: MediaTime(time: duration)) {
        case .drop:
            return
        case .write(let adjusted, _):
            append(sampleBuffer, at: adjusted.time, to: audioInput)
        }
    }

    func finish(completion: @escaping (Result<Output, Error>) -> Void) {
        isFinishing = true
        guard timeline.hasStarted, writer.status == .writing else {
            let error: Error = writer.status == .failed
                ? WriterError.failed(writer.error?.localizedDescription)
                : WriterError.noFrames
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            completion(.failure(error))
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let duration = writtenDuration
        let writer = self.writer
        let url = self.url
        writer.finishWriting {
            if writer.status == .completed {
                completion(.success(Output(url: url, duration: duration)))
            } else {
                completion(.failure(WriterError.failed(writer.error?.localizedDescription)))
            }
        }
    }

    // MARK: - Private

    private func makeRenderBuffer() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool = adaptor?.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            if let buffer { return buffer }
        }
        // The adaptor's pool can be missing on some configurations; keep a
        // pool of our own with the same attributes.
        if fallbackPool == nil, let attributes = renderedFrameAttributes {
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &fallbackPool)
        }
        guard let fallbackPool else { return nil }
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, fallbackPool, &buffer)
        return buffer
    }

    /// Rendered frames are Rec. 709, like the camera's own buffers.
    static func tagRec709(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    private func append(_ sampleBuffer: CMSampleBuffer, at time: CMTime, to input: AVAssetWriterInput) {
        let original = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if CMTimeCompare(original, time) == 0 {
            input.append(sampleBuffer)
            return
        }
        guard let retimed = Self.retime(sampleBuffer, shiftingBy: CMTimeSubtract(original, time)) else { return }
        input.append(retimed)
    }

    /// Returns a copy of the sample buffer with every timestamp moved earlier by `offset`.
    static func retime(_ sampleBuffer: CMSampleBuffer, shiftingBy offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else { return nil }
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else {
            return nil
        }
        for index in timing.indices {
            timing[index].presentationTimeStamp = CMTimeSubtract(timing[index].presentationTimeStamp, offset)
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = CMTimeSubtract(timing[index].decodeTimeStamp, offset)
            }
        }
        var result: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timing,
            sampleBufferOut: &result
        )
        return status == noErr ? result : nil
    }
}
