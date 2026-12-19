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
    private let frameDuration: MediaTime
    private var timeline = PausableTimeline<MediaTime>()
    private var isFinishing = false

    init(
        url: URL,
        videoSettings: [String: Any],
        audioSettings: [String: Any]?,
        transform: CGAffineTransform,
        frameRate: Int
    ) throws {
        try? FileManager.default.removeItem(at: url)
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        video.transform = transform
        guard writer.canAdd(video) else { throw WriterError.cannotAddInput }
        writer.add(video)
        videoInput = video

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

    func pause() { timeline.pause() }
    func resume() { timeline.resume() }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard !isFinishing, writer.status == .writing, videoInput.isReadyForMoreMediaData else { return }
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
